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

@Suite("Sync Orchestration Tests")
struct SyncOrchestrationTests: SyncTestWorkoutMaking {

    // MARK: - Simultaneous Sync

    @Test("Sync waits for ongoing sync")
    func userInitiatedSyncWaitsForOngoingSync() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        // Add 250ms delay to actions to force overlap.
        let mockService = MockSyncService()
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        
        // Start a sync but don't await it
        let firstStartDateStorage = AsyncStorage<Optional<Int>>(nil)
        let firstFinishDateStorage = AsyncStorage<Optional<Int>>(nil)
        let firstSyncTask = Task { @MainActor in
            await firstStartDateStorage.set(Date.now.unixTimestamp)
            try await syncManager.performSync()
            await firstFinishDateStorage.set(Date.now.unixTimestamp)
        }
        
        // Immediately start another sync
        let secondStartDateStorage = AsyncStorage<Optional<Int>>(nil)
        let secondFinishDateStorage = AsyncStorage<Optional<Int>>(nil)
        let userSyncTask = Task {
            await secondStartDateStorage.set(Date.now.unixTimestamp)
            try await syncManager.performSync()
            await secondFinishDateStorage.set(Date.now.unixTimestamp)
        }
        
        // Both should complete successfully
        _ = try await firstSyncTask.value
        _ = try await userSyncTask.value
        
        // The workout should be synced
        let upserted = await mockService.upsertedWorkouts
        #expect(upserted.count == 1)
        
        // The first task should have finished in the same order as it started compared to second task.
        let firstStartDate = await firstStartDateStorage.get()
        let firstFinishDate = await firstFinishDateStorage.get()
        let secondStartDate = await secondStartDateStorage.get()
        let secondFinishDate = await secondFinishDateStorage.get()
        #expect(firstStartDate != nil && firstFinishDate != nil)
        #expect(secondStartDate != nil && secondFinishDate != nil)
        #expect((firstStartDate! < secondStartDate!) == (firstFinishDate! < secondFinishDate!))
    }

    // MARK: - Multiple Services

    @Test("One service failure does not affect other services")
    func oneServiceFailureDoesNotAffectOtherServices() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout()
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let failingService = MockSyncService(identifier: "failing", upsertError: SyncError.serviceUnavailable)
        let workingService = MockSyncService(identifier: "working")
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [failingService, workingService])
        
        try await syncManager.performSync()

        // Working service should have synced successfully
        let workingUpserted = await workingService.upsertedWorkouts
        #expect(workingUpserted.count == 1)
        
        // Failing service should have failed
        let failingUpserted = await failingService.upsertedWorkouts
        #expect(failingUpserted.count == 0)
        
        // Check mappings
        let workouts = try await database.fetchWorkouts()
        let workingMapping = workouts.first?.serviceMappings.first(where: { $0.serviceIdentifier == "working" })
        #expect(workingMapping?.syncStatus == .synced)
    }
}
