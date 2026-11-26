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

@Observable
@BackgroundActor
class WorkoutRecorderState {
    
    typealias Status = WorkoutRecorderStatus
    private typealias Step = (distance: CLLocationDistance, startDate: Date, endDate: Date)
    
    private static let minimumDistance: CLLocationDistance = 5
    private static let minimumTimeDifference: TimeInterval = 0.5
    private static let maximumTimeDifference: TimeInterval = 10
    private static let minimumAutomaticPauseDuration: TimeInterval = 5
    
    private let logger = Logger(category: "WorkoutRecorderState")
    @ObservationIgnored private let userPreferences: UserPreferences
    
    private(set) var status: WorkoutRecorderStatus = .initializing
    private(set) var user: RawUser
    private(set) var workoutType: WorkoutType
    private(set) var distance: Double = .zero
    private var lastResumeDate: Date? = nil
    /// The date at which the status last changed from recording to paused, at which ``activeDurationBeforeLastPause`` applies while paused.
    private var lastPauseDate: Date?
    private var activeDurationBeforeLastPause: TimeInterval = .zero
    private(set) var workoutIdentifier: UUID?
    /// The date at which the current recording process was started (workout first started or continued).
    private(set) var lastStartDate: Date?
    private var lastLocation: CLLocation?
    /// The last location added to the workout route, including locations recorded during a pause.
    private var lastRecordedLocation: CLLocation?
    /// The absolute altitude of the first location for which relative altitude changes were used to refine the altitude measurement.
    private var baseAltitude: Double?
    private var manuallyPausedSince: Date?
    private var automaticallyPausedSince: Date?
    /// Whether the running automatic pause lasted long enough to pause the recording, continues after a manual resume or was restored.
    private var isAutomaticPauseConfirmed = false
    private var lastPauseStateChangeDate: Date?
    /// The stored and returned pauses that can still interrupt the step from the last recorded location to the next one.
    private var interruptingPauses: [RawWorkoutPause] = []
    /// The steps only excluded from the distance by the running automatic pause, added back if that pause gets discarded.
    private var stepsDuringDiscardablePause: [Step] = []
    /// The route distance and active duration at the start and end of the counted steps, sorted by distance, from which the splits are
    /// detected like ``Calculation/calculateSplits(from:splitDistance:)`` does.
    private var splitProgress: [WorkoutProgress] = []
    private var nextSplitNumber = 1
    private var splitDistance: Double { Measurement(value: 1, unit: userPreferences.safeDistanceUnit()).converted(to: .meters).value }
    private var splitProgressDistance: Double { splitProgress.last?.distance ?? .zero }
    private var discardablePauseStart: Date? { manuallyPausedSince == nil ? automaticallyPausedSince : nil }
    private var isInPausedState: Bool { manuallyPausedSince != nil || (automaticallyPausedSince != nil && isAutomaticPauseConfirmed) }

    private(set) var route: [CLLocationCoordinate2D] = []
    
    private var rollingDistance: Double = .zero
    private var rollingDuration: TimeInterval = .zero
    private var rollingSpeedSamples: [Step] = []
    
    var activeDuration: DynamicTimeInterval {
        guard status.isCollectingData, let lastResumeDate else { return .constant(0) }
        return if case .paused = status {
            .constant(activeDurationBeforeLastPause)
        } else {
            .increasing(since: lastResumeDate, offset: -activeDurationBeforeLastPause)
        }
    }
    
    var distanceMeasurement: Measurement<UnitLength> {
        guard status.isCollectingData else { return .init(value: 0, unit: .meters) }
        return .init(value: distance, unit: .meters)
    }
    
    var energy: Double? { Calculation.calculateBurnedEnergy(weight: user.weight, distance: distance, workoutType: workoutType) }
    var energyMeasurement: Measurement<UnitEnergy> {
        guard let energy else { return .init(value: 0, unit: .joules) }
        return .init(value: energy, unit: .joules)
    }
    
    var speedMeasurement: Measurement<UnitSpeed> {
        let speed = if status.isCollectingData, userPreferences.calculateRollingSpeed, rollingDistance > .zero, rollingDuration > .zero {
            rollingDistance / rollingDuration
        } else if status.isCollectingData, let lastLocation, lastLocation.speed >= .zero {
            lastLocation.speed
        } else {
            CLLocationSpeed.zero
        }
        return .init(value: speed, unit: .metersPerSecond)
    }
    
