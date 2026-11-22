//
// OutRun
// Copyright (C) 2026 Tim Fraedrich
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

import Foundation
@testable import OutRunCore
import SwiftData
import Synchronization
import Testing

@Suite("Outbound Sync Tests")
struct SyncOutboundTests: SyncTestWorkoutMaking {

    @Test("Insert triggers service upsert")
    func insertTriggersSyncServiceInsert() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService()

        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        let upserted = await mockService.upsertedWorkouts
        #expect(upserted.count == 1)
        #expect(upserted.first?.value.id == workout.id)
    }

    @Test("Update of relevant attribute triggers service upsert")
    func updateOfRelevantAttributeTriggersSyncServiceUpdate() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout(name: "original")
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService(relevantAttributes: [\.name])
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        let workouts = try await database.fetchWorkouts()
        guard var modifiedWorkout = workouts.first else { throw "No workout found after insert." }
        modifiedWorkout.name = "updated"
        modifiedWorkout.lastEditDate = workout.lastEditDate.addingTimeInterval(1)
        _ = try await database.upsert(modifiedWorkout)

        try await syncManager.performSync()

        let upserted = await mockService.upsertedWorkouts
        #expect(upserted.count == 1)
        #expect(upserted.first?.value.name == "updated")
    }

    @Test("Update of irrelevant attribute does not trigger service upsert")
    func updateOfIrrelevantAttributeDoesNotTriggerSyncServiceUpdate() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout(name: "original")
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        // relevantAttributes watches only \.name, but we change comment
        let mockService = MockSyncService(relevantAttributes: [\.name])
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()
        // Clear ids after insert
        await mockService.reset()
        
        let workouts = try await database.fetchWorkouts()
        guard var modifiedWorkout = workouts.first else { throw "No workout found after insert." }
        modifiedWorkout.comment = "new comment"
        modifiedWorkout.lastEditDate = workout.lastEditDate.addingTimeInterval(1)
        _ = try await database.upsert(modifiedWorkout)

        try await syncManager.performSync()

        let upserted = await mockService.upsertedWorkouts
        #expect(upserted.isEmpty)
    }

    @Test("Delete triggers service delete")
    func deleteTriggersSyncServiceDelete() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService()
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        try await database.delete(workoutWithIdentifier: workout.id)
        try await syncManager.performSync()

        let deletedIds = await mockService.deletedWorkoutIds
        #expect(deletedIds.contains(workout.id))
    }

    @Test("Workout from same sync service is not re-synced outbound")
    func workoutFromSameSyncServiceIsNotReSyncedOutbound() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout(source: .syncService(identifier: "mock"))
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService(identifier: "mock")
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        let upserted = await mockService.upsertedWorkouts
        #expect(upserted.isEmpty)
    }

    @Test("Workout from different sync service is not synced outbound")
    func workoutFromDifferentSyncServiceIsSyncedOutbound() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout(source: .syncService(identifier: "other-service"))
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService(identifier: "mock")
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        let upserted = await mockService.upsertedWorkouts
        #expect(upserted.isEmpty)
    }

    @Test("Successful upsert persists synced mapping with external ID")
    func successfulInsertPersistsSyncedMappingWithExternalId() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService()
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        let workouts = try await database.fetchWorkouts()
        let mapping = workouts.first?.serviceMappings.first(where: { $0.serviceIdentifier == "mock" })
        #expect(mapping?.syncStatus == .synced)
        #expect(mapping?.externalId == "mock-external-id")
    }

    @Test("Failed upsert persists failed mapping")
    func failedInsertPersistsFailedMapping() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService(upsertError: NSError(domain: "test", code: 1))
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        let workouts = try await database.fetchWorkouts()
        let mapping = workouts.first?.serviceMappings.first(where: { $0.serviceIdentifier == "mock" })
        #expect(mapping?.syncStatus == .failed)
    }

    @Test("Service unavailable error skips remaining changes for that service")
    func serviceUnavailableErrorSkipsRemainingChanges() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout1 = makeWorkout(name: "workout1")
        let workout2 = makeWorkout(name: "workout2")
        try await database.insert(workout1)
        try await database.insert(workout2)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService(upsertError: SyncError.serviceUnavailable)
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        let upserted = await mockService.upsertedWorkouts
        // First workout should trigger the error, second should not be attempted
        #expect(upserted.count == 0)
    }

    @Test("Conflict status prevents future automatic syncs")
    func conflictStatusPreventsFutureAutomaticSyncs() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout(name: "original")
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService(upsertError: SyncError.conflict)
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        // Verify conflict status is set
        let workouts = try await database.fetchWorkouts()
        let mapping = workouts.first?.serviceMappings.first(where: { $0.serviceIdentifier == "mock" })
        #expect(mapping?.syncStatus == .conflict)

        // Now update the workout
        guard var modifiedWorkout = workouts.first else { throw "No workout found" }
        modifiedWorkout.name = "updated"
        modifiedWorkout.lastEditDate = workout.lastEditDate.addingTimeInterval(1)
        _ = try await database.upsert(modifiedWorkout)

        // Clear the mock's state
        await mockService.reset()
        
        // Perform another sync - the workout should NOT be synced because it has conflict status
        try await syncManager.performSync()

        let upserted = await mockService.upsertedWorkouts
        #expect(upserted.isEmpty, "Workout with conflict status should not be automatically synced")
    }

    @Test("Failed status allows retry on next sync")
    func failedStatusAllowsRetryOnNextSync() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService(upsertError: NSError(domain: "test", code: 1))
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        // Verify failed status
        var workouts = try await database.fetchWorkouts()
        var mapping = workouts.first?.serviceMappings.first(where: { $0.serviceIdentifier == "mock" })
        #expect(mapping?.syncStatus == .failed)

        // Now clear the error and try again
        await mockService.clearError()
        try await syncManager.performSync()

        // Should have retried and succeeded
        workouts = try await database.fetchWorkouts()
        mapping = workouts.first?.serviceMappings.first(where: { $0.serviceIdentifier == "mock" })
        #expect(mapping?.syncStatus == .synced)
    }

    @Test("Repeatedly failing retry does not save the database")
    func repeatedlyFailingRetryDoesNotSaveTheDatabase() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService(upsertError: NSError(domain: "test", code: 1))
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        let saveCount = Mutex(0)
        let container = database.modelContainer
        let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { notification in
            guard (notification.object as? ModelContext)?.container === container else { return }
            saveCount.withLock { $0 += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        // Every save triggers another sync, so saving an unchanged failed mapping would result in an endless sync loop.
        try await syncManager.performSync()

        #expect(saveCount.withLock { $0 } == 0)
        let workouts = try await database.fetchWorkouts()
        let mapping = workouts.first?.serviceMappings.first(where: { $0.serviceIdentifier == "mock" })
        #expect(mapping?.syncStatus == .failed)
    }

    @Test("Unauthorized service is not attempted and syncs once authorized")
    func unauthorizedServiceIsNotAttemptedAndSyncsOnceAuthorized() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService(isAuthorizedToSyncOutward: false)
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        #expect(await mockService.upsertedWorkouts.isEmpty)
        var workouts = try await database.fetchWorkouts()
        #expect(workouts.first?.serviceMappings.first(where: { $0.serviceIdentifier == "mock" }) == nil)

        await mockService.setAuthorizedToSyncOutward(true)
        try await syncManager.performSync()

        #expect(await mockService.upsertedWorkouts.keys.contains(workout.id))
        workouts = try await database.fetchWorkouts()
        let mapping = workouts.first?.serviceMappings.first(where: { $0.serviceIdentifier == "mock" })
        #expect(mapping?.syncStatus == .synced)
    }

    @Test("Delete while unauthorized is synced once authorized")
    func deleteWhileUnauthorizedIsSyncedOnceAuthorized() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService()
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        await mockService.setAuthorizedToSyncOutward(false)
        try await database.delete(workoutWithIdentifier: workout.id)
        try await syncManager.performSync()
        #expect(await mockService.deletedWorkoutIds.isEmpty)

        await mockService.setAuthorizedToSyncOutward(true)
        try await syncManager.performSync()
        #expect(await mockService.deletedWorkoutIds.contains(workout.id))
    }
}
