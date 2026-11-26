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

extension WorkoutRecorderTests {

    @Test("A confirmed pause and the location ending it yield paused and resumed")
    func yieldsConfirmedPauseAndResume() async throws {
        let fixture = try await Fixture(pauseAutomatically: true)
        let events = EventCollector(of: fixture.recorder)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        await fixture.recorder.process(location(steps: 1, at: 2, after: startDate, speed: 0))
        await fixture.recorder.process(location(steps: 1, at: 7, after: startDate, speed: 0))
        let automaticPause = WorkoutRecorderEvent.paused(since: date(2, after: startDate))
        #expect(await events.waitForPausedStateChanges(count: 1) == [automaticPause])

        await fixture.recorder.process(location(steps: 2, at: 9, after: startDate))

        #expect(await events.waitForPausedStateChanges(count: 2) == [automaticPause, .resumed(at: date(9, after: startDate))])
    }

    @Test("A pause discarded within 5 s yields no events")
    func discardedPauseYieldsNothing() async throws {
        let fixture = try await Fixture(pauseAutomatically: true)
        let events = EventCollector(of: fixture.recorder)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        await fixture.recorder.process(location(steps: 1, at: 2, after: startDate, speed: 0))
        #expect(await fixture.recorder.state.status == .paused(manual: false))
        await fixture.recorder.process(location(steps: 1, at: 4, after: startDate, speed: 0))

        await fixture.recorder.process(location(steps: 2, at: 6, after: startDate))

        #expect(await fixture.recorder.state.status == .recording)
        try await Task.sleep(for: forbiddenCallWait)
        #expect(events.pausedStateChanges.isEmpty)
    }

    @Test("A restored pause yields resumed once a fast location ends it")
    func restoredPauseYieldsResume() async throws {
        let startDate = Date(timeIntervalSinceReferenceDate: Date.now.timeIntervalSinceReferenceDate.rounded(.down) - 60)
        let runningPause = RunningPause(startDate: startDate.addingTimeInterval(30), userInitiated: false)
        let fixture = try await Fixture(pauseAutomatically: true) { database in
            let workout = try await database.initializeWorkout(with: .running, startDate: startDate)
            try await database.updatePauses(ofWorkoutWith: workout.id, endedPause: nil, runningPause: runningPause)
        }
        let events = EventCollector(of: fixture.recorder)
        #expect(await fixture.recorder.state.runningPause == runningPause)
        let recoveryDate = try #require(await fixture.recorder.state.lastStartDate)

        await fixture.recorder.process(location(steps: 0, at: 1, after: recoveryDate))

        #expect(await fixture.recorder.state.status == .recording)
        #expect(await events.waitForPausedStateChanges(count: 1) == [.resumed(at: date(1, after: recoveryDate))])
    }

    /// The next recording has a pause discarded within 5 s, whose end would yield resumed if the paused state carried over.
    @Test("Ending or discarding yields no events, nor does the next recording", arguments: [false, true])
    func endingYieldsNoEvents(discarding: Bool) async throws {
        let fixture = try await Fixture(pauseAutomatically: true)
        let events = EventCollector(of: fixture.recorder)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))
        await fixture.recorder.process(location(steps: 1, at: 2, after: startDate, speed: 0))
        await fixture.recorder.process(location(steps: 1, at: 7, after: startDate, speed: 0))
        let automaticPause = WorkoutRecorderEvent.paused(since: date(2, after: startDate))
        #expect(await events.waitForPausedStateChanges(count: 1) == [automaticPause])

        if discarding {
            try await fixture.recorder.discardRecording()
        } else {
            _ = try await fixture.recorder.endRecording()
        }
        let nextStartDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: nextStartDate))
        await fixture.recorder.process(location(steps: 1, at: 2, after: nextStartDate, speed: 0))
        await fixture.recorder.process(location(steps: 2, at: 4, after: nextStartDate))

        #expect(await fixture.recorder.state.status == .recording)
        try await Task.sleep(for: forbiddenCallWait)
        #expect(events.pausedStateChanges == [automaticPause])
    }

    @Test("A manual pause and resume tap yield paused and resumed")
    func yieldsManualPauseAndResume() async throws {
        let fixture = try await Fixture(pauseAutomatically: false)
        let events = EventCollector(of: fixture.recorder)
        let startDate = try await fixture.startRecording()
        await fixture.recorder.process(location(steps: 0, at: 1, after: startDate))

        try await fixture.recorder.pauseRecording()
        try await fixture.recorder.resumeRecording()

        let pause = try #require(try fixture.storedWorkout().pauses.first)
        #expect(await events.waitForPausedStateChanges(count: 2) == [.paused(since: pause.startDate), .resumed(at: pause.endDate)])
    }

    /// The jump of 100 steps in 10 s crosses 1 km after the share of its 10 s that 1000 m take of its distance.
    @Test("A step crossing 1 km yields a completed split")
    func yieldsCompletedSplit() async throws {
        let fixture = try await Fixture(pauseAutomatically: false, distanceUnit: .kilometers)
        let events = EventCollector(of: fixture.recorder)
        let startDate = try await fixture.startRecording()
        let start = location(steps: 0, at: 1, after: startDate)
        let jump = location(steps: 100, at: 11, after: startDate)
        await fixture.recorder.process(start)

        await fixture.recorder.process(jump)

        let splits = await events.waitForEvents(count: 1) { $0.split != nil }.compactMap(\.split)
        #expect(splits.count == 1)
        let split = try #require(splits.first)
        #expect(abs(split.distance - 1000) < 1e-6)
        #expect(abs(split.duration - (1 + 10 * 1000 / jump.distance(from: start))) < 1e-6)
    }

    /// Collects the events yielded by a recorder, so that a test waits for them for a bounded time instead of hanging on the stream.
    @MainActor
    final class EventCollector {

        private(set) var events: [WorkoutRecorderEvent] = []
        private var task: Task<Void, Never>?

        init(of recorder: WorkoutRecorder) {
            let stream = recorder.events
            task = Task { [weak self] in
                for await event in stream {
                    self?.events.append(event)
                }
            }
        }

        isolated deinit {
            task?.cancel()
        }

        var pausedStateChanges: [WorkoutRecorderEvent] { events.pausedStateChanges }

        /// - returns: The events collected that match `isIncluded` once there are at least `count` of them, or after a second at the
        /// latest.
        func waitForEvents(count: Int, where isIncluded: (WorkoutRecorderEvent) -> Bool) async -> [WorkoutRecorderEvent] {
            let deadline = ContinuousClock.now + .seconds(1)
            while events.filter(isIncluded).count < count, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
            return events.filter(isIncluded)
        }

        func waitForPausedStateChanges(count: Int) async -> [WorkoutRecorderEvent] {
            await waitForEvents(count: count, where: \.isPausedStateChange)
        }
    }
}
