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

import CoreLocation
import Foundation
@testable import OutRunCore
import SwiftData
import Testing

@Suite("Workout Recorder Tests", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct WorkoutRecorderTests {

    private typealias Kind = MockRecorderPersistence.Kind

    /// Roughly 11 meters in latitude.
    private let step: CLLocationDegrees = 0.0001
    /// How long to wait for a call that must not happen while another one is held, or for an event that must not be yielded. Without
    /// anything preventing it, such a call or event happens within a few milliseconds.
    let forbiddenCallWait: Duration = .milliseconds(300)

    // MARK: Races

    @Test("Ending waits for a pending route sample write")
    func endingWaitsForPendingRouteSampleWrite() async throws {
        let fixture = try await Fixture(pauseAutomatically: false)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))

        await fixture.persistence.hold(.addRouteSample)
        let processing = Task { await fixture.recorder.process(location(steps: 1, at: 2, after: startDate)) }
        let heldWrite = await fixture.persistence.waitUntilHeld(.addRouteSample)
        let ending = Task { try await fixture.recorder.endRecording() }
        try await Task.sleep(for: forbiddenCallWait)
        await fixture.persistence.release(.addRouteSample)
        await processing.value
        _ = try await ending.value

        await expect(heldWrite, in: fixture.persistence, toCompleteBeforeFirst: .finalizeWorkout)
        let workout = try fixture.storedWorkout()
        let heldTimestamp = try #require(heldWrite.sampleTimestamp)
        #expect(workout.route.map(\.timestamp).contains(heldTimestamp))
        expectDistanceToMatchStoredData(of: workout)
        #expect(workout.runningPauseStartDate == nil)
        #expect(workout.runningPauseUserInitiated == nil)
    }

    @Test("Ending waits for the pending pause write of a location that ended an automatic pause")
    func endingWaitsForPendingPauseWriteOfEndedAutomaticPause() async throws {
        let fixture = try await Fixture(pauseAutomatically: true)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        await fixture.recorder.process(location(steps: 1, at: 2, after: startDate, speed: 0))
        #expect(await fixture.recorder.state.status == .paused(manual: false))

        await fixture.persistence.hold(.addRouteSample)
        let processing = Task { await fixture.recorder.process(location(steps: 2, at: 8, after: startDate)) }
        let heldWrite = await fixture.persistence.waitUntilHeld(.addRouteSample)
        let ending = Task { try await fixture.recorder.endRecording() }
        try await Task.sleep(for: forbiddenCallWait)
        await fixture.persistence.release(.addRouteSample)
        await processing.value
        _ = try await ending.value

        let automaticPause = RawWorkoutPause(startDate: date(2, after: startDate), endDate: date(8, after: startDate), userInitiated: false)
        #expect(heldWrite.endedPause == automaticPause)
        await expect(heldWrite, in: fixture.persistence, toCompleteBeforeFirst: .finalizeWorkout)
        let workout = try fixture.storedWorkout()
        #expect(workout.pauses.map { RawWorkoutPause(from: $0) } == [automaticPause])
        expectDistanceToMatchStoredData(of: workout)
        #expect(workout.runningPauseStartDate == nil)
        #expect(workout.runningPauseUserInitiated == nil)
    }

    @Test("A pause tapped during the pending writes of a location is persisted after them")
    func pauseTappedDuringPendingLocationWritesIsPersistedAfterThem() async throws {
        let fixture = try await Fixture(pauseAutomatically: true)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))

        await fixture.persistence.hold(.addRouteSample)
        let processing = Task { await fixture.recorder.process(location(steps: 1, at: 2, after: startDate, speed: 0)) }
        let heldWrite = await fixture.persistence.waitUntilHeld(.addRouteSample)
        let tapping = Task { try await fixture.recorder.pauseRecording() }
        try await Task.sleep(for: forbiddenCallWait)
        await fixture.persistence.release(.addRouteSample)
        await processing.value
        try await tapping.value

        let automaticPause = RunningPause(startDate: date(2, after: startDate), userInitiated: false)
        let manualPause = RunningPause(startDate: date(2, after: startDate), userInitiated: true)
        let supersededPause = RawWorkoutPause(startDate: date(2, after: startDate), endDate: date(2, after: startDate), userInitiated: false)
        #expect(heldWrite.runningPause == automaticPause)
        let writes = await fixture.persistence.calls(of: .updatePauses).filter { $0.number > heldWrite.number }
        #expect(writes.dropLast().allSatisfy { $0.runningPause == automaticPause && $0.endedPause == nil })
        let tapWrite = try #require(writes.last)
        #expect(tapWrite.runningPause == manualPause)
        #expect(tapWrite.endedPause == supersededPause)
        await expect(heldWrite, in: fixture.persistence, toCompleteBeforeStartOf: tapWrite)
        let runningPause = await fixture.recorder.state.runningPause
        #expect(runningPause == manualPause)
        let storedRunningPause = try fixture.storedRunningPause()
        #expect(storedRunningPause == runningPause)
    }

    @Test("A pause tapped during the pending pause write of a location that ended an automatic pause is not overwritten by it")
    func pauseTappedDuringPendingPauseWriteOfEndedAutomaticPauseIsNotOverwritten() async throws {
        let fixture = try await Fixture(pauseAutomatically: true)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        await fixture.recorder.process(location(steps: 1, at: 2, after: startDate, speed: 0))

        await fixture.persistence.hold(.addRouteSample)
        let processing = Task { await fixture.recorder.process(location(steps: 2, at: 8, after: startDate)) }
        let heldWrite = await fixture.persistence.waitUntilHeld(.addRouteSample)
        let tapping = Task { try await fixture.recorder.pauseRecording() }
        try await Task.sleep(for: forbiddenCallWait)
        await fixture.persistence.release(.addRouteSample)
        await processing.value
        try await tapping.value

        let manualPause = RunningPause(startDate: date(8, after: startDate), userInitiated: true)
        #expect(heldWrite.runningPause == nil)
        let tapWrite = try #require(await fixture.persistence.calls(of: .updatePauses).first { $0.runningPause == manualPause })
        await expect(heldWrite, in: fixture.persistence, toCompleteBeforeStartOf: tapWrite)
        let runningPause = await fixture.recorder.state.runningPause
        #expect(runningPause == manualPause)
        let storedRunningPause = try fixture.storedRunningPause()
        #expect(storedRunningPause == runningPause)
    }

    // MARK: Wiring

    @Test("Initialization recovers an unfinished workout with its running manual pause")
    func initializationRecoversRunningManualPause() async throws {
        let startDate = Date(timeIntervalSinceReferenceDate: Date.now.timeIntervalSinceReferenceDate.rounded(.down) - 60)
        let runningPause = RunningPause(startDate: startDate.addingTimeInterval(30), userInitiated: true)
        let fixture = try await Fixture(pauseAutomatically: false) { database in
            let workout = try await database.initializeWorkout(with: .running, startDate: startDate)
            try await database.updatePauses(ofWorkoutWith: workout.id, endedPause: nil, runningPause: runningPause)
        }

        let state = fixture.recorder.state
        #expect(await state.status == .paused(manual: true))
        #expect(await state.runningPause == runningPause)
        #expect(await state.workoutIdentifier != nil)
        #expect(try fixture.storedRunningPause() == runningPause)
    }

    @Test("Pausing and resuming persist the running pause")
    func pausingAndResumingPersistRunningPause() async throws {
        let fixture = try await Fixture(pauseAutomatically: false)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        let state = fixture.recorder.state

        try await fixture.recorder.pauseRecording()
        let manualPause = try #require(await state.runningPause)
        #expect(manualPause.userInitiated)
        #expect(try fixture.storedRunningPause() == manualPause)

        try await fixture.recorder.resumeRecording()
        #expect(await state.runningPause == nil)
        #expect(try fixture.storedRunningPause() == nil)
        let pauses = try fixture.storedWorkout().pauses
        #expect(pauses.count == 1)
        #expect(pauses.first?.startDate == manualPause.startDate)
        #expect(pauses.first?.userInitiated == true)
    }

    @Test("A slow location persists the automatic pause it started")
    func slowLocationPersistsStartedAutomaticPause() async throws {
        let fixture = try await Fixture(pauseAutomatically: true)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        await fixture.recorder.process(location(steps: 1, at: 2, after: startDate, speed: 0))

        let automaticPause = RunningPause(startDate: date(2, after: startDate), userInitiated: false)
        #expect(await fixture.recorder.state.runningPause == automaticPause)
        #expect(try fixture.storedRunningPause() == automaticPause)
    }

    @Test("Ending persists the final pause and clears the running pause")
    func endingPersistsFinalPauseAndClearsRunningPause() async throws {
        let fixture = try await Fixture(pauseAutomatically: false)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        await fixture.recorder.process(location(steps: 1, at: 2, after: startDate))
        try await fixture.recorder.pauseRecording()
        let manualPause = try #require(await fixture.recorder.state.runningPause)

        let finalized = try #require(try await fixture.recorder.endRecording())

        let workout = try fixture.storedWorkout()
        let endDate = try #require(workout.endDate)
        #expect(finalized.endDate == endDate)
        #expect(workout.pauses.map { RawWorkoutPause(from: $0) } == [
            RawWorkoutPause(startDate: manualPause.startDate, endDate: endDate, userInitiated: true)
        ])
        expectDistanceToMatchStoredData(of: workout)
        #expect(workout.runningPauseStartDate == nil)
        #expect(workout.runningPauseUserInitiated == nil)
    }

    // MARK: Writes

    @Test("A fast location ending an automatic pause persists its sample and the ended pause in one call")
    func fastLocationEndingAutomaticPausePersistsSampleAndPauseInOneCall() async throws {
        let fixture = try await Fixture(pauseAutomatically: true)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        await fixture.recorder.process(location(steps: 1, at: 2, after: startDate, speed: 0))
        let previousCallCount = await fixture.persistence.calls().count

        await fixture.recorder.process(location(steps: 2, at: 8, after: startDate))

        let automaticPause = RawWorkoutPause(startDate: date(2, after: startDate), endDate: date(8, after: startDate), userInitiated: false)
        let calls = await fixture.persistence.calls().dropFirst(previousCallCount)
        #expect(calls.map(\.kind) == [.addRouteSample])
        let call = try #require(calls.first)
        #expect(call.sampleTimestamp == date(8, after: startDate))
        #expect(call.endedPause == automaticPause)
        #expect(call.runningPause == nil)
        #expect(try fixture.storedWorkout().pauses.map { RawWorkoutPause(from: $0) } == [automaticPause])
        #expect(try fixture.storedRunningPause() == nil)
    }

    @Test("A slow location starting an automatic pause persists its sample and the running pause in one call")
    func slowLocationStartingAutomaticPausePersistsSampleAndRunningPauseInOneCall() async throws {
        let fixture = try await Fixture(pauseAutomatically: true)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        let previousCallCount = await fixture.persistence.calls().count

        await fixture.recorder.process(location(steps: 1, at: 2, after: startDate, speed: 0))

        let automaticPause = RunningPause(startDate: date(2, after: startDate), userInitiated: false)
        let calls = await fixture.persistence.calls().dropFirst(previousCallCount)
        #expect(calls.map(\.kind) == [.addRouteSample])
        let call = try #require(calls.first)
        #expect(call.sampleTimestamp == date(2, after: startDate))
        #expect(call.endedPause == nil)
        #expect(call.runningPause == automaticPause)
        #expect(try fixture.storedRunningPause() == automaticPause)
    }

    @Test("A slow location without a sample persists the automatic pause it started in one call")
    func slowLocationWithoutSamplePersistsStartedAutomaticPauseInOneCall() async throws {
        let fixture = try await Fixture(pauseAutomatically: true)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        let previousCallCount = await fixture.persistence.calls().count

        await fixture.recorder.process(location(steps: 0, at: 2, after: startDate, speed: 0))

        let automaticPause = RunningPause(startDate: date(2, after: startDate), userInitiated: false)
        let calls = await fixture.persistence.calls().dropFirst(previousCallCount)
        #expect(calls.map(\.kind) == [.updatePauses])
        let call = try #require(calls.first)
        #expect(call.endedPause == nil)
        #expect(call.runningPause == automaticPause)
        #expect(try fixture.storedWorkout().route.count == 1)
        #expect(try fixture.storedRunningPause() == automaticPause)
    }

    @Test("Ending during a manual pause finalizes the workout together with the pause in one call")
    func endingDuringManualPauseFinalizesWithPauseInOneCall() async throws {
        let fixture = try await Fixture(pauseAutomatically: false)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        await fixture.recorder.process(location(steps: 1, at: 2, after: startDate))
        try await fixture.recorder.pauseRecording()
        let manualPause = try #require(await fixture.recorder.state.runningPause)
        let previousCallCount = await fixture.persistence.calls().count

        let finalized = try #require(try await fixture.recorder.endRecording())

        let finalPause = RawWorkoutPause(startDate: manualPause.startDate, endDate: try #require(finalized.endDate), userInitiated: true)
        let calls = await fixture.persistence.calls().dropFirst(previousCallCount)
        #expect(calls.map(\.kind) == [.finalizeWorkout])
        #expect(calls.first?.endedPause == finalPause)
        let workout = try fixture.storedWorkout()
        #expect(workout.pauses.map { RawWorkoutPause(from: $0) } == [finalPause])
        expectDistanceToMatchStoredData(of: workout)
    }

    // MARK: Workout Type

    @Test("A type change failing to persist during a recording throws and restores the previous type")
    func failingTypeChangeThrowsAndRestoresPreviousType() async throws {
        let fixture = try await Fixture(pauseAutomatically: false)
        _ = try await fixture.startRecording()
        let previousType = await fixture.recorder.state.workoutType
        try #require(previousType != .cycling)
        await fixture.persistence.fail(.changeWorkoutType, with: "Injected failure")

        await #expect(throws: String.self) { try await fixture.recorder.changeWorkoutType(to: .cycling) }

        #expect(await fixture.persistence.calls(of: .changeWorkoutType).count == 1)
        #expect(await fixture.recorder.state.workoutType == previousType)
        #expect(await fixture.publishedWorkoutType(settlingOn: previousType) == previousType)
        #expect(try fixture.storedWorkout().type == previousType)
    }

    @Test("A type change without a recording succeeds without persisting it")
    func typeChangeWithoutRecordingSucceedsWithoutPersistence() async throws {
        let fixture = try await Fixture(pauseAutomatically: false)
        await fixture.persistence.fail(.changeWorkoutType, with: "Injected failure")

        try await fixture.recorder.changeWorkoutType(to: .cycling)

        #expect(await fixture.persistence.calls(of: .changeWorkoutType).isEmpty)
        #expect(await fixture.recorder.state.workoutType == .cycling)
        #expect(await fixture.publishedWorkoutType(settlingOn: .cycling) == .cycling)
    }

    // MARK: Helpers

    func location(steps: Double, at offset: TimeInterval, after startDate: Date, speed: CLLocationSpeed = 3) -> CLLocation {
        CLLocation(
            coordinate: .init(latitude: steps * step, longitude: 0),
            altitude: 0,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            course: -1,
            speed: speed,
            timestamp: date(offset, after: startDate)
        )
    }

    func date(_ offset: TimeInterval, after startDate: Date) -> Date {
        startDate.addingTimeInterval(offset)
    }

    private func expect(
        _ call: MockRecorderPersistence.Call,
        in persistence: MockRecorderPersistence,
        toCompleteBeforeFirst kind: Kind,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let completion = await persistence.index(of: .completed, of: call)
        let start = await persistence.firstIndex(of: .started, ofFirst: kind)
        #expect(completion != nil, "\(call.kind) did not complete", sourceLocation: sourceLocation)
        #expect(
            completion.flatMap { completion in start.map { completion < $0 } } == true,
            "\(call.kind) completed at \(String(describing: completion)), \(kind) started at \(String(describing: start))",
            sourceLocation: sourceLocation
        )
    }

    private func expect(
        _ call: MockRecorderPersistence.Call,
        in persistence: MockRecorderPersistence,
        toCompleteBeforeStartOf laterCall: MockRecorderPersistence.Call,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let completion = await persistence.index(of: .completed, of: call)
        let start = await persistence.index(of: .started, of: laterCall)
        #expect(completion != nil, "\(call.kind) did not complete", sourceLocation: sourceLocation)
        #expect(
            completion.flatMap { completion in start.map { completion < $0 } } == true,
            "\(call.kind) completed at \(String(describing: completion)), \(laterCall.kind) started at \(String(describing: start))",
            sourceLocation: sourceLocation
        )
    }

    private func expectDistanceToMatchStoredData(of workout: Workout, sourceLocation: SourceLocation = #_sourceLocation) {
        let expectedDistance = Calculation.calculateDistance(
            from: workout.route.map { RawWorkoutRouteDataSample(from: $0) },
            and: workout.pauses.map { RawWorkoutPause(from: $0) }
        ) ?? .zero
        #expect(
            abs(workout.distance - expectedDistance) <= 1e-6 * max(1, expectedDistance),
            "\(workout.distance) m stored instead of \(expectedDistance) m",
            sourceLocation: sourceLocation
        )
    }

    // MARK: - Fixture

    @MainActor
    struct Fixture {

        let persistence: MockRecorderPersistence
        let recorder: WorkoutRecorder

        /// - parameter prepare: Called with the wrapped database after the user was inserted and before the recorder is created.
        init(
            pauseAutomatically: Bool,
            distanceUnit: UnitLength? = nil,
            prepare: (Database) async throws -> Void = { _ in }
        ) async throws {
            persistence = try await MockRecorderPersistence()
            let preferences = UserPreferences(preferences: [:])
            preferences.pauseAutomatically = pauseAutomatically
            preferences.distanceUnit = distanceUnit
            try await persistence.database.insert(RawUser(name: "Test", preferences: preferences.preferences, creationDate: .now))
            try await prepare(persistence.database)
            let locationService = await IsolatedLocationService()
            locationService.status = .idle
            recorder = try await WorkoutRecorder(
                persistence: persistence,
                locationService: locationService,
                altitudeService: nil,
                stepService: nil
            )
        }

        /// - returns: The start date of the recording.
        func startRecording() async throws -> Date {
            try await recorder.startRecording()
            return try #require(await recorder.state.lastStartDate)
        }

        /// The workout being recorded or the last one recorded, as currently stored.
        func storedWorkout() throws -> Workout {
            let context = ModelContext(persistence.database.modelContainer)
            let workouts = try context.fetch(FetchDescriptor<Workout>())
            #expect(workouts.count == 1)
            return try #require(workouts.first)
        }

        /// - returns: The workout type published by the recorder once it equals the given one, or after a second at the latest.
        func publishedWorkoutType(settlingOn type: WorkoutType) async -> WorkoutType {
            let deadline = ContinuousClock.now + .seconds(1)
            while recorder.workoutType != type, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
            return recorder.workoutType
        }

        func storedRunningPause() throws -> RunningPause? {
            let workout = try storedWorkout()
            return workout.runningPauseStartDate.map { .init(startDate: $0, userInitiated: workout.runningPauseUserInitiated ?? false) }
        }
    }

    /// A location service that is not affected by the location manager: the test host is not allowed to receive background location
    /// updates and raises an exception when switching to them, and authorization changes or locations of the simulator would interfere
    /// with the status set and the locations processed by a test.
    private final class IsolatedLocationService: LocationService {

        override func changeMode(to newMode: Mode) {
            mode = newMode
        }

        override func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {}

        override func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}
    }
}
