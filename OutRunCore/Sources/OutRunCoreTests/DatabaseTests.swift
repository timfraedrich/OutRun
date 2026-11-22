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

import Foundation
@testable import OutRunCore
import SwiftData
import Testing

@Suite("Database Tests")
struct DatabaseTests {
    
    @Test("Workout Recording")
    func workoutRecording() async throws {
        let exampleWorkout = try readExampleWorkout()
        guard let endDate = exampleWorkout.endDate else { throw "Example workout has no end date." }
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await database.initializeWorkout(with: exampleWorkout.type, startDate: exampleWorkout.startDate).id
        let samples: [(Date, Any)] = exampleWorkout.route.map { ($0.timestamp, $0) } + exampleWorkout.pauses.map { ($0.endDate, $0) }
        let sortedSamples = samples.sorted(by: { $0.0 < $1.0 }).map({ $0.1 })
        for sample in sortedSamples {
            if let sample = sample as? RawWorkoutRouteDataSample {
                let updatedDistance: Double = exampleWorkout.distance
                try await database.addRouteSample(
                    sample,
                    toWorkoutWith: identifier,
                    updatedDistance: updatedDistance,
                    updatedEnergy: exampleWorkout.energy,
                    updatedRepetitions: exampleWorkout.repetitions,
                    endedPause: nil,
                    runningPause: nil
                )
            } else if let sample = sample as? RawWorkoutPause {
                try await database.updatePauses(ofWorkoutWith: identifier, endedPause: sample, runningPause: nil)
            }
        }
        guard var resultWorkout = try await database.finalizeWorkout(
            with: identifier,
            endDate: endDate,
            distance: exampleWorkout.distance,
            energy: exampleWorkout.energy,
            endedPause: nil
        )
        else { throw "Workout was incorrectly discarded" }
        resultWorkout.id = exampleWorkout.id
        resultWorkout.creationDate = exampleWorkout.creationDate
        resultWorkout.lastEditDate = exampleWorkout.lastEditDate
        #expect(resultWorkout == exampleWorkout)
    }
    
    @Test("Continue Workout Recording")
    func continueWorkoutRecording() async throws {
        let exampleWorkout = try readExampleWorkout()
        guard let endDate = exampleWorkout.endDate else { throw "Example workout has no end date." }
        let database = try await Database(isStoredInMemoryOnly: true)
        try await database.insert(exampleWorkout)
        let continueDate = endDate.addingTimeInterval(37)
        _ = try await database.continueWorkout(with: exampleWorkout.id, continueDate: continueDate)
        let newEndDate = continueDate.addingTimeInterval(10)
        guard var resultWorkout = try await database.finalizeWorkout(
            with: exampleWorkout.id,
            endDate: newEndDate,
            distance: exampleWorkout.distance,
            energy: exampleWorkout.energy,
            endedPause: nil
        )
        else { throw "Workout was incorrectly discarded" }
        #expect(resultWorkout.endDate == newEndDate)
        #expect(resultWorkout.pauses.count == exampleWorkout.pauses.count + 1)
        guard let lastPause = resultWorkout.pauses.sorted(by: { $0.endDate < $1.endDate }).last else {
            throw "Result workout has no pauses."
        }
        #expect(lastPause.startDate == endDate && lastPause.endDate == continueDate)
        resultWorkout.pauses.removeAll { $0 == lastPause }
        resultWorkout.endDate = endDate
        resultWorkout.lastEditDate = exampleWorkout.lastEditDate
        #expect(resultWorkout == exampleWorkout)
    }
    
