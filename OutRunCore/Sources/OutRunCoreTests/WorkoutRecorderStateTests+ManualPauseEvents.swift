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

    @Test("A manual pause while recording emits paused, its resume resumed")
    func manualPauseFromRecording() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        #expect(try state.pause(on: date(3)).events == [.paused(since: date(3))])
        #expect(try state.processLocation(location(steps: 3, at: 9, speed: 3), with: nil).events.isEmpty)
        #expect(try state.resume(on: date(10)).events == [.resumed(at: date(10))])
        #expect(try state.processLocation(location(steps: 4, at: 11, speed: 3), with: nil).events.isEmpty)
    }

    /// The resume at 8 s is clamped to the pause start at 10 s, and the next pause at 9 s to that resume.
    @Test("Taps dated before the last pause change emit its date")
    func tapsEmitClampedDates() throws {
        let state = try makeState()
        try run(state, from: 0, at: 1, count: 2)
        #expect(try state.pause(on: date(10)).events == [.paused(since: date(10))])
        #expect(try state.resume(on: date(8)).events == [.resumed(at: date(10))])
        #expect(try state.pause(on: date(9)).events == [.paused(since: date(10))])
    }

    /// The location at 9 s arrives 5 s after the start of the superseded pause, during the manual pause, which keeps the state paused.
    @Test("A manual pause during an unconfirmed automatic pause emits paused")
    func manualPauseDuringUnconfirmedPause() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        #expect(try state.processLocation(location(steps: 2, at: 6, speed: 0), with: nil).events.isEmpty)
        let result = try state.pause(on: date(7))
        #expect(result.pause != nil)
        #expect(result.events == [.paused(since: date(7))])
        #expect(try state.processLocation(location(steps: 2, at: 9, speed: 0), with: nil).events.isEmpty)
        #expect(try state.processLocation(location(steps: 3, at: 10, speed: 3), with: nil).events.isEmpty)
        #expect(try state.resume(on: date(12)).events == [.resumed(at: date(12))])
        #expect(state.status == .recording)
    }

    @Test("A manual pause during a confirmed automatic pause emits nothing")
    func manualPauseDuringConfirmedPause() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        #expect(try state.processLocation(location(steps: 2, at: 8, speed: 0), with: nil).events == [.paused(since: date(3))])
        let result = try state.pause(on: date(10))
        #expect(result.pause != nil)
        #expect(result.events.isEmpty)
        #expect(try state.processLocation(location(steps: 3, at: 12, speed: 3), with: nil).events.isEmpty)
        #expect(try state.resume(on: date(20)).events == [.resumed(at: date(20))])
        #expect(state.status == .recording)
    }

    /// The automatic pause continuing from the manual resume at 15 s ends at 17 s, short enough to be discarded, or at 25 s.
    @Test("A pause continuing after a manual resume emits resumed when it ends", arguments: [17.0, 25.0])
    func continuingPauseResumes(resumeOffset: TimeInterval) throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        #expect(try state.pause(on: date(5)).events == [.paused(since: date(5))])
        #expect(try state.resume(on: date(15)).events.isEmpty)
        #expect(state.status == .paused(manual: false))
        #expect(try state.processLocation(location(steps: 2, at: 16, speed: 0), with: nil).events.isEmpty)
        let events = try state.processLocation(location(steps: 3, at: resumeOffset, speed: 3), with: nil).events
        #expect(state.status == .recording)
        #expect(events == [.resumed(at: date(resumeOffset))])
    }
}
