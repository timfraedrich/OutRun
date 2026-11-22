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
import Testing

@Suite("Inbound Sync Tests")
struct SyncInboundTests: SyncTestWorkoutMaking {

    @Test("SyncDelegate insert persists workout and returns its ID")
    func syncDelegateInsertPersistsWorkoutAndReturnsItsId() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        let delegate = await MockSyncDelegate(database: database)

        let returnedId = try await delegate.upsert(workout)

        #expect(returnedId == workout.id)
        let workouts = try await database.fetchWorkouts()
        #expect(workouts.contains(where: { $0.id == workout.id }))
    }

    @Test("SyncDelegate update modifies existing workout")
    func syncDelegateUpdateModifiesExistingWorkout() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout(name: "original")
        let delegate = await MockSyncDelegate(database: database)
        _ = try await delegate.upsert(workout)

        var modifiedWorkout = workout
        modifiedWorkout.name = "updated"
        modifiedWorkout.lastEditDate = workout.lastEditDate.addingTimeInterval(1)
        _ = try await delegate.upsert(modifiedWorkout)

        let workouts = try await database.fetchWorkouts()
        #expect(workouts.first?.name == "updated")
    }
    
    @Test("SyncDelegate update with the same version throws already up to date")
    func syncDelegateUpdateWithSameVersionThrowsAlreadyUpToDate() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        let delegate = await MockSyncDelegate(database: database)
        _ = try await delegate.upsert(workout)
        await #expect(throws: SyncError.alreadyUpToDate) {
            _ = try await delegate.upsert(workout)
        }
    }

    @Test("SyncDelegate update with outdated data throws conflict")
    func syncDelegateUpdateWithOutdatedDataThrowsConflict() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        let delegate = await MockSyncDelegate(database: database)
        _ = try await delegate.upsert(workout)
        var outdatedWorkout = workout
        outdatedWorkout.lastEditDate = workout.lastEditDate.addingTimeInterval(-60)
        await #expect(throws: SyncError.conflict) {
            _ = try await delegate.upsert(outdatedWorkout)
        }
    }

    @Test("SyncDelegate upsert does not match workouts of other services by external URL")
    func syncDelegateUpsertDoesNotMatchOtherServicesByExternalURL() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        var otherWorkout = makeWorkout(source: .syncService(identifier: "other"))
        otherWorkout.serviceMappings = [.init(serviceIdentifier: "other", externalUrl: "shared-id", syncStatus: .synced)]
        try await database.insert(otherWorkout)

        var workout = makeWorkout(source: .syncService(identifier: "mock"))
        workout.serviceMappings = [.init(serviceIdentifier: "mock", externalId: "shared-id", syncStatus: .synced)]
        let delegate = await MockSyncDelegate(database: database)
        _ = try await delegate.upsert(workout)

        let workouts = try await database.fetchWorkouts()
        #expect(workouts.count == 2)
    }

    @Test("SyncDelegate upsert matches native workouts with a different ID by external identifier")
    func syncDelegateUpsertMatchesNativeWorkoutsByExternalIdentifier() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        var existingWorkout = makeWorkout(name: "original")
        existingWorkout.serviceMappings = [.init(serviceIdentifier: "mock", externalId: "external-id", syncStatus: .synced)]
        try await database.insert(existingWorkout)

        var workout = makeWorkout(name: "updated")
        workout.lastEditDate = existingWorkout.lastEditDate.addingTimeInterval(1)
        workout.serviceMappings = existingWorkout.serviceMappings
        let delegate = await MockSyncDelegate(database: database)
        let returnedId = try await delegate.upsert(workout)

        #expect(returnedId == existingWorkout.id)
        let workouts = try await database.fetchWorkouts()
        #expect(workouts.count == 1)
        #expect(workouts.first?.name == "updated")
    }

    @Test("SyncDelegate delete removes workout from database")
    func syncDelegateDeleteRemovesWorkoutFromDatabase() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout(source: .syncService(identifier: "mock"))
        let delegate = await MockSyncDelegate(database: database)
        _ = try await delegate.upsert(workout)

        try await delegate.delete(workoutWithIdentifier: workout.id, forServiceWith: "mock")

        let workouts = try await database.fetchWorkouts()
        #expect(workouts.isEmpty)
    }

    @Test("SyncDelegate delete by external identifier of a native workout marks it as conflicted")
    func syncDelegateDeleteByExternalIdentifierOfNativeWorkoutMarksConflict() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService()
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        await #expect(throws: SyncError.conflict) {
            try await mockSyncDelegate.delete(workoutWithExternalIdentifier: "mock-external-id", forServiceWith: "mock")
        }

        let workouts = try await database.fetchWorkouts()
        #expect(workouts.count == 1)
        let mapping = workouts.first?.serviceMappings.first(where: { $0.serviceIdentifier == "mock" })
        #expect(mapping?.syncStatus == .conflict)
        #expect(mapping?.externalId == nil)
        #expect(mapping?.externalUrl == nil)
    }

    @Test("SyncDelegate delete by identifier of a native workout marks it as conflicted")
    func syncDelegateDeleteByIdentifierOfNativeWorkoutMarksConflict() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService()
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.performSync()

        await #expect(throws: SyncError.conflict) {
            try await mockSyncDelegate.delete(workoutWithIdentifier: workout.id, forServiceWith: "mock")
        }

        let workouts = try await database.fetchWorkouts()
        #expect(workouts.count == 1)
        let mapping = workouts.first?.serviceMappings.first(where: { $0.serviceIdentifier == "mock" })
        #expect(mapping?.syncStatus == .conflict)
    }
}