    init(user: RawUser, latestWorkoutType: WorkoutType?) {
        self.user = user
        self.userPreferences = .init(preferences: user.preferences)
        self.workoutType = userPreferences.defaultWorkoutType ?? latestWorkoutType ?? .running
    }
    
    func signalSuccessfulInitialization() throws(WorkoutRecorderError) {
        if case .failed = status {
            throw .inFailedState
        }
        status = .idle
    }
    
    func update(basedOn updatedUser: RawUser) {
        user = updatedUser
        userPreferences.update(basedOn: updatedUser.preferences)
        updateNextSplitNumberForSplitDistance()
    }
    
    func changeWorkoutType(to type: WorkoutType) {
        workoutType = type
    }
    
    /// The pause currently running, which needs to be persisted to restore it if the recording process is terminated.
    var runningPause: RunningPause? {
        if let manuallyPausedSince {
            .init(startDate: manuallyPausedSince, userInitiated: true)
        } else if let automaticallyPausedSince {
            .init(startDate: automaticallyPausedSince, userInitiated: false)
        } else {
            nil
        }
    }

    /// The distance is recalculated from the route and pauses of the workout, like the splits, and only taken from the workout if it has no
    /// route.
    /// - parameter runningPause: The pause that was running when the recording process of a recovered workout was terminated. The recording
    /// continues paused from its start date.
    func startOrContinue(_ workout: RawWorkout, on date: Date, runningPause: RunningPause? = nil) throws(WorkoutRecorderError) {
        try checkStatus()
        guard case .idle = status else { throw .alreadyRecording }
        workoutIdentifier = workout.id
        workoutType = workout.type
        distance = Calculation.calculateDistance(from: workout.route, and: workout.pauses) ?? workout.distance
        lastStartDate = date
        lastResumeDate = date
        lastLocation = nil
        route = workout.route.map(\.coordinate)
        let sortedRoute = workout.route.sorted(using: KeyPathComparator(\.timestamp))
        lastRecordedLocation = sortedRoute.last.map(CLLocation.init(routeSample:))
        interruptingPauses = workout.pauses.filter { pause in
            lastRecordedLocation.map { pause.endDate > $0.timestamp } ?? true
        }
        // TODO: add restore of rollingDistance, rollingDuration and rollingSpeedSamples
        if let lastPause = workout.pauses.max(by: { $0.endDate < $1.endDate }) {
            let lastActiveDuration = Calculation.calculateActiveDuration(
                startDate: workout.startDate,
                endDate: lastPause.endDate,
                pauses: workout.pauses
            ) ?? .zero
            activeDurationBeforeLastPause = lastActiveDuration
        }
        lastPauseStateChangeDate = date
        let openEndedPause = runningPause.map { runningPause in
            RawWorkoutPause(startDate: runningPause.startDate, endDate: .distantFuture, userInitiated: runningPause.userInitiated)
        }
        let progress = Calculation.calculateProgress(
            from: workout.route,
            pauses: workout.pauses + [openEndedPause].compactMap { $0 },
            startDate: workout.startDate,
            endDate: nil
        )
        restoreSplitProgress(progress)
        guard let runningPause, let openEndedPause else { try transition(to: .recording); return }
        distance = Calculation.calculateDistance(from: workout.route, and: workout.pauses + [openEndedPause]) ?? .zero
        activeDurationBeforeLastPause = Calculation.calculateActiveDuration(
            startDate: workout.startDate,
            endDate: runningPause.startDate,
            pauses: workout.pauses
        ) ?? .zero
        lastPauseDate = runningPause.startDate
        if runningPause.userInitiated {
            manuallyPausedSince = runningPause.startDate
        } else {
            automaticallyPausedSince = runningPause.startDate
            isAutomaticPauseConfirmed = true
            stepsDuringDiscardablePause = zip(sortedRoute, sortedRoute.dropFirst()).compactMap { previousSample, sample in
                guard runningPause.startDate < sample.timestamp, !workout.pauses.contains(where: { pause in
                    pause.interrupts(stepFrom: previousSample.timestamp, to: sample.timestamp)
                }) else { return nil }
                let stepDistance = CLLocation(routeSample: sample).distance(from: CLLocation(routeSample: previousSample))
                return (stepDistance, previousSample.timestamp, sample.timestamp)
            }
        }
        try transition(to: .paused(manual: runningPause.userInitiated))
    }
    
