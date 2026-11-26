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

    /// Restored at 4.5 s, the pause from 3.5 s ends at 6 s and is discarded; restored at 20 s, it ends at 31 s and is kept.
    @Test("A restored automatic pause emits only resumed when it ends", arguments: zip([4.5, 20.0], [6.0, 31.0]))
    func restoredAutomaticPauseResumes(recoveryOffset: TimeInterval, resumeOffset: TimeInterval) throws {
        let state = try makeRecoveredRecording(
            pauseAutomatically: true,
            runningPause: .init(startDate: date(3.5), userInitiated: false),
            recoveryOffset: recoveryOffset
        ).state
        #expect(try state.processLocation(location(steps: 5, at: recoveryOffset + 0.5, speed: 0), with: nil).events.isEmpty)
        let events = try state.processLocation(location(steps: 6, at: resumeOffset, speed: 3), with: nil).events
        #expect(state.status == .recording)
        #expect(events == [.resumed(at: date(resumeOffset))])
    }

    /// The recovered state has automatic pauses disabled.
    @Test("A restored pause resumes once automatic pauses no longer apply")
    func restoredPauseNoLongerApplying() throws {
        let state = try makeRecoveredRecording(runningPause: .init(startDate: date(4), userInitiated: false), recoveryOffset: 20).state
        #expect(try state.processLocation(location(steps: 5, at: 21, speed: 0), with: nil).events == [.resumed(at: date(21))])
        #expect(state.status == .recording)
    }

    @Test("A manual pause during a restored automatic pause emits nothing")
    func manualPauseDuringRestoredPause() throws {
        let state = try makeRecoveredRecording(
            pauseAutomatically: true,
            runningPause: .init(startDate: date(3.5), userInitiated: false),
            recoveryOffset: 20
        ).state
        let result = try state.pause(on: date(25))
        #expect(result.pause != nil)
        #expect(result.events.isEmpty)
        #expect(try state.processLocation(location(steps: 6, at: 26, speed: 3), with: nil).events.isEmpty)
        #expect(try state.resume(on: date(30)).events == [.resumed(at: date(30))])
        #expect(state.status == .recording)
    }

    @Test("A restored manual pause emits only resumed on the manual resume")
    func restoredManualPauseResumes() throws {
        let state = try makeRecoveredRecording(
            pauseAutomatically: true,
            runningPause: .init(startDate: date(3.5), userInitiated: true),
            recoveryOffset: 20
        ).state
        #expect(try state.processLocation(location(steps: 5, at: 21, speed: 3), with: nil).events.isEmpty)
        #expect(try state.resume(on: date(25)).events == [.resumed(at: date(25))])
        #expect(state.status == .recording)
    }
}
