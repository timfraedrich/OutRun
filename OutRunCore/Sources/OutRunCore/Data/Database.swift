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
import CoreData
import Foundation
import Perception
import SwiftData

actor Database: ModelActor {
    
    public nonisolated let modelContainer: ModelContainer
    public nonisolated let modelExecutor: any ModelExecutor
    
    init(modelContainer: ModelContainer) async throws {
        self.modelContainer = modelContainer
        let modelContext = ModelContext(modelContainer)
        modelExecutor = DefaultSerialModelExecutor(modelContext: modelContext)
    }
    
    // MARK: - Recording
    
    /// Initializes a workout for live recording.
    /// - returns: The identifier of the initialized workout.
    /// - throws: Throws if saving the workout fails.
    func initializeWorkout(with type: WorkoutType, startDate: Date) throws -> RawWorkout {
        let workout = Workout(
            type: type,
            distance: .zero,
            startDate: startDate,
            endDate: nil,
            energy: nil,
            repetitions: nil,
            isRace: false,
            name: nil,
            comment: nil,
            creationDate: .now,
            source: .native
        )
        modelContext.insert(workout)
        try modelContext.save()
        return RawWorkout(workout: workout)
    }
    
    /// Continues a workout that has previously been finished.
    /// - returns: The current state of the workout to restore the recording process.
    /// - throws: Throws if the workout cannot be found, is not yet finished or saving changes fails.
    /// - note: A user initiated pause from the current endDate to the continueDate is added to the workout to indicate that the user
    /// interrupted the recording process. This can lead to a very long pause in the workout. For UX reasons the user should only be able to
    /// continue very recently finished workouts.
    func continueWorkout(with identifier: UUID, continueDate: Date) throws -> RawWorkout {
        let workout = try fetchWorkout(with: identifier)
        guard let endDate = workout.endDate else { throw DatabaseError.workoutNotFinished }
        workout.endDate = nil
        modelContext.insert(WorkoutPause(startDate: endDate, endDate: continueDate, userInitiated: true, workout: workout))
        workout.runningPauseStartDate = nil
        workout.runningPauseUserInitiated = nil
        workout.lastEditDate = .now
        try modelContext.save()
        return RawWorkout(workout: workout)
    }
    
    /// Adds a route sample to a workout currently being recorded and stores the pauses of the workout with it in one save.
    /// - parameter endedPause: The pause that ended with the sample, if any.
    /// - parameter runningPause: The pause running now, `nil` if none is. Every call overwrites the stored running pause, so callers must
    /// pass the pause running now, not only a pause that just started.
    /// - throws: Throws if the workout cannot be found, is already finished or saving it fails.
    func addRouteSample(
        _ sample: RawWorkoutRouteDataSample,
        toWorkoutWith identifier: UUID,
        updatedDistance: Double,
        updatedEnergy: Double?,
        updatedRepetitions: Int?,
        endedPause: RawWorkoutPause?,
        runningPause: RunningPause?
    ) throws {
        let workout = try fetchWorkout(with: identifier)
        guard workout.endDate == nil else { throw DatabaseError.workoutAlreadyFinished }
        modelContext.insert(WorkoutRouteDataSample(from: sample, attachTo: workout))
        if let endedPause { modelContext.insert(WorkoutPause(from: endedPause, attachTo: workout)) }
        workout.runningPauseStartDate = runningPause?.startDate
        workout.runningPauseUserInitiated = runningPause?.userInitiated
        workout.distance = updatedDistance
        if let updatedEnergy = updatedEnergy { workout.energy = updatedEnergy }
        if let updatedRepetitions = updatedRepetitions { workout.repetitions = updatedRepetitions }
        workout.lastEditDate = .now
        try modelContext.save()
    }
    
    /// Finalizes a workout currently being recorded with its final distance and energy and saves or discards it based on that distance.
    /// - parameter endedPause: The pause that ended with the workout, if any, stored in the same save. The stored running pause is cleared.
    /// - returns: A `RawWorkout` representing the final recorded workout if the final distance is larger than zero, `nil` otherwise.
    /// - throws: Throws if the workout cannot be found, is already finished or saving it fails.
    func finalizeWorkout(
        with identifier: UUID,
        endDate: Date,
        distance: Double,
        energy: Double?,
        endedPause: RawWorkoutPause?
    ) throws -> RawWorkout? {
        let workout = try fetchWorkout(with: identifier)
        guard workout.endDate == nil else { throw DatabaseError.workoutAlreadyFinished }
        if let endedPause { modelContext.insert(WorkoutPause(from: endedPause, attachTo: workout)) }
        if distance > .zero {
            workout.distance = distance
            workout.energy = energy
            workout.endDate = endDate
            workout.runningPauseStartDate = nil
            workout.runningPauseUserInitiated = nil
            workout.lastEditDate = .now
            try modelContext.save()
            return RawWorkout(workout: workout)
        } else {
            modelContext.delete(workout)
            try modelContext.save()
            return nil
        }
    }
    
    /// Stores the pause that ended and the pause running now of a workout currently being recorded in one save.
    /// - throws: Throws if the workout cannot be found, is already finished or saving it fails.
    func updatePauses(ofWorkoutWith identifier: UUID, endedPause: RawWorkoutPause?, runningPause: RunningPause?) throws {
        let workout = try fetchWorkout(with: identifier)
        guard workout.endDate == nil else { throw DatabaseError.workoutAlreadyFinished }
        if let endedPause { modelContext.insert(WorkoutPause(from: endedPause, attachTo: workout)) }
        workout.runningPauseStartDate = runningPause?.startDate
        workout.runningPauseUserInitiated = runningPause?.userInitiated
        workout.lastEditDate = .now
        try modelContext.save()
    }

    /// Fetches the unfinished workout started last to recover the recording process after termination.
    /// - returns: The unfinished workout and the pause that was running when the recording process was terminated. Without a stored
    /// running pause, an automatic pause from the `lastEditDate` is stored and returned, since nothing was recorded after it. `nil` if
    /// there is no workout to recover.
    /// - throws: Throws if fetching the workout or storing the automatic pause fails. The method will **not** throw if there is no workout
    /// to recover.
    /// - note: A stored running pause without `runningPauseUserInitiated` is treated as automatic.
    func recoverUnfinishedWorkout() throws -> (workout: RawWorkout, runningPause: RunningPause)? {
        var descriptor = FetchDescriptor<Workout>(
            predicate: #Predicate { $0.endDate == nil },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        guard let workout = try modelContext.fetch(descriptor).first else { return nil }
        let runningPause: RunningPause
        if let startDate = workout.runningPauseStartDate {
            runningPause = .init(startDate: startDate, userInitiated: workout.runningPauseUserInitiated ?? false)
        } else {
            runningPause = .init(startDate: workout.lastEditDate, userInitiated: false)
            workout.runningPauseStartDate = runningPause.startDate
            workout.runningPauseUserInitiated = runningPause.userInitiated
            try modelContext.save()
        }
        return (RawWorkout(workout: workout), runningPause)
    }
    
    /// Changes the workout type and updates the energy value of a workout currently being recorded.
    /// - returns: The workout whose type was changed.
    /// - throws: Throws if the workout cannot be found, is already finished or saving it fails.
    @discardableResult
    func changeWorkoutType(
        ofWorkoutWith identifier: UUID,
        to type: WorkoutType,
        updatedEnergy: Double?
    ) throws -> RawWorkout {
        let workout = try fetchWorkout(with: identifier)
        guard workout.endDate == nil else { throw DatabaseError.workoutAlreadyFinished }
        workout.type = type
        workout.energy = updatedEnergy
        workout.lastEditDate = .now
        try modelContext.save()
        return RawWorkout(workout: workout)
    }
    
    /// Fetches the workout type of the last started workout in the database, `nil` if fetching fails or no workout exists in the database.
    func fetchLatestWorkoutType() -> WorkoutType? {
        let sortDescriptor = SortDescriptor<Workout>(\.startDate, order: .reverse)
        var fetchDescriptor = FetchDescriptor<Workout>(sortBy: [sortDescriptor])
        fetchDescriptor.fetchLimit = 1
        fetchDescriptor.propertiesToFetch = [\.rawType]
        return try? modelContext.fetch(fetchDescriptor).first?.type
    }
    
    // MARK: Workouts
    
    func insert(_ rawWorkout: RawWorkout) throws {
        try insert([rawWorkout])
    }
    
    func insert(_ rawWorkouts: [RawWorkout]) throws {
        rawWorkouts.forEach(stageInsert)
        try modelContext.save()
    }
    
    private func stageInsert(of rawWorkout: RawWorkout) {
        let workout = Workout(from: rawWorkout)
        workout.route = rawWorkout.route.map { WorkoutRouteDataSample.init(from: $0) }
        workout.heartRates = rawWorkout.heartRates.map { WorkoutHeartRateDataSample(from: $0) }
        workout.pauses = rawWorkout.pauses.map { WorkoutPause(from: $0) }
        workout.events = rawWorkout.events.map { WorkoutEvent(from: $0) }
        workout.serviceMappings = rawWorkout.serviceMappings.map { SyncServiceMapping(from: $0) }
        modelContext.insert(workout)
    }
    
    func queryWorkoutRoute(for identifier: UUID) async throws -> [RawWorkoutRouteDataSample] {
        let workout = try fetchWorkout(with: identifier)
        return workout.route.sorted(by: { $0.timestamp > $1.timestamp }).map(RawWorkoutRouteDataSample.init)
    }
    
    func delete(workoutWithIdentifier identifier: UUID) throws {
        let databaseWorkout = try fetchWorkout(with: identifier)
        modelContext.delete(databaseWorkout)
        try modelContext.save()
    }
    
    // MARK: - User
    
    func insert(_ rawUser: RawUser) throws {
        guard try modelContext.fetchCount(FetchDescriptor<User>()) == .zero else { throw DatabaseError.userAlreadyPresent }
        let user = User(from: rawUser)
        user.lastEditDate = .now
        modelContext.insert(user)
        try modelContext.save()
    }
    
    func userStream() throws -> (stream: AsyncThrowingStream<RawUser?, Error>, task: Task<Void, Never>) {
        let (stream, continuation) = AsyncThrowingStream<RawUser?, Error>.makeStream(bufferingPolicy: .unbounded)
        let task = Task {
            var descriptor = FetchDescriptor<User>()
            descriptor.fetchLimit = 1
            do {
                let user = try modelContext.fetch(descriptor).first.map(RawUser.init)
                continuation.yield(user)
                var lastUser: RawUser? = user
                let didSaveSequence = NotificationCenter.default.notifications(named: ModelContext.didSave).buffer(policy: .unbounded)
                for await _ in didSaveSequence where !Task.isCancelled {
                    let user = try modelContext.fetch(descriptor).first.map(RawUser.init)
                    guard user != lastUser else { continue }
                    continuation.yield(user)
                    lastUser = user
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        return (stream, task)
    }
    
    private func fetchUser() throws -> User {
        var descriptor = FetchDescriptor<User>()
        descriptor.fetchLimit = 1
        guard let user = try modelContext.fetch(descriptor).first else { throw DatabaseError.objectNotFound }
        return user
    }

    func fetchOptionalUser() throws -> RawUser? {
        do {
            return try fetchUser()
        } catch DatabaseError.objectNotFound {
            return nil
        } catch {
            throw error
        }
    }
    
    func fetchUser() throws -> RawUser {
        let user: User = try fetchUser()
        return RawUser(from: user)
    }
    
    @discardableResult
    func updateUserPreferences(_ preferences: RawPreferences) throws -> RawUser {
        let user: User = try fetchUser()
        if user.preferences != preferences {
            user.preferences = preferences
            user.lastEditDate = .now
            try modelContext.save()
        }
        return RawUser(from: user)
    }
    
    @discardableResult
    func updateUserProperties(
        id: UUID?? = .none,
        name: String? = .none,
        birthday: Day?? = .none,
        weight: Double?? = .none,
        sex: Sex?? = .none
    ) throws -> RawUser {
        let user: User = try fetchUser()
        if let id { user.id = id }
        if let name { user.name = name }
        if let birthday { user.birthday = birthday }
        if let weight { user.weight = weight }
        if let sex { user.sex = sex }
        user.lastEditDate = .now
        try modelContext.save()
        return RawUser(from: user)
    }
    
    func deleteUser() throws {
        let user: User = try fetchUser()
        modelContext.delete(user)
        try modelContext.save()
    }
    
    // MARK: - Syncing
    
    /// Fetches the change history in the date range in ascending order.
    nonisolated func historySequence(in dateRange: Range<Date>) -> any AsyncSequence<[HistoryChange], Error> {
        let sortDescriptor: SortDescriptor<DefaultHistoryTransaction> = .init(\.token, order: .forward)
        let (stream, continuation) = AsyncThrowingStream<[HistoryChange], Error>.makeStream()
        let task = Task {
            let context = ModelContext(modelContainer)
            var lastToken: DefaultHistoryToken?
            do {
                repeat {
                    guard !Task.isCancelled else { break }
                    let predicate: Predicate<DefaultHistoryTransaction>
                    if let lastToken {
                        predicate = #Predicate { $0.timestamp >= dateRange.lowerBound && $0.timestamp < dateRange.upperBound && $0.token > lastToken }
                    } else {
                        predicate = #Predicate { $0.timestamp >= dateRange.lowerBound && $0.timestamp < dateRange.upperBound }
                    }
                    var descriptor = HistoryDescriptor<DefaultHistoryTransaction>(predicate: predicate)
                    descriptor.fetchLimit = 1
                    if #available(iOS 26, *) {
                        descriptor.sortBy = [sortDescriptor]
                    }
                    var history = try context.fetchHistory(descriptor)
                    if #unavailable(iOS 26) {
                        history.sort(using: sortDescriptor)
                    }
                    guard let transaction = history.first else { break }
                    let changes = transaction.changes.filter { change in
                        switch change {
                        case .insert(let insert): insert is any HistoryInsert<Workout>
                        case .update(let update): update is any HistoryUpdate<Workout>
                        case .delete(let delete): delete is any HistoryDelete<Workout>
                        default: false
                        }
                    }
                    if !changes.isEmpty {
                        continuation.yield(changes)
                    }
                    lastToken = transaction.token
                } while true
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }
    
    func fetchWorkout(for identifier: UUID) throws -> RawWorkout {
        RawWorkout(workout: try fetchWorkout(with: identifier))
    }
    
    func fetchWorkout(for identifier: PersistentIdentifier) throws -> RawWorkout {
        var descriptor = FetchDescriptor<Workout>(predicate: #Predicate { $0.persistentModelID == identifier })
        descriptor.fetchLimit = 1
        guard let workout = try modelContext.fetch(descriptor).first else { throw DatabaseError.objectNotFound }
        return RawWorkout(workout: workout)
    }
    
    func fetchSyncServiceState(for identifier: String) throws -> RawSyncServiceState {
        let state = try fetchSyncServiceState(with: identifier)
        return RawSyncServiceState(from: state)
    }
    
    func upsertSyncServiceState(_ rawState: RawSyncServiceState) throws {
        do {
            let state = try fetchSyncServiceState(with: rawState.id)
            state.lastSyncDate = rawState.lastSyncDate
            state.lastSyncMode = rawState.lastSyncMode
            state.preferences = rawState.preferences
        } catch DatabaseError.objectNotFound {
            modelContext.insert(SyncServiceState(from: rawState))
        }
        try modelContext.save()
    }

    func upsertSyncServiceMapping(_ mapping: RawSyncServiceMapping, forWorkoutWith workoutId: UUID) throws {
        let workout = try fetchWorkout(with: workoutId)
        if let existing = workout.serviceMappings.first(where: { $0.serviceIdentifier == mapping.serviceIdentifier }) {
            // Saving triggers another sync, so an unchanged mapping must not be saved to avoid an endless sync loop.
            guard RawSyncServiceMapping(from: existing) != mapping else { return }
            existing.externalId = mapping.externalId
            existing.externalUrl = mapping.externalUrl
            existing.lastEditDateSynced = mapping.lastEditDateSynced
            existing.syncStatus = mapping.syncStatus
        } else {
            workout.serviceMappings.append(SyncServiceMapping(from: mapping))
        }
        try modelContext.save()
    }

    func fetchFinishedWorkouts(startingFrom date: Date) throws -> [RawWorkout] {
        let descriptor = FetchDescriptor<Workout>(predicate: #Predicate {
            $0.endDate != nil && $0.startDate >= date
        })
        return try modelContext.fetch(descriptor).map(RawWorkout.init)
    }
    
    /// Fetches workouts that need retry for a specific sync service (failed or pending status)
    /// This is memory-efficient as it only loads the necessary properties before mapping
    func fetchRetriableWorkouts(for serviceIdentifier: String) throws -> [RawWorkout] {
        // let sourceCasesToSync
        let syncCases = WorkoutSyncStatus.casesWhereSyncShouldBeAttempted.map(\.rawValue)
        let descriptor = FetchDescriptor<Workout>(
            predicate: #Predicate<Workout> { workout in
                // Must be finished and have a failed/pending mapping for this service
                workout.endDate != nil &&
                workout.serviceMappings.contains { mapping in
                    mapping.serviceIdentifier == serviceIdentifier &&
                    syncCases.contains(mapping.rawSyncStatus)
                }
            }
        )
        return try modelContext.fetch(descriptor).map(RawWorkout.init)
    }
    
    func deleteSyncServiceState(for identifier: String) throws {
        let state = try fetchSyncServiceState(with: identifier)
        modelContext.delete(state)
        try modelContext.save()
    }
    
    // MARK: Sync Delegate Implementation
    
    enum VersionReplacementPolicy {
        /// Only versions with an earlier last edit date are replaced.
        case olderVersions
        /// Versions with an earlier or the same last edit date are replaced.
        case olderAndEqualVersions
        /// Any version is replaced.
        case allVersions
    }
    
    /// Inserts the workout or updates the existing version of it.
    /// - parameter versionPolicy: Determines which existing versions of the workout may be replaced.
    /// - throws: Throws `SyncError.alreadyUpToDate` if the same version exists and `SyncError.conflict` if a newer version exists or the
    /// existing workout has a different source.
    @discardableResult
    func upsert(_ workout: RawWorkout, replacing versionPolicy: VersionReplacementPolicy = .olderVersions) async throws -> UUID {
        let identifier = try stageUpsert(of: workout, replacing: versionPolicy)
        try modelContext.save()
        return identifier
    }
    
    /// Upserts the workouts like ``upsert(_:replacing:)``, but saves all of them at once.
    /// - returns: The result of each upsert in the order of the provided workouts. If saving fails, all changes are rolled back and every
    /// result is a failure with the save error.
    func upsert(_ workouts: [RawWorkout], replacing versionPolicy: VersionReplacementPolicy = .olderVersions) -> [Result<UUID, any Error>] {
        let results = workouts.map { workout in Result { try stageUpsert(of: workout, replacing: versionPolicy) } }
        do {
            try modelContext.save()
            return results
        } catch {
            modelContext.rollback()
            return workouts.map { _ in .failure(error) }
        }
    }
    
    private func stageUpsert(of workout: RawWorkout, replacing versionPolicy: VersionReplacementPolicy) throws -> UUID {
        do {
            let serviceInformation = workout.serviceMappings.compactMap { mapping in
                (mapping.externalId ?? mapping.externalUrl).map { (externalIdentifier: $0, serviceIdentifier: mapping.serviceIdentifier) }
            }
            let databaseWorkout = try fetchWorkout(with: workout.id, orAnyOf: serviceInformation)
            // We need to check if the workout is equal up to the second
            // as the conversion into ISO format looses some fractional second precision
            let sameSecond = Calendar.current.isDate(databaseWorkout.lastEditDate, equalTo: workout.lastEditDate, toGranularity: .second)
            guard databaseWorkout.source == workout.source else { throw SyncError.conflict }
            switch versionPolicy {
            case .olderVersions:
                if sameSecond { throw SyncError.alreadyUpToDate }
                if databaseWorkout.lastEditDate > workout.lastEditDate { throw SyncError.conflict }
            case .olderAndEqualVersions:
                if !sameSecond, databaseWorkout.lastEditDate > workout.lastEditDate { throw SyncError.conflict }
            case .allVersions:
                break
            }
            databaseWorkout.type = workout.type
            databaseWorkout.distance = workout.distance
            databaseWorkout.startDate = workout.startDate
            databaseWorkout.endDate = workout.endDate
            databaseWorkout.energy = workout.energy
            databaseWorkout.repetitions = workout.repetitions
            databaseWorkout.isRace = workout.isRace
            databaseWorkout.name = workout.name
            databaseWorkout.comment = workout.comment
            databaseWorkout.creationDate = workout.creationDate
            databaseWorkout.lastEditDate = workout.lastEditDate
            databaseWorkout.source = workout.source
            deleteChildren(of: databaseWorkout)
            databaseWorkout.route = workout.route.map { WorkoutRouteDataSample.init(from: $0) }
            databaseWorkout.heartRates = workout.heartRates.map { WorkoutHeartRateDataSample(from: $0) }
            databaseWorkout.pauses = workout.pauses.map { WorkoutPause(from: $0) }
            databaseWorkout.events = workout.events.map { WorkoutEvent(from: $0) }
            databaseWorkout.serviceMappings = workout.serviceMappings.map { SyncServiceMapping(from: $0) }
            return databaseWorkout.id
        } catch DatabaseError.objectNotFound {
            stageInsert(of: workout)
            return workout.id
        }
    }

    private func deleteChildren(of workout: Workout) {
        workout.route.forEach(modelContext.delete)
        workout.heartRates.forEach(modelContext.delete)
        workout.pauses.forEach(modelContext.delete)
        workout.events.forEach(modelContext.delete)
        workout.serviceMappings.forEach(modelContext.delete)
    }

    /// Deletes the workout if it was created by the service. Otherwise the workout is kept and its mapping for the service is marked as
    /// conflicted, as the workout no longer exists on the service.
    /// - throws: Throws `SyncError.conflict` if the workout was not created by the service.
    private func delete(_ workout: Workout, forServiceWith serviceIdentifier: String) throws {
        guard workout.source == .syncService(identifier: serviceIdentifier) else {
            if let mapping = workout.serviceMappings.first(where: { $0.serviceIdentifier == serviceIdentifier }) {
                mapping.externalId = nil
                mapping.externalUrl = nil
                mapping.lastEditDateSynced = nil
                mapping.syncStatus = .conflict
                try modelContext.save()
            }
            throw SyncError.conflict
        }
        modelContext.delete(workout)
        try modelContext.save()
    }

    private func delete(workoutWithSyncServiceMatching predicate: Predicate<SyncServiceMapping>, and serviceIdentifier: String) throws {
        let fullPredicate = #Predicate<SyncServiceMapping> {
            predicate.evaluate($0) && $0.serviceIdentifier == serviceIdentifier && $0.workout != nil
        }
        var descriptor = FetchDescriptor<SyncServiceMapping>(predicate: fullPredicate)
        descriptor.fetchLimit = 1
        guard let workout = try modelContext.fetch(descriptor).first?.workout else { throw DatabaseError.objectNotFound }
        try delete(workout, forServiceWith: serviceIdentifier)
    }

    func delete(workoutWithIdentifier identifier: UUID, forServiceWith serviceIdentifier: String) throws {
        let databaseWorkout = try fetchWorkout(with: identifier)
        try delete(databaseWorkout, forServiceWith: serviceIdentifier)
    }
    
    func delete(workoutWithExternalIdentifier externalIdentifier: String, forServiceWith serviceIdentifier: String) throws {
        try delete(workoutWithSyncServiceMatching: #Predicate { $0.externalId == externalIdentifier }, and: serviceIdentifier)
    }
    
    func delete(workoutWithExternalURL externalURL: String, forServiceWith serviceIdentifier: String) throws {
        try delete(workoutWithSyncServiceMatching: #Predicate { $0.externalUrl == externalURL }, and: serviceIdentifier)
    }
    
    // MARK: - Private
    
    private func fetchSyncServiceState(with identifier: String) throws -> SyncServiceState {
        var descriptor = FetchDescriptor<SyncServiceState>(predicate: #Predicate { $0.id == identifier })
        descriptor.fetchLimit = 1
        guard let state = try modelContext.fetch(descriptor).first else { throw DatabaseError.objectNotFound }
        return state
    }
    
    private func fetchWorkout(
        with identifier: UUID,
        orAnyOf serviceInformation: [(externalIdentifier: String, serviceIdentifier: String)] = []
    ) throws -> Workout {
        var descriptor = FetchDescriptor<Workout>(predicate: #Predicate { $0.id == identifier })
        descriptor.fetchLimit = 1
        if let workout = try modelContext.fetch(descriptor).first { return workout }
        for (externalIdentifier, serviceIdentifier) in serviceInformation {
            var descriptor = FetchDescriptor<SyncServiceMapping>(predicate: #Predicate {
                $0.serviceIdentifier == serviceIdentifier
                && $0.workout != nil
                && ($0.externalId == externalIdentifier || $0.externalUrl == externalIdentifier)
            })
            descriptor.fetchLimit = 1
            if let workout = try modelContext.fetch(descriptor).first?.workout { return workout }
        }
        throw DatabaseError.objectNotFound
    }
    
    // MARK: - Internal
    
    /// Counts the workout children that are no longer attached to a workout, together with the total count of their model.
    func countOrphanedWorkoutChildren() throws -> [(model: String, orphaned: Int, total: Int)] {
        [
            try countOrphans(of: WorkoutRouteDataSample.self, matching: #Predicate { $0.workout == nil }),
            try countOrphans(of: WorkoutHeartRateDataSample.self, matching: #Predicate { $0.workout == nil }),
            try countOrphans(of: WorkoutPause.self, matching: #Predicate { $0.workout == nil }),
            try countOrphans(of: WorkoutEvent.self, matching: #Predicate { $0.workout == nil }),
            try countOrphans(of: SyncServiceMapping.self, matching: #Predicate { $0.workout == nil })
        ]
    }

    /// Deletes all workout children that are no longer attached to a workout.
    /// - returns: The number of deleted objects per child model.
    /// - warning: This relies on every persisted workout child belonging to a workout. A feature storing children without a workout on
    /// purpose has to adapt this function first.
    func deleteOrphanedWorkoutChildren() throws -> [(model: String, deleted: Int)] {
        let counts = try countOrphanedWorkoutChildren()
        try modelContext.delete(model: WorkoutRouteDataSample.self, where: #Predicate { $0.workout == nil })
        try modelContext.delete(model: WorkoutHeartRateDataSample.self, where: #Predicate { $0.workout == nil })
        try modelContext.delete(model: WorkoutPause.self, where: #Predicate { $0.workout == nil })
        try modelContext.delete(model: WorkoutEvent.self, where: #Predicate { $0.workout == nil })
        try modelContext.delete(model: SyncServiceMapping.self, where: #Predicate { $0.workout == nil })
        try modelContext.save()
        return counts.map { ($0.model, $0.orphaned) }
    }

    private func countOrphans<Model: PersistentModel>(
        of model: Model.Type,
        matching predicate: Predicate<Model>
    ) throws -> (model: String, orphaned: Int, total: Int) {
        (
            String(describing: model),
            try modelContext.fetchCount(FetchDescriptor(predicate: predicate)),
            try modelContext.fetchCount(FetchDescriptor<Model>())
        )
    }

    func fetchWorkoutCount() throws -> Int {
        try modelContext.fetchCount(FetchDescriptor<Workout>())
    }
    
    func fetchWorkouts(limit: Int = .max, offset: Int = .zero) throws -> [RawWorkout] {
        var descriptor = FetchDescriptor<Workout>()
        descriptor.fetchLimit = limit
        descriptor.fetchOffset = offset
        return try modelContext.fetch(descriptor).map(RawWorkout.init)
    }
    
    func deleteAllData() throws {
        for model in ModelSchema.models {
            try modelContext.delete(model: model)
        }
        try modelContext.save()
    }
    
    // MARK: - Testing
    
    init(
        isStoredInMemoryOnly: Bool = false,
        groupContainer: ModelConfiguration.GroupContainer = .automatic
    ) async throws {
        try await self.init(
            modelContainer: try Self.modelContainer(name: nil, isStoredInMemoryOnly: isStoredInMemoryOnly, groupContainer: groupContainer)
        )
    }
    
    // MARK: - Static
    
    /// - parameter allowsMigration: Whether an outdated store may be migrated. Must be `false` in app extensions, as they can be launched
    /// at the same time as the main app and migrating concurrently can crash. See https://developer.apple.com/forums/thread/773637.
    /// - throws: Throws `OutRunCoreError.migrationRequired` if the store would have to be migrated but `allowsMigration` is `false`.
    static func modelContainer(
        name: String?,
        isStoredInMemoryOnly: Bool = false,
        groupContainer: ModelConfiguration.GroupContainer = .automatic,
        allowsMigration: Bool = true
    ) throws -> ModelContainer {
        let schema = Schema(versionedSchema: ModelSchema.self)
        let config = ModelConfiguration(
            name,
            schema: schema,
            isStoredInMemoryOnly: isStoredInMemoryOnly,
            allowsSave: true,
            groupContainer: groupContainer,
            cloudKitDatabase: .none
        )
        if !allowsMigration, !isStoredInMemoryOnly, !isStoreCompatible(at: config.url) {
            throw OutRunCoreError.migrationRequired
        }
        return try ModelContainer(for: schema, migrationPlan: ModelMigrationPlan.self, configurations: config)
    }
    
    static func isStoreCompatible(at url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return true }
        guard
            let metadata = try? NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url),
            let model = NSManagedObjectModel.makeManagedObjectModel(for: ModelSchema.models)
        else { return false }
        return model.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
    }
}