    @Test("Finalize Workout Writes Passed Distance And Energy")
    func finalizeWorkoutWritesPassedValues() async throws {
        let exampleWorkout = try readExampleWorkout()
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 1000, energy: 50)
        let endDate = exampleWorkout.startDate.addingTimeInterval(600)
        let result = try await database.finalizeWorkout(with: identifier, endDate: endDate, distance: 2500, energy: 120, endedPause: nil)
        let resultWorkout = try #require(result)
        #expect(resultWorkout.distance == 2500)
        #expect(resultWorkout.energy == 120)
        #expect(resultWorkout.endDate == endDate)
        let storedWorkout = try #require(try await database.fetchWorkouts().first { $0.id == identifier })
        #expect(storedWorkout.distance == 2500)
        #expect(storedWorkout.energy == 120)
        #expect(storedWorkout.endDate == endDate)
    }

    @Test("Finalize Workout Overwrites Energy With Nil")
    func finalizeWorkoutOverwritesEnergyWithNil() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 1000, energy: 50)
        let result = try await database.finalizeWorkout(with: identifier, endDate: .now, distance: 1000, energy: nil, endedPause: nil)
        let resultWorkout = try #require(result)
        #expect(resultWorkout.energy == nil)
        let storedWorkout = try #require(try await database.fetchWorkouts().first { $0.id == identifier })
        #expect(storedWorkout.energy == nil)
    }

    @Test("Finalize Workout Discards On Zero Passed Distance")
    func finalizeWorkoutDiscardsOnZeroPassedDistance() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 1000, energy: 50)
        let result = try await database.finalizeWorkout(with: identifier, endDate: .now, distance: 0, energy: 50, endedPause: nil)
        #expect(result == nil)
        #expect(try await database.fetchWorkouts().isEmpty)
    }

    @Test("Finalize Workout Keeps On Positive Passed Distance")
    func finalizeWorkoutKeepsOnPositivePassedDistance() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 0, energy: nil)
        let result = try await database.finalizeWorkout(with: identifier, endDate: .now, distance: 300, energy: 20, endedPause: nil)
        let resultWorkout = try #require(result)
        #expect(resultWorkout.distance == 300)
        #expect(resultWorkout.energy == 20)
        let storedWorkouts = try await database.fetchWorkouts()
        #expect(storedWorkouts.map(\.id) == [identifier])
        #expect(storedWorkouts.first?.distance == 300)
    }

    @Test("Batch Upsert")
    func batchUpsert() async throws {
        let exampleWorkout = try readExampleWorkout()
        let database = try await Database(isStoredInMemoryOnly: true)
        try await database.insert(exampleWorkout)
        var updatedWorkout = exampleWorkout
        updatedWorkout.lastEditDate = exampleWorkout.lastEditDate.addingTimeInterval(60)
        updatedWorkout.name = "Updated"
        var newWorkout = exampleWorkout
        newWorkout.id = UUID()
        newWorkout.serviceMappings = []
        let results = await database.upsert([exampleWorkout, updatedWorkout, newWorkout, newWorkout])
        #expect(results.map { (try? $0.get()) != nil } == [false, true, true, false])
        let workouts = try await database.fetchWorkouts()
        #expect(Set(workouts.map(\.id)) == [exampleWorkout.id, newWorkout.id])
        #expect(workouts.first { $0.id == exampleWorkout.id }?.name == "Updated")
    }

    @Test("Upsert Replaces Workout Children Without Orphans")
    func upsertReplacesChildren() async throws {
        var exampleWorkout = try readExampleWorkout()
        exampleWorkout.heartRates = [RawWorkoutHeartRateDataSample(heartRate: 120, timestamp: exampleWorkout.startDate)]
        exampleWorkout.events = [RawWorkoutEvent(type: .lap, timestamp: exampleWorkout.startDate)]
        exampleWorkout.serviceMappings = [RawSyncServiceMapping(serviceIdentifier: "test", externalId: "1")]
        let database = try await Database(isStoredInMemoryOnly: true)
        try await database.insert(exampleWorkout)
        var updatedWorkout = exampleWorkout
        updatedWorkout.lastEditDate = exampleWorkout.lastEditDate.addingTimeInterval(60)
        try await database.upsert(updatedWorkout)
        let context = ModelContext(database.modelContainer)
        let counts = [
            try context.fetchCount(FetchDescriptor<WorkoutRouteDataSample>()),
            try context.fetchCount(FetchDescriptor<WorkoutHeartRateDataSample>()),
            try context.fetchCount(FetchDescriptor<WorkoutPause>()),
            try context.fetchCount(FetchDescriptor<WorkoutEvent>()),
            try context.fetchCount(FetchDescriptor<SyncServiceMapping>())
        ]
        let expectedCounts = [
            updatedWorkout.route.count,
            updatedWorkout.heartRates.count,
            updatedWorkout.pauses.count,
            updatedWorkout.events.count,
            updatedWorkout.serviceMappings.count
        ]
        #expect(counts == expectedCounts)
    }

    @Test("Delete Orphaned Workout Children")
    func deleteOrphanedWorkoutChildren() async throws {
        let exampleWorkout = try readExampleWorkout()
        let database = try await Database(isStoredInMemoryOnly: true)
        try await database.insert(exampleWorkout)
        var orphaningWorkout = exampleWorkout
        orphaningWorkout.id = UUID()
        try await database.insert(orphaningWorkout)
        let context = ModelContext(database.modelContainer)
        let orphaningWorkoutID = orphaningWorkout.id
        let workout = try #require(try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == orphaningWorkoutID })).first)
        workout.route = []
        workout.pauses = []
        try context.save()
        let recordingStart = Date.now
        let recordingWorkout = try await database.initializeWorkout(with: .running, startDate: recordingStart)
        let routeSample = try #require(exampleWorkout.route.first)
        try await database.addRouteSample(
            routeSample,
            toWorkoutWith: recordingWorkout.id,
            updatedDistance: 0,
            updatedEnergy: nil,
            updatedRepetitions: nil,
            endedPause: nil,
            runningPause: nil
        )
        let pause = RawWorkoutPause(startDate: recordingStart, endDate: recordingStart.addingTimeInterval(1), userInitiated: true)
        try await database.updatePauses(ofWorkoutWith: recordingWorkout.id, endedPause: pause, runningPause: nil)
        let deleted = try await database.deleteOrphanedWorkoutChildren()
        #expect(deleted.map(\.deleted) == [exampleWorkout.route.count, 0, exampleWorkout.pauses.count, 0, 0])
        let remaining = try await database.countOrphanedWorkoutChildren()
        #expect(remaining.map(\.orphaned) == [0, 0, 0, 0, 0])
        #expect(remaining.map(\.total) == [exampleWorkout.route.count + 1, 0, exampleWorkout.pauses.count + 1, 0, 0])
        #expect(try await database.deleteOrphanedWorkoutChildren().map(\.deleted) == [0, 0, 0, 0, 0])
    }

    @Test("Updating The Pauses Of A Recorded Workout Stores The Ended And The Running Pause")
    func updatePausesStoresEndedAndRunningPause() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 1000, energy: nil)
        let start = Date(timeIntervalSinceReferenceDate: 1_000)

        try await database.updatePauses(ofWorkoutWith: identifier, endedPause: nil, runningPause: .init(startDate: start, userInitiated: false))
        var stored = try storedWorkout(with: identifier, in: database)
        #expect(stored.runningPauseStartDate == start)
        #expect(stored.runningPauseUserInitiated == false)
        #expect(stored.pauses.isEmpty)

        let automaticPause = RawWorkoutPause(startDate: start, endDate: start.addingTimeInterval(10), userInitiated: false)
        try await database.updatePauses(
            ofWorkoutWith: identifier,
            endedPause: automaticPause,
            runningPause: .init(startDate: automaticPause.endDate, userInitiated: true)
        )
        stored = try storedWorkout(with: identifier, in: database)
        #expect(stored.runningPauseStartDate == automaticPause.endDate)
        #expect(stored.runningPauseUserInitiated == true)
        #expect(stored.pauses.count == 1)

        let manualPause = RawWorkoutPause(startDate: automaticPause.endDate, endDate: start.addingTimeInterval(30), userInitiated: true)
        try await database.updatePauses(ofWorkoutWith: identifier, endedPause: manualPause, runningPause: nil)
        stored = try storedWorkout(with: identifier, in: database)
        #expect(stored.runningPauseStartDate == nil)
        #expect(stored.runningPauseUserInitiated == nil)
        #expect(stored.pauses.count == 2)
    }

    @Test("Recovering A Workout Returns Its Running Pause Without Inserting A Pause", arguments: [true, false])
    func recoveryReturnsStoredRunningPause(userInitiated: Bool) async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 1000, energy: nil)
        let runningPause = RunningPause(startDate: Date(timeIntervalSinceReferenceDate: 1_000), userInitiated: userInitiated)
        try await database.updatePauses(ofWorkoutWith: identifier, endedPause: nil, runningPause: runningPause)
        let recovered = try #require(try await database.recoverUnfinishedWorkout())
        #expect(recovered.workout.id == identifier)
        #expect(recovered.runningPause == runningPause)
        #expect(recovered.workout.pauses.isEmpty)
        #expect(try storedWorkout(with: identifier, in: database).pauses.isEmpty)
    }

    @Test("Recovering A Workout Without A Running Pause Continues With An Automatic Pause From Its Last Edit Date")
    func recoveryWithoutRunningPauseStartsAutomaticPause() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 1000, energy: nil)
        let lastEditDate = try storedWorkout(with: identifier, in: database).lastEditDate
        let recovered = try #require(try await database.recoverUnfinishedWorkout())
        #expect(recovered.runningPause == RunningPause(startDate: lastEditDate, userInitiated: false))
        #expect(recovered.workout.pauses.isEmpty)
        #expect(try storedWorkout(with: identifier, in: database).pauses.isEmpty)
    }

    @Test("Recovering A Workout Without A Running Pause Stores The Automatic Pause It Continues With")
    func recoveryStoresAutomaticPause() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 1000, energy: nil)
        let recovered = try #require(try await database.recoverUnfinishedWorkout())
        let stored = try storedWorkout(with: identifier, in: database)
        #expect(stored.runningPauseStartDate == recovered.runningPause.startDate)
        #expect(stored.runningPauseUserInitiated == false)
    }

    @Test("Recovering A Workout Again Keeps The Automatic Pause Of The First Recovery After A Sample Was Added")
    func repeatedRecoveryKeepsFirstAutomaticPause() async throws {
        let exampleWorkout = try readExampleWorkout()
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 1000, energy: nil)
        let firstRecovery = try #require(try await database.recoverUnfinishedWorkout())
        let routeSample = try #require(exampleWorkout.route.dropFirst().first)
        try await database.addRouteSample(
            routeSample,
            toWorkoutWith: identifier,
            updatedDistance: 1000,
            updatedEnergy: nil,
            updatedRepetitions: nil,
            endedPause: nil,
            runningPause: firstRecovery.runningPause
        )
        #expect(try storedWorkout(with: identifier, in: database).lastEditDate > firstRecovery.runningPause.startDate)
        let secondRecovery = try #require(try await database.recoverUnfinishedWorkout())
        #expect(secondRecovery.runningPause == firstRecovery.runningPause)
    }

    @Test("Recovering Returns Nothing Without An Unfinished Workout")
    func recoveryWithoutUnfinishedWorkout() async throws {
        let exampleWorkout = try readExampleWorkout()
        let database = try await Database(isStoredInMemoryOnly: true)
        try await database.insert(exampleWorkout)
        #expect(try await database.recoverUnfinishedWorkout() == nil)
    }

    @Test("Finalizing A Workout Clears Its Running Pause")
    func finalizeWorkoutClearsRunningPause() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 1000, energy: nil)
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        try await database.updatePauses(ofWorkoutWith: identifier, endedPause: nil, runningPause: .init(startDate: start, userInitiated: true))
        _ = try await database.finalizeWorkout(
            with: identifier,
            endDate: start.addingTimeInterval(60),
            distance: 1000,
            energy: nil,
            endedPause: nil
        )
        let stored = try storedWorkout(with: identifier, in: database)
        #expect(stored.runningPauseStartDate == nil)
        #expect(stored.runningPauseUserInitiated == nil)
    }

    @Test("Adding A Route Sample Stores The Ended And The Running Pause With It")
    func addRouteSampleStoresEndedAndRunningPause() async throws {
        let exampleWorkout = try readExampleWorkout()
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 1000, energy: nil)
        let samples = Array(exampleWorkout.route.dropFirst().prefix(2))
        try #require(samples.count == 2)
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let automaticPause = RawWorkoutPause(startDate: start, endDate: start.addingTimeInterval(10), userInitiated: false)
        let manualPause = RunningPause(startDate: automaticPause.endDate, userInitiated: true)

        try await database.addRouteSample(
            samples[0],
            toWorkoutWith: identifier,
            updatedDistance: 1100,
            updatedEnergy: nil,
            updatedRepetitions: nil,
            endedPause: automaticPause,
            runningPause: manualPause
        )
        var stored = try storedWorkout(with: identifier, in: database)
        #expect(stored.route.count == 2)
        #expect(stored.distance == 1100)
        #expect(stored.pauses.map { RawWorkoutPause(from: $0) } == [automaticPause])
        #expect(stored.runningPauseStartDate == manualPause.startDate)
        #expect(stored.runningPauseUserInitiated == true)

        try await database.addRouteSample(
            samples[1],
            toWorkoutWith: identifier,
            updatedDistance: 1200,
            updatedEnergy: nil,
            updatedRepetitions: nil,
            endedPause: nil,
            runningPause: nil
        )
        stored = try storedWorkout(with: identifier, in: database)
        #expect(stored.route.count == 3)
        #expect(stored.pauses.count == 1)
        #expect(stored.runningPauseStartDate == nil)
        #expect(stored.runningPauseUserInitiated == nil)
    }

    @Test("Finalizing A Workout Stores The Ended Pause With It")
    func finalizeWorkoutStoresEndedPause() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 1000, energy: nil)
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let manualPause = RawWorkoutPause(startDate: start, endDate: start.addingTimeInterval(30), userInitiated: true)
        try await database.updatePauses(
            ofWorkoutWith: identifier,
            endedPause: nil,
            runningPause: .init(startDate: manualPause.startDate, userInitiated: true)
        )
        let result = try await database.finalizeWorkout(
            with: identifier,
            endDate: manualPause.endDate,
            distance: 1000,
            energy: nil,
            endedPause: manualPause
        )
        #expect(try #require(result).pauses == [manualPause])
        let stored = try storedWorkout(with: identifier, in: database)
        #expect(stored.pauses.map { RawWorkoutPause(from: $0) } == [manualPause])
        #expect(stored.runningPauseStartDate == nil)
        #expect(stored.runningPauseUserInitiated == nil)
    }

    @Test("Finalizing A Discarded Workout Leaves No Ended Pause Behind")
    func finalizeDiscardedWorkoutLeavesNoEndedPause() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        let identifier = try await recordUnfinishedWorkout(in: database, distance: 0, energy: nil)
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let manualPause = RawWorkoutPause(startDate: start, endDate: start.addingTimeInterval(30), userInitiated: true)
        let result = try await database.finalizeWorkout(
            with: identifier,
            endDate: manualPause.endDate,
            distance: 0,
            energy: nil,
            endedPause: manualPause
        )
        #expect(result == nil)
        #expect(try await database.fetchWorkouts().isEmpty)
        #expect(try ModelContext(database.modelContainer).fetchCount(FetchDescriptor<WorkoutPause>()) == 0)
    }

    @Test("Recovering Picks The Unfinished Workout Started Last")
    func recoveryPicksLatestStartedWorkout() async throws {
        let database = try await Database(isStoredInMemoryOnly: true)
        _ = try await database.initializeWorkout(with: .running, startDate: Date(timeIntervalSinceReferenceDate: 2_000))
        let latest = try await database.initializeWorkout(with: .running, startDate: Date(timeIntervalSinceReferenceDate: 3_000))
        _ = try await database.initializeWorkout(with: .running, startDate: Date(timeIntervalSinceReferenceDate: 1_000))
        let recovered = try #require(try await database.recoverUnfinishedWorkout())
        #expect(recovered.workout.id == latest.id)
    }

    @Test("Continuing A Workout Clears Its Running Pause")
    func continueWorkoutClearsRunningPause() async throws {
        let exampleWorkout = try readExampleWorkout()
        let endDate = try #require(exampleWorkout.endDate)
        let database = try await Database(isStoredInMemoryOnly: true)
        try await database.insert(exampleWorkout)
        let context = ModelContext(database.modelContainer)
        let identifier = exampleWorkout.id
        let workout = try #require(try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == identifier })).first)
        workout.runningPauseStartDate = endDate.addingTimeInterval(-10)
        workout.runningPauseUserInitiated = true
        try context.save()

        _ = try await database.continueWorkout(with: identifier, continueDate: endDate.addingTimeInterval(37))
        let stored = try storedWorkout(with: identifier, in: database)
        #expect(stored.endDate == nil)
        #expect(stored.runningPauseStartDate == nil)
        #expect(stored.runningPauseUserInitiated == nil)
    }

    private static let exampleWorkoutFileName = "ExampleWorkout"

    private func storedWorkout(with identifier: UUID, in database: Database) throws -> Workout {
        let context = ModelContext(database.modelContainer)
        return try #require(context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.id == identifier })).first)
    }

    private func recordUnfinishedWorkout(in database: Database, distance: Double, energy: Double?) async throws -> UUID {
        let exampleWorkout = try readExampleWorkout()
        let identifier = try await database.initializeWorkout(with: exampleWorkout.type, startDate: exampleWorkout.startDate).id
        let routeSample = try #require(exampleWorkout.route.first)
        try await database.addRouteSample(
            routeSample,
            toWorkoutWith: identifier,
            updatedDistance: distance,
            updatedEnergy: energy,
            updatedRepetitions: nil,
            endedPause: nil,
            runningPause: nil
        )
        return identifier
    }

    private func readExampleWorkout() throws -> RawWorkout {
        guard let url = Bundle.module.url(forResource: Self.exampleWorkoutFileName, withExtension: "json") else {
            throw "Invalid URL for example workout json file."
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(RawWorkout.self, from: data)
    }
}