    func pause(on date: Date) throws(WorkoutRecorderError) -> (pause: RawWorkoutPause?, events: [WorkoutRecorderEvent]) {
        try pause(manual: true, on: date)
    }
    
    func resume(on date: Date) throws(WorkoutRecorderError) -> (pause: RawWorkoutPause?, events: [WorkoutRecorderEvent]) {
        try resume(manual: true, on: date)
    }
    
    /// - returns: The running pause to persist, if any, and the final distance of the workout.
    func end(on date: Date) throws(WorkoutRecorderError) -> (pause: RawWorkoutPause?, distance: Double) {
        try checkStatus()
        guard status.isCollectingData else { throw WorkoutRecorderError.notRecording }
        let runningPause: RawWorkoutPause? = if let manuallyPausedSince {
            .init(startDate: manuallyPausedSince, endDate: date, userInitiated: true)
        } else if let automaticallyPausedSince, automaticallyPausedSince.distance(to: date) >= Self.minimumAutomaticPauseDuration {
            .init(startDate: automaticallyPausedSince, endDate: date, userInitiated: false)
        } else {
            nil
        }
        let finalDistance = if runningPause == nil {
            stepsDuringDiscardablePause.reduce(distance) { $0 + $1.distance }
        } else {
            distance
        }
        distance = .zero
        lastResumeDate = nil
        lastPauseDate = nil
        activeDurationBeforeLastPause = .zero
        workoutIdentifier = nil
        lastStartDate = nil
        lastRecordedLocation = nil
        baseAltitude = nil
        manuallyPausedSince = nil
        automaticallyPausedSince = nil
        isAutomaticPauseConfirmed = false
        lastPauseStateChangeDate = nil
        interruptingPauses.removeAll()
        stepsDuringDiscardablePause.removeAll()
        splitProgress.removeAll()
        nextSplitNumber = 1
        route.removeAll()
        rollingDistance = .zero
        rollingDuration = .zero
        rollingSpeedSamples.removeAll()
        try transition(to: .idle)
        return (runningPause, finalDistance)
    }
    
    /// - returns: The route sample to persist, if the location was added to the route, the pause to persist, if it ended or was superseded,
    /// and the events in order: the changes of the paused state, then the splits completed by steps added back by discarding an automatic
    /// pause, then the splits completed by the step to the location.
    func processLocation(
        _ location: CLLocation?,
        with altitude: AltitudeService.AltitudeSample?
    ) throws -> (sample: RawWorkoutRouteDataSample?, pause: RawWorkoutPause?, events: [WorkoutRecorderEvent]) {
        if let lastStartDate, let location, location.timestamp < lastStartDate { return (nil, nil, []) }
        lastLocation = location
        guard status.isCollectingData, let location else { return (nil, nil, []) }
        var events = confirmAutomaticPause(basedOn: location)
        guard location.timestamp > lastRecordedLocation?.timestamp ?? .distantPast,
              location.horizontalAccuracy >= .zero,
              location.horizontalAccuracy < userPreferences.requiredGPSAccuracy
        else { return (nil, nil, events) }
        let (pause, pauseEvents) = try updateAutomaticPause(basedOn: location)
        events += pauseEvents
        if let lastRecordedLocation {
            let distanceSinceLastSample = location.distance(from: lastRecordedLocation)
            let durationSinceLastSample = lastRecordedLocation.timestamp.distance(to: location.timestamp)
            guard durationSinceLastSample >= Self.minimumTimeDifference
                    && (distanceSinceLastSample > Self.minimumDistance || durationSinceLastSample > Self.maximumTimeDifference)
            else { return (nil, pause, events) }
        }
        var sample = RawWorkoutRouteDataSample(from: location)
        refineSample(&sample, with: altitude)
        route.append(location.coordinate)
        if let lastRecordedLocation { events += recordStep(from: lastRecordedLocation, to: location) }
        lastRecordedLocation = location
        interruptingPauses.removeAll { $0.endDate <= location.timestamp }
        return (sample, pause, events)
    }
    
