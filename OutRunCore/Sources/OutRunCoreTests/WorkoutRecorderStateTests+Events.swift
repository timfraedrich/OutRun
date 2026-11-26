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
import Testing

extension WorkoutRecorderStateTests {

    func expectMatchingEvents(_ recording: DistanceRecording, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(recording.events.pausedStateChanges == recording.expectedEvents, sourceLocation: sourceLocation)
    }

    /// The pause starts at 3 s: a location at 7.9 s does not confirm it, one at 8 s does.
    @Test("An automatic pause is confirmed by the first location 5 s after its start")
    func confirmsAfterFiveSeconds() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        #expect(try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil).events.isEmpty)
        #expect(try state.processLocation(location(steps: 2, at: 7.9, speed: 0), with: nil).events.isEmpty)
        #expect(try state.processLocation(location(steps: 2, at: 8, speed: 0), with: nil).events == [.paused(since: date(3))])
    }

    @Test("An inaccurate location confirms an automatic pause")
    func inaccurateLocationConfirms() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        let events = try state.processLocation(location(steps: 2, at: 8, speed: 0, accuracy: 165), with: nil).events
        #expect(events == [.paused(since: date(3))])
        #expect(state.status == .paused(manual: false))
    }

    @Test("A confirmed automatic pause is announced only once")
    func confirmsOnce() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        #expect(try state.processLocation(location(steps: 2, at: 8, speed: 0), with: nil).events == [.paused(since: date(3))])
        #expect(try state.processLocation(location(steps: 2, at: 9, speed: 0.5), with: nil).events.isEmpty)
        #expect(try state.processLocation(location(steps: 2, at: 20, speed: 0), with: nil).events.isEmpty)
        #expect(state.status == .paused(manual: false))
    }

    @Test("A confirmed automatic pause resumes when a fast location ends it")
    func confirmedPauseResumes() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        #expect(try state.processLocation(location(steps: 2, at: 8, speed: 0), with: nil).events == [.paused(since: date(3))])
        #expect(try state.processLocation(location(steps: 3, at: 12, speed: 3), with: nil).events == [.resumed(at: date(12))])
        #expect(try state.processLocation(location(steps: 4, at: 13, speed: 3), with: nil).events.isEmpty)
    }

    @Test("A fast location 5 s after the pause start pauses and resumes at once", arguments: [8.0, 20.0])
    func pausesAndResumesAtOnce(resumeOffset: TimeInterval) throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        let events = try state.processLocation(location(steps: 3, at: resumeOffset, speed: 3), with: nil).events
        #expect(state.status == .recording)
        #expect(events == [.paused(since: date(3)), .resumed(at: date(resumeOffset))])
    }

    /// The fast location at 7.9 s ends the pause before any location 5 s after its start at 3 s.
    @Test("An automatic pause ending within 5 s emits nothing")
    func discardedPauseIsSilent() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        #expect(try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil).events.isEmpty)
        #expect(state.status == .paused(manual: false))
        #expect(try state.processLocation(location(steps: 2, at: 6, speed: 0.5), with: nil).events.isEmpty)
        let result = try state.processLocation(location(steps: 3, at: 7.9, speed: 3), with: nil)
        #expect(result.pause == nil)
        #expect(result.events.isEmpty)
        #expect(state.status == .recording)
    }

    /// The location at 9.5 s predates the manual resume at 10 s, so the pause starts at 10 s and is confirmed at 15 s.
    @Test("A clamped automatic pause is confirmed 5 s after its clamped start")
    func confirmsFromClampedStart() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.pause(on: date(3))
        _ = try state.resume(on: date(10))
        #expect(try state.processLocation(location(steps: 2, at: 9.5, speed: 0), with: nil).events.isEmpty)
        #expect(state.runningPause == RunningPause(startDate: date(10), userInitiated: false))
        #expect(try state.processLocation(location(steps: 2, at: 14.6, speed: 0), with: nil).events.isEmpty)
        #expect(try state.processLocation(location(steps: 2, at: 15, speed: 0), with: nil).events == [.paused(since: date(10))])
    }

    /// Automatic pauses stop applying by disabling the preference or changing the workout type.
    @Test("A confirmed pause resumes once automatic pauses no longer apply", arguments: [true, false])
    func noLongerApplyingResumes(disablingPreference: Bool) throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        #expect(try state.processLocation(location(steps: 2, at: 8, speed: 0), with: nil).events == [.paused(since: date(3))])
        if disablingPreference {
            state.update(basedOn: makeUser(pauseAutomatically: false))
        } else {
            state.changeWorkoutType(to: .hiking)
        }
        #expect(try state.processLocation(location(steps: 2, at: 10, speed: 0), with: nil).events == [.resumed(at: date(10))])
        #expect(state.status == .recording)
    }

    @Test("An unconfirmed pause ending as automatic pauses stop applying is silent")
    func noLongerApplyingUnconfirmedIsSilent() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        #expect(try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil).events.isEmpty)
        #expect(state.status == .paused(manual: false))
        state.update(basedOn: makeUser(pauseAutomatically: false))
        #expect(try state.processLocation(location(steps: 2, at: 6, speed: 0), with: nil).events.isEmpty)
        #expect(state.status == .recording)
    }

    /// In the next recording, a short automatic pause stays silent and a manual pause emits paused.
    @Test("Ending leaves no paused state for the next recording", arguments: [false, true])
    func endDoesNotCarryOver(manuallyPaused: Bool) throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        if manuallyPaused {
            _ = try state.pause(on: date(3))
        } else {
            _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
            #expect(try state.processLocation(location(steps: 2, at: 8, speed: 0), with: nil).events == [.paused(since: date(3))])
        }
        _ = try state.end(on: date(20))
        try state.startOrContinue(makeWorkout(), on: date(20))
        try run(state, from: 0, at: 21, count: 2)
        #expect(try state.processLocation(location(steps: 2, at: 23, speed: 0), with: nil).events.isEmpty)
        #expect(try state.processLocation(location(steps: 3, at: 25, speed: 3), with: nil).events.isEmpty)
        #expect(try state.pause(on: date(26)).events == [.paused(since: date(26))])
    }

    @Test("Events follow the pauses and taps of a randomized recording", arguments: [1, 7, 42, 1_234, 98_765, 2_718_281] as [UInt64])
    func randomizedRecordingEvents(seed: UInt64) throws {
        let recording = try makeRecording(pauseAutomatically: true)
        let endOffset = try simulateRandomRecording(recording, locationsFrom: 0, tapsFrom: 0, seed: seed)
        try recording.end(on: date(endOffset))
        expectMatchingEvents(recording)
    }

    @Test(
        "Events follow the pauses and taps of a randomized recovered recording",
        arguments: [true, false], [1, 7, 42, 1_234, 98_765, 2_718_281] as [UInt64]
    )
    func randomizedRecoveredRecordingEvents(userInitiated: Bool, seed: UInt64) throws {
        let recording = try makeRecoveredRecording(
            pauseAutomatically: true,
            runningPause: .init(startDate: date(3.5), userInitiated: userInitiated),
            recoveryOffset: 20
        )
        let endOffset = try simulateRandomRecording(
            recording,
            locationsFrom: 18,
            tapsFrom: 20,
            startingManuallyPaused: userInitiated,
            seed: seed
        )
        try recording.end(on: date(endOffset))
        expectMatchingEvents(recording)
    }
}
