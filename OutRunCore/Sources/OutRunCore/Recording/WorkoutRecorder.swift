//
// OutRun
// Copyright (C) 2025 Tim Fraedrich
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program. If not, see https://www.gnu.org/licenses/.
//

import Combine
import CoreLocation
import Foundation
import OSLog
import Perception

/// A class for recording and monitoring the progress of a workout.
/// - warning: Before this class can be used make sure to gather user authorization for at least location data and optionally altitude and
/// step data.
@Observable
@MainActor
public class WorkoutRecorder {
    
    public typealias Status = WorkoutRecorderStatus
    
    private let logger = Logger(category: "WorkoutRecorder")
    private let dateFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: Calendar.current.timeZone)
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    @BackgroundActor @ObservationIgnored private var lastOperation: Task<Void, Never>?
    let state: WorkoutRecorderState
    private let persistence: any WorkoutRecorderPersistence
    private let locationService: LocationService
    private let altitudeService: AltitudeService?
    private let stepService: StepService?
    /// The permission requirements based on the configuration provided to the OutRunCore on initialization.
    public let neededPermissions: Set<WorkoutRecorderPermission>
    
    public private(set) var status: Status
    public private(set) var workoutType: WorkoutType
    public private(set) var distance: Measurement<UnitLength>
    public private(set) var duration: DynamicTimeInterval
    public private(set) var energy: Measurement<UnitEnergy>
    public private(set) var speed: Measurement<UnitSpeed>
    public private(set) var route: [CLLocationCoordinate2D]
    /// The authorization status of every permission listed in ``neededPermissions``.
    public private(set) var permissionStatuses: [WorkoutRecorderPermission: PermissionStatus]
    /// Indicates the data types that are currently not recorded due to an internal failure. This information should be communicated to the
    /// user together with the recommendation to restart the app.
    public private(set) var failedDataTypeCollection: [RecordableDataType: Error]

    /// The permissions missing for an ideal recording experience. Check each elements ``WorkoutRecorderPermission/isRequired``
    /// to determine which permissions must be aquired before a recording can be started.
    public var missingPermissions: Set<WorkoutRecorderPermission> {
        neededPermissions.filter { !permissionStatuses[$0, default: .undetermined].isSufficient }
    }

    @ObservationIgnored private let eventStream = AsyncStream.makeStream(of: WorkoutRecorderEvent.self, bufferingPolicy: .unbounded)

    public var events: AsyncStream<WorkoutRecorderEvent> { eventStream.stream }

    init(
        persistence: any WorkoutRecorderPersistence,
        locationService: LocationService,
        altitudeService: AltitudeService?,
        stepService: StepService?
    ) async throws {
        
        self.state = await .init(
            user: try await persistence.fetchUser(),
            latestWorkoutType: await persistence.fetchLatestWorkoutType()
        )
        self.persistence = persistence
        self.locationService = locationService
        self.altitudeService = altitudeService
        self.stepService = stepService
        self.neededPermissions = Set([.location, altitudeService != nil || stepService != nil ? .motionAndFitness : nil].compactMap { $0 })
        
        self.status = await state.status
        self.workoutType = await state.workoutType
        self.distance = await state.distanceMeasurement
        self.duration = await state.activeDuration
        self.energy = await state.energyMeasurement
        self.speed = await state.speedMeasurement
        self.route = await state.route
        let locationPermissionStatus = locationService.status.permissionStatus
        let altitudePermissionStatus = await altitudeService?.status.permissionStatus
        let stepPermissionStatus = await stepService?.status.permissionStatus
        let motionAndFitnessPermissionStatus = PermissionStatus.leastPermissive(
            of: [altitudePermissionStatus, stepPermissionStatus].compactMap { $0 }
        )
        self.permissionStatuses = .init(uniqueKeysWithValues: neededPermissions.map { permission in
            switch permission {
            case .location: (permission, locationPermissionStatus)
            case .motionAndFitness: (permission, motionAndFitnessPermissionStatus)
            }
        })
        self.failedDataTypeCollection = [:]
        await startStreamingRecordingActorUpdates()
        startStreamingMainActorUpdates()
        
        do {
            try await state.signalSuccessfulInitialization()
        } catch {
            logger.critical("Failed to transition state to idle status: \((error as CustomDebugStringConvertible).debugDescription).")
        }
        
        await recoverUnfinishedWorkout()
    }
    
    /// Runs the operation once every operation enqueued before it has completed, so that changes of ``state`` are persisted in the order
    /// they happened and no change happens while the writes of an earlier one are pending.
    /// - note: The operation keeps whatever it captures alive until it has run.
    /// - throws: The returned task throws the error of the operation.
    @BackgroundActor
    private func enqueue<T: Sendable>(_ operation: @BackgroundActor @escaping () async throws -> T) -> Task<T, Error> {
        let previousOperation = lastOperation
        let task = Task { @BackgroundActor in
            await previousOperation?.value
            return try await operation()
        }
        lastOperation = Task { _ = await task.result }
        return task
    }
    
    @BackgroundActor
    private func recoverUnfinishedWorkout() async {
        _ = await enqueue { [self] in
            do {
                let date: Date = .now
                if let recovered = try await persistence.recoverUnfinishedWorkout() {
                    try state.startOrContinue(recovered.workout, on: date, runningPause: recovered.runningPause)
                }
            } catch {
                logger.error("Failed to recover unfinished workout: \((error as CustomDebugStringConvertible).debugDescription).")
            }
        }.result
    }
    
    @BackgroundActor
    private func startStreamingRecordingActorUpdates() async {
        var cancellables = Set<AnyCancellable>()
        startUserUpdates().eraseToAnyCancellable().store(in: &cancellables)
        startFitnessServicesStatusUpdates()?.eraseToAnyCancellable().store(in: &cancellables)
        startStateStatusUpdates().eraseToAnyCancellable().store(in: &cancellables)
        startStatePropertyUpdates(of: \.workoutType) { $0.workoutType = $1 }.eraseToAnyCancellable().store(in: &cancellables)
        startStatePropertyUpdates(of: \.distanceMeasurement) { $0.distance = $1 }.eraseToAnyCancellable().store(in: &cancellables)
        startStatePropertyUpdates(of: \.activeDuration) { $0.duration = $1 }.eraseToAnyCancellable().store(in: &cancellables)
        startStatePropertyUpdates(of: \.energyMeasurement) { $0.energy = $1 }.eraseToAnyCancellable().store(in: &cancellables)
        startStatePropertyUpdates(of: \.speedMeasurement) { $0.speed = $1 }.eraseToAnyCancellable().store(in: &cancellables)
        startStatePropertyUpdates(of: \.route) { $0.route = $1 }.eraseToAnyCancellable().store(in: &cancellables)
        await MainActor.run { self.cancellables = cancellables }
    }
    
    private func startStreamingMainActorUpdates() {
        startLocationUpdates().eraseToAnyCancellable().store(in: &cancellables)
        startLocationServiceStatusUpdates().eraseToAnyCancellable().store(in: &cancellables)
    }
    
    @BackgroundActor
    private func startUserUpdates() -> Task<Void, Never> {
        Task { [logger, weak self] in
            let (userStream, task): (AsyncThrowingStream<RawUser?, Error>, Task<Void, Never>)
            do {
                guard let database = self?.persistence else { throw WorkoutRecorderError.notInitialized }
                (userStream, task) = try await database.userStream()
            } catch {
                logger.fault("Could not start streaming user updates: \((error as CustomDebugStringConvertible).debugDescription)")
                return
            }
            do {
                for try await user in userStream where !Task.isCancelled {
                    guard let self, let user else { return }
                    state.update(basedOn: user)
                }
            } catch {
                logger.fault("User update streaming failed: \((error as CustomDebugStringConvertible).debugDescription)")
            }
            task.cancel()
        }
    }
    
    private func startLocationUpdates() -> Task<Void, Never> {
        let locationStream = Perceptions { [locationService] in locationService.location }.buffer(policy: .unbounded)
        return Task { [weak self] in
            for await location in locationStream where !Task.isCancelled {
                guard let self else { return }
                await process(location)
            }
        }
    }

    /// Processes a location of the location service, persists the resulting changes of the workout currently being recorded and then yields
    /// the resulting events to ``events``, in order with the other operations changing the recording state.
    /// - note: Returns once the changes are persisted or persisting them failed. The events are yielded in either case.
    func process(_ location: CLLocation?) async {
        _ = await enqueue { [self] in
            do {
                let previousRunningPause = state.runningPause
                let (sample, pause, events) = try state.processLocation(location, with: altitudeService?.altitude)
                defer { events.forEach { eventStream.continuation.yield($0) } }
                guard let identifier = state.workoutIdentifier else { return }
                let runningPause = state.runningPause
                let (distance, energy, repetitions) = (state.distance, state.energy, stepService?.stepCount)
                if let sample {
                    try await persistence.addRouteSample(
                        sample,
                        toWorkoutWith: identifier,
                        updatedDistance: distance,
                        updatedEnergy: energy,
                        updatedRepetitions: repetitions,
                        endedPause: pause,
                        runningPause: runningPause
                    )
                    let formattedTimestamp = sample.timestamp.formatted(dateFormat)
                    logger.info("Added sample for \(formattedTimestamp, privacy: .public) to route.")
                } else if pause != nil || runningPause != previousRunningPause {
                    try await persistence.updatePauses(ofWorkoutWith: identifier, endedPause: pause, runningPause: runningPause)
                }
            } catch {
                logger.error("Failed to process location: \((error as CustomDebugStringConvertible).debugDescription, privacy: .public).")
            }
        }.result
    }

    /// Persists the ended pause together with the pause running at the time of the call.
    @BackgroundActor
    private func updatePauses(ofWorkoutWith identifier: UUID, endedPause: RawWorkoutPause?) async throws {
        try await persistence.updatePauses(ofWorkoutWith: identifier, endedPause: endedPause, runningPause: state.runningPause)
    }
    
    private func startLocationServiceStatusUpdates() -> Task<Void, Never> {
        let statusStream = Perceptions { [locationService] in locationService.status }.buffer(policy: .unbounded)
        return Task { [weak self] in
            for await status in statusStream where !Task.isCancelled {
                guard let self else { return }
                await MainActor.run { permissionStatuses[.location] = status.permissionStatus }
                if case .failed(let error) = status {
                    await MainActor.run { failedDataTypeCollection[.location] = error }
                }
            }
        }
    }
    
    @BackgroundActor
    private func startFitnessServicesStatusUpdates() -> Task<Void, Never>? {
        guard altitudeService != nil || stepService != nil else { return nil }
        let statusStream = Perceptions { [altitudeService, stepService] in
            (altitudeService?.status, stepService?.status)
        }.buffer(policy: .unbounded)
        return Task { [weak self] in
            for await (altitudeServiceStatus, stepServiceStatus) in statusStream where !Task.isCancelled {
                guard let self else { return }
                let permissionStatus = PermissionStatus.leastPermissive(
                    of: [altitudeServiceStatus?.permissionStatus, stepServiceStatus?.permissionStatus].compactMap { $0 }
                )
                await MainActor.run { permissionStatuses[.motionAndFitness] = permissionStatus }
                if let altitudeServiceStatus, case .failed(let error) = altitudeServiceStatus {
                    await MainActor.run { failedDataTypeCollection[.preciseAltitude] = error }
                }
                if let stepServiceStatus, case .failed(let error) = stepServiceStatus {
                    await MainActor.run { failedDataTypeCollection[.steps] = error }
                }
            }
        }
    }
    
    @BackgroundActor
    private func startStateStatusUpdates() -> Task<Void, Never> {
        let statusStream = Perceptions { [state] in state.status }.buffer(policy: .unbounded)
        return Task { [weak self] in
            for await status in statusStream where !Task.isCancelled {
                guard let self else { return }
                altitudeService?.changeShouldRecord(status.isCollectingData)
                stepService?.changeShouldRecord(status.isCollectingData, lastStartDate: state.lastStartDate)
                await MainActor.run {
                    locationService.changeMode(to: status.isCollectingData ? .recording : .idle)
                    self.status = status
                }
            }
        }
    }
    
    @BackgroundActor
    private func startStatePropertyUpdates<T: Sendable>(
        of propertyKeyPath: KeyPath<WorkoutRecorderState, T>,
        updateClosure: @MainActor @escaping (WorkoutRecorder, T) -> Void
    ) -> Task<Void, Never> {
        let propertyStream = Perceptions { [state] in state[keyPath: propertyKeyPath] }.buffer(policy: .unbounded)
        return Task { [weak self] in
            for await property in propertyStream where !Task.isCancelled {
                guard let self else { return }
                await updateClosure(self, property)
            }
        }
    }
    
    @BackgroundActor
    var isCollectingData: Bool { state.status.isCollectingData }
    
    @BackgroundActor
    private func checkStartingConditions() async throws(WorkoutRecorderError) {
        let locationAuthorizationSufficient = await MainActor.run { locationService.status.authorizationSufficient }
        guard locationAuthorizationSufficient else { throw WorkoutRecorderError.locationAuthorizationInsufficient }
        guard state.status == .idle else { throw WorkoutRecorderError.alreadyRecording }
    }
    
    // MARK: Public API
    
    /// Starts the recording process for a workout.
    /// - throws: This method fails if this class has not been initialized or is currently in a failed or recording state.
    @BackgroundActor
    public func startRecording() async throws {
        try await enqueue { [self] in
            do {
                try await checkStartingConditions()
                let date: Date = .now
                let workout = try await persistence.initializeWorkout(with: state.workoutType, startDate: date)
                try state.startOrContinue(workout, on: date)
                logger.info("Started recording of a new workout.")
            } catch {
                logger.error("Failed to start recording of a new workout: \((error as CustomDebugStringConvertible).debugDescription).")
                throw error
            }
        }.value
    }
    
    /// Continues the recording process for a workout that has previously been ended.
    @BackgroundActor
    public func continueRecording(with identifier: UUID) async throws {
        try await enqueue { [self] in
            do {
                try await checkStartingConditions()
                let date: Date = .now
                let workout = try await persistence.continueWorkout(with: identifier, continueDate: date)
                try state.startOrContinue(workout, on: date)
                logger.info("Continued recording of workout with identifier \(identifier).")
            } catch {
                logger.error("Failed to continue recording: \((error as CustomDebugStringConvertible).debugDescription).")
                throw error
            }
        }.value
    }
    
    /// Pauses the recording process to be resumed in the near future.
    /// - throws: If the transition to a manually paused state fails, because no workout is being recorded or it is already manually paused,
    /// or if persisting the pause fails.
    /// - note: Data will be collected even while paused, but ignored in the statistic calculation. The resulting events are yielded to
    /// ``events`` once persisting the pause completed or failed.
    @BackgroundActor
    public func pauseRecording() async throws {
        try await enqueue { [self] in
            do {
                guard let identifier = state.workoutIdentifier else { throw WorkoutRecorderError.notRecording }
                let (pause, events) = try state.pause(on: .now)
                defer { events.forEach { eventStream.continuation.yield($0) } }
                try await updatePauses(ofWorkoutWith: identifier, endedPause: pause)
                logger.info("Paused active workout recording.")
            } catch {
                logger.error("Failed to pause active workout recording: \((error as CustomDebugStringConvertible).debugDescription).")
                throw error
            }
        }.value
    }
    
    /// Resumes the recording process after being paused through ``pauseRecording()``.
    /// - note: The resulting events are yielded to ``events`` once persisting the ended pause completed or failed.
    @BackgroundActor
    public func resumeRecording() async throws {
        try await enqueue { [self] in
            do {
                guard let identifier = state.workoutIdentifier else { throw WorkoutRecorderError.notRecording }
                let (pause, events) = try state.resume(on: .now)
                defer { events.forEach { eventStream.continuation.yield($0) } }
                try await updatePauses(ofWorkoutWith: identifier, endedPause: pause)
                logger.info("Resumed active workout recording.")
            } catch {
                logger.error("Failed to resume active workout recording: \((error as CustomDebugStringConvertible).debugDescription).")
                throw error
            }
        }.value
    }
    
    /// Ends the recording process and resets the workout recorder for the next recording.
    /// - returns: The finalized recorded workout if data was collected, `nil` otherwise.
    /// - throws: If this class is currently not recording a workout.
    @BackgroundActor
    public func endRecording() async throws -> RawWorkout? {
        try await enqueue { [self] in
            do {
                guard let identifier = state.workoutIdentifier else { throw WorkoutRecorderError.notRecording }
                let date: Date = .now
                let (pause, distance) = try state.end(on: date)
                let energy = Calculation.calculateBurnedEnergy(weight: state.user.weight, distance: distance, workoutType: state.workoutType)
                let workout = try await persistence.finalizeWorkout(
                    with: identifier,
                    endDate: date,
                    distance: distance,
                    energy: energy,
                    endedPause: pause
                )
                if workout == nil {
                    logger.info("Ended workout recording and discarded data.")
                } else {
                    logger.info("Ended workout recording for workout with identifier \(identifier).")
                }
                return workout
            } catch {
                logger.error("Failed to end workout recording: \((error as CustomDebugStringConvertible).debugDescription).")
                throw error
            }
        }.value
    }

    /// Discards the workout currently being recorded by ending the recording process and reseting the workout recorder for the next
    /// recording and deleting the workout from the database.
    /// - throws: If this class is currently not recording a workout.
    @BackgroundActor
    public func discardRecording() async throws {
        try await enqueue { [self] in
            do {
                guard let identifier = state.workoutIdentifier else { throw WorkoutRecorderError.notRecording }
                _ = try state.end(on: .now)
                try await persistence.delete(workoutWithIdentifier: identifier)
                logger.info("Discarded workout with identifier \(identifier).")
            } catch {
                logger.error("Failed to discard workout recording: \((error as CustomDebugStringConvertible).debugDescription).")
                throw error
            }
        }.value
    }

    /// Requests the specified permission if not already sufficiently granted.
    /// - throws: Throws if the permission cannot be requested. The error thrown should be displayed to the user together with the option to
    /// open the iOS app settings at ``UIApplication.openSettingsURLString`` by using ``UIApplication/open()``.
    @BackgroundActor
    public func requestAuthorization(for permission: WorkoutRecorderPermission) async throws {
        guard neededPermissions.contains(permission) else { return }
        switch permission {
        case .location:
            try await MainActor.run { try locationService.requestAuthorization() }
        case .motionAndFitness:
            try await altitudeService?.requestAuthorization()
            try await stepService?.requestAuthorization()
        }
        logger.info("Requested authorization for \(permission.debugDescription).")
    }

    /// Re-evaluates the authorization of the underlying services and updates ``permissionStatuses`` accordingly.
    /// - note: Changes made by the user in the Settings app are not observable for all permissions. Call this method whenever the
    /// permission statuses are about to be presented to the user or the app returns to the foreground.
    @BackgroundActor
    public func refreshPermissionStatuses() async {
        await MainActor.run { locationService.refreshStatus() }
        altitudeService?.refreshStatus()
        stepService?.refreshStatus()
    }

    /// Changes the workout type recorded by this class.
    /// - throws: Throws if a workout is currently running and modifying it in the database fails.
    @BackgroundActor
    public func changeWorkoutType(to type: WorkoutType) async throws {
        try await enqueue { [self] in
            let oldType = state.workoutType
            state.changeWorkoutType(to: type)
            guard let identifier = state.workoutIdentifier else { return }
            do {
                try await persistence.changeWorkoutType(ofWorkoutWith: identifier, to: type, updatedEnergy: state.energy)
                logger.info("Changed type of workout with identifier \(identifier) to \(type.debugDescription).")
            } catch {
                state.changeWorkoutType(to: oldType)
                let description = (error as CustomDebugStringConvertible).debugDescription
                logger.error("Failed to update type of workout with identifier \(identifier) to \(type.debugDescription): \(description).")
                throw error
            }
        }.value
    }
}