    // MARK: Private
    
    /// - note: Counts the step like ``Calculation/calculateDistance(from:and:)`` does with the pauses returned so far. A running manual
    /// pause is treated as open-ended, while steps during a running automatic pause are held back until it is kept or discarded.
    /// - returns: The splits completed by the step.
    private func recordStep(from previousLocation: CLLocation, to location: CLLocation) -> [WorkoutRecorderEvent] {
        let isInterrupted = interruptingPauses.contains { pause in
            pause.interrupts(stepFrom: previousLocation.timestamp, to: location.timestamp)
        } || manuallyPausedSince.map { $0 < location.timestamp } == true
        guard !isInterrupted else { return [] }
        let step: Step = (location.distance(from: previousLocation), previousLocation.timestamp, location.timestamp)
        if let discardablePauseStart, discardablePauseStart < location.timestamp {
            stepsDuringDiscardablePause.append(step)
            return []
        } else {
            return addToDistance(step)
        }
    }
    
    /// - returns: The splits completed by the step.
    private func addToDistance(_ step: Step) -> [WorkoutRecorderEvent] {
        distance += step.distance
        rollingSpeedSamples.append(step)
        var newRollingDistance = rollingDistance + step.distance
        var newRollingDuration = rollingDuration + step.startDate.distance(to: step.endDate)
        var index = Int.zero
        while newRollingDistance > 1000, index < rollingSpeedSamples.count {
            guard let sample = rollingSpeedSamples[safeIndex: index] else { break }
            newRollingDistance -= sample.distance
            newRollingDuration -= sample.startDate.distance(to: sample.endDate)
            index += 1
        }
        if index > .zero { rollingSpeedSamples.removeFirst(index) }
        rollingDistance = newRollingDistance
        rollingDuration = newRollingDuration
        return addSplitProgress(
            ofStep: step.distance,
            from: activeDuration(at: step.startDate),
            to: activeDuration(at: step.endDate)
        )
    }
    
    /// The active duration at a date, derived from the active duration at the last change between recording and paused and the pauses that
    /// can still interrupt a step.
    /// - note: While paused, only valid up to the date at which the status last changed to paused, which holds for the dates of the steps
    /// counted towards the distance.
    private func activeDuration(at date: Date) -> TimeInterval {
        guard let anchorDate = status == .recording ? lastResumeDate : lastPauseDate else { return activeDurationBeforeLastPause }
        let pauseDuration = interruptingPauses.reduce(TimeInterval.zero) { duration, pause in
            duration + max(max(pause.startDate, date).distance(to: min(pause.endDate, anchorDate)), .zero)
        }
        return activeDurationBeforeLastPause + anchorDate.distance(to: date) + pauseDuration
    }
    
    /// - parameter progress: The progress already recorded, whose completed splits are not reported.
    private func restoreSplitProgress(_ progress: [WorkoutProgress]) {
        splitProgress = progress
        updateNextSplitNumberForSplitDistance()
    }
    
    /// Makes the split of the current split distance containing the current distance the split in progress, so splits ending at or below
    /// the current distance are not reported.
    private func updateNextSplitNumberForSplitDistance() {
        nextSplitNumber = firstSplitNumber(endingAbove: splitProgressDistance)
    }
    
    /// - returns: A `splitCompleted` event for every split the step completed, in order.
    private func addSplitProgress(
        ofStep stepDistance: Double,
        from startActiveDuration: TimeInterval,
        to endActiveDuration: TimeInterval
    ) -> [WorkoutRecorderEvent] {
        let splitDistance = splitDistance
        let start = WorkoutProgress(distance: splitProgressDistance, activeDuration: startActiveDuration)
        if splitProgress.last != start { splitProgress.append(start) }
        splitProgress.append(.init(distance: start.distance + stepDistance, activeDuration: endActiveDuration))
        var events: [WorkoutRecorderEvent] = []
        while let split = Calculation.calculateSplit(number: nextSplitNumber, splitDistance: splitDistance, from: splitProgress) {
            events.append(.splitCompleted(at: Double(split.number) * splitDistance, duration: split.activeDuration))
            nextSplitNumber += 1
        }
        return events
    }
    
