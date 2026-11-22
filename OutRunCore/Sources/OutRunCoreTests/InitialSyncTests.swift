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

@Suite("Initial Sync Tests")
struct InitialSyncTests: SyncTestWorkoutMaking {

    @Test("initiallySync propagates existing workouts to service")
    func initiallySyncPropagatesExistingWorkoutsToService() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout(source: .native)
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService()
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.initiallySync(mockService, from: .distantPast, upTo: .now)

        let upserted = await mockService.upsertedWorkouts
        #expect(upserted.count == 1)
        #expect(upserted.first?.key == workout.id)
    }

    @Test("initiallySync skips workouts from same sync service")
    func initiallySyncSkipsWorkoutsFromSameSyncService() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let workout = makeWorkout(source: .syncService(identifier: "mock"))
        try await database.insert(workout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService(identifier: "mock")
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        try await syncManager.initiallySync(mockService, from: .distantPast, upTo: .now)

        let upserted = await mockService.upsertedWorkouts
        #expect(upserted.isEmpty)
    }

    @Test("initiallySync respects startDate filter")
    func initiallySyncRespectsStartDateFilter() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        // Workout started 48h ago, should be excluded if startDate is 24h ago
        let now = Date.now
        let oldWorkout = RawWorkout(
            id: .init(),
            type: .running,
            distance: 1000,
            startDate: now.addingTimeInterval(-48 * 3600),
            endDate: now.addingTimeInterval(-47 * 3600),
            energy: nil,
            repetitions: nil,
            isRace: false,
            name: nil,
            comment: nil,
            creationDate: now,
            lastEditDate: now,
            source: .native
        )
        try await database.insert(oldWorkout)

        let mockSyncDelegate = await MockSyncDelegate(database: database)
        let mockService = MockSyncService()
        let syncManager = await SyncManager(database: database, syncDelegate: mockSyncDelegate, syncServices: [mockService])
        // Only sync workouts starting from 24h ago
        try await syncManager.initiallySync(mockService, from: now.addingTimeInterval(-24 * 3600), upTo: now)

        let upserted = await mockService.upsertedWorkouts
        #expect(upserted.isEmpty)
    }
}