    /// - returns: The number of the first split whose end lies above the distance, compared like
    /// ``Calculation/calculateSplit(number:splitDistance:from:)`` does.
    private func firstSplitNumber(endingAbove distance: Double) -> Int {
        let splitDistance = splitDistance
        var number = max(1, Int((distance / splitDistance).rounded(.down)))
        while number > 1, Double(number - 1) * splitDistance > distance { number -= 1 }
        while Double(number) * splitDistance <= distance { number += 1 }
        return number
    }
    
    /// Confirms the running automatic pause once a location is at least ``minimumAutomaticPauseDuration`` after its start.
    /// - returns: The `paused` event if this paused the recording, which a running manual pause already does.
    private func confirmAutomaticPause(basedOn location: CLLocation) -> [WorkoutRecorderEvent] {
        guard let automaticallyPausedSince, !isAutomaticPauseConfirmed,
              automaticallyPausedSince.distance(to: location.timestamp) >= Self.minimumAutomaticPauseDuration
        else { return [] }
        let wasInPausedState = isInPausedState
        isAutomaticPauseConfirmed = true
        return pausedStateEvents(from: wasInPausedState, on: automaticallyPausedSince)
    }
    
    /// - note: Ends a running automatic pause once automatic pauses no longer apply to the workout type or user preferences.
    private func updateAutomaticPause(
        basedOn location: CLLocation
    ) throws(WorkoutRecorderError) -> (pause: RawWorkoutPause?, events: [WorkoutRecorderEvent]) {
        guard userPreferences.pauseAutomatically, let thresholds = workoutType.automaticPauseThresholds else {
            guard automaticallyPausedSince != nil else { return (nil, []) }
            logger.info("Ending automatic pause as it no longer applies.")
            return try resume(manual: false, on: location.timestamp)
        }
        guard location.speed >= .zero else { return (nil, []) }
        if automaticallyPausedSince == nil, location.speed < thresholds.pauseThreshold {
            return try pause(manual: false, on: location.timestamp)
        } else if automaticallyPausedSince != nil, location.speed > thresholds.resumeThreshold {
            return try resume(manual: false, on: location.timestamp)
        }
        return (nil, [])
    }
    
    /// - returns: The running automatic pause if it was superseded by a manual pause, and the `paused` event if the recording became
    /// paused.
    private func pause(
        manual: Bool,
        on date: Date
    ) throws(WorkoutRecorderError) -> (pause: RawWorkoutPause?, events: [WorkoutRecorderEvent]) {
        try checkStatus()
        guard status.isCollectingData else { throw .notRecording }
        let date = max(date, lastPauseStateChangeDate ?? date)
        let wasInPausedState = isInPausedState
        var supersededPause: RawWorkoutPause? = nil
        if manual {
            guard manuallyPausedSince == nil else { throw .alreadyPaused }
            manuallyPausedSince = date
            if let automaticallyPausedSince {
                supersededPause = .init(startDate: automaticallyPausedSince, endDate: date, userInitiated: false)
                stepsDuringDiscardablePause.removeAll()
            }
        } else {
            guard automaticallyPausedSince == nil else { throw .alreadyPaused }
            automaticallyPausedSince = date
            isAutomaticPauseConfirmed = false
        }
        logger.info("Started \(manual ? "manual" : "automatic") pause.")
        try applyPauseStateChange(on: date)
        if let supersededPause { interruptingPauses.append(supersededPause) }
        return (supersededPause, pausedStateEvents(from: wasInPausedState, on: date))
    }
    
    /// - returns: The pause that ended, unless it was covered by a manual pause or too short to be kept, and the events in order: the
    /// `resumed` event if the recording stopped being paused, then the splits completed by the steps added back by discarding an automatic
    /// pause. An automatic pause continuing after a manual resume counts as confirmed.
    private func resume(
        manual: Bool,
        on date: Date
    ) throws(WorkoutRecorderError) -> (pause: RawWorkoutPause?, events: [WorkoutRecorderEvent]) {
        try checkStatus()
        guard status.isCollectingData else { throw .notRecording }
        let date = max(date, lastPauseStateChangeDate ?? date)
        let wasInPausedState = isInPausedState
        var endedPause: RawWorkoutPause? = nil
        var addedBackSteps: [Step] = []
        if manual {
            guard let manuallyPausedSince else { throw .notPaused }
            self.manuallyPausedSince = nil
            if automaticallyPausedSince != nil {
                automaticallyPausedSince = date
                isAutomaticPauseConfirmed = true
            }
            endedPause = .init(startDate: manuallyPausedSince, endDate: date, userInitiated: true)
        } else {
            guard let automaticallyPausedSince else { throw .notPaused }
            self.automaticallyPausedSince = nil
            isAutomaticPauseConfirmed = false
            let pauseDuration = automaticallyPausedSince.distance(to: date)
            if manuallyPausedSince != nil {
                endedPause = nil
            } else if pauseDuration >= Self.minimumAutomaticPauseDuration {
                endedPause = .init(startDate: automaticallyPausedSince, endDate: date, userInitiated: false)
                stepsDuringDiscardablePause.removeAll()
            } else {
                activeDurationBeforeLastPause += pauseDuration
                addedBackSteps = stepsDuringDiscardablePause
                stepsDuringDiscardablePause.removeAll()
                logger.info("Discarded automatic pause due to low duration.")
            }
        }
        logger.info("Ended \(manual ? "manual" : "automatic") pause.")
        try applyPauseStateChange(on: date)
        if let endedPause { interruptingPauses.append(endedPause) }
        return (endedPause, pausedStateEvents(from: wasInPausedState, on: date) + addedBackSteps.flatMap(addToDistance))
    }
    
    private func pausedStateEvents(from wasInPausedState: Bool, on date: Date) -> [WorkoutRecorderEvent] {
        switch (wasInPausedState, isInPausedState) {
        case (false, true): [.paused(since: date)]
        case (true, false): [.resumed(at: date)]
        default: []
        }
    }
    
    private func applyPauseStateChange(on date: Date) throws(WorkoutRecorderError) {
        let newStatus: Status = if manuallyPausedSince != nil {
            .paused(manual: true)
        } else if automaticallyPausedSince != nil {
            .paused(manual: false)
        } else {
            .recording
        }
        if status == .recording, newStatus != .recording {
            updateActiveDurationBeforeLastPause(for: date)
            lastPauseDate = date
        } else if status != .recording, newStatus == .recording {
            lastResumeDate = date
        }
        lastPauseStateChangeDate = date
        try transition(to: newStatus)
    }
    
    private func updateActiveDurationBeforeLastPause(for pauseDate: Date) {
        guard let lastResumeDate else { return }
        let activeDuration = activeDurationBeforeLastPause + lastResumeDate.distance(to: pauseDate)
        activeDurationBeforeLastPause = activeDuration
    }
    
    private func transition(to newStatus: Status) throws(WorkoutRecorderError) {
        try checkStatus()
        guard status != newStatus else { return }
        switch (status, newStatus) {
        case (.recording, .idle), (.paused, .idle), (.idle, .recording), (.idle, .paused),
            (.recording, .paused), (.paused, .recording), (.paused, .paused):
            break
        case (_, .failed(let error)):
            logger.critical("Failed internally: \((error as CustomDebugStringConvertible).debugDescription).")
        default:
            logger.fault("Tried to illegally transition from status \(self.status.debugDescription) to \(newStatus.debugDescription).")
            throw .invalidStatusTransition
        }
        status = newStatus
        logger.info("Transitioned to status \(newStatus.debugDescription).")
    }
    
    private func checkStatus() throws(WorkoutRecorderError) {
        if case .failed = status {
            throw .inFailedState
        } else if case .initializing = status {
            throw .notInitialized
        }
    }
    
    private func refineSample(_ sample: inout RawWorkoutRouteDataSample, with altitudeSample: AltitudeService.AltitudeSample?) {
        guard let altitudeSample else { return }
        if altitudeSample.isAbsolute {
            sample.altitude = Float(altitudeSample.altitude)
        } else if let baseAltitude {
            sample.altitude = Float(baseAltitude + altitudeSample.altitude)
        } else {
            baseAltitude = Double(sample.altitude) - altitudeSample.altitude
        }
    }
}
