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

    @Test("The location starting an automatic pause counts towards the distance")
    func locationStartingAutomaticPauseCounts() throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try run(recording, from: 0, at: 1, count: 3)
        #expect(try recording.process(location(steps: 3, at: 4, speed: 0)).sample != nil)
        #expect(recording.state.status == .paused(manual: false))
        for offset in stride(from: 5.0, through: 11, by: 1) {
            try recording.process(location(steps: 3, at: offset, speed: 0))
        }
        #expect(try recording.process(location(steps: 3, at: 12, speed: 3)).sample == nil)
        #expect(recording.state.status == .recording)
        #expect(recording.pauses.count == 1)
        try run(recording, from: 4, at: 13, count: 3)
        try recording.end(on: date(16))
        expectMatchingDistances(recording)
    }

    @Test("The step from the location ending an automatic pause counts towards the distance")
    func stepFromLocationEndingAutomaticPauseCounts() throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try run(recording, from: 0, at: 1, count: 3)
        #expect(try recording.process(location(steps: 2, at: 4, speed: 0)).sample == nil)
        #expect(recording.state.status == .paused(manual: false))
        for offset in stride(from: 5.0, through: 9, by: 1) {
            try recording.process(location(steps: 2, at: offset, speed: 0))
        }
        #expect(try recording.process(location(steps: 3, at: 10, speed: 3)).sample != nil)
        #expect(recording.state.status == .recording)
        #expect(recording.pauses.count == 1)
        #expect(recording.pauses.first?.endDate == date(10))
        try run(recording, from: 4, at: 11, count: 3)
        let expectedDistance = distance(alongSteps: 0, 1, 2) + distance(alongSteps: 3, 4, 5, 6)
        expectDistance(recording.state.distance, expectedDistance)
        expectDistance(try recording.end(on: date(14)), expectedDistance)
        expectMatchingDistances(recording)
    }

    @Test("A discarded short automatic pause does not interrupt the distance")
    func discardedShortAutomaticPauseKeepsDistance() throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try run(recording, from: 0, at: 1, count: 3)
        try recording.process(location(steps: 3, at: 4, speed: 0))
        #expect(try recording.process(location(steps: 4, at: 6, speed: 0.5)).sample != nil)
        #expect(recording.state.status == .paused(manual: false))
        #expect(try recording.process(location(steps: 5, at: 7, speed: 3)).pause == nil)
        #expect(recording.state.status == .recording)
        try run(recording, from: 6, at: 8, count: 3)
        try recording.end(on: date(11))
        #expect(recording.pauses.isEmpty)
        expectMatchingDistances(recording)
    }

    @Test("Ending during a confirmed automatic pause keeps the distance to the location starting it")
    func endDuringConfirmedAutomaticPause() throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try run(recording, from: 0, at: 1, count: 3)
        try recording.process(location(steps: 3, at: 4, speed: 0))
        #expect(try recording.process(location(steps: 4, at: 8, speed: 0.5)).sample != nil)
        try recording.end(on: date(12))
        #expect(recording.pauses.count == 1)
        expectMatchingDistances(recording)
    }

    @Test("Ending during a short automatic pause keeps the distance through it")
    func endDuringShortAutomaticPause() throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try run(recording, from: 0, at: 1, count: 3)
        try recording.process(location(steps: 3, at: 4, speed: 0))
        #expect(try recording.process(location(steps: 4, at: 6, speed: 0.5)).sample != nil)
        #expect(recording.state.status == .paused(manual: false))
        try recording.end(on: date(7))
        #expect(recording.pauses.isEmpty)
        expectMatchingDistances(recording)
    }

    @Test(
        "A short automatic pause ending because it no longer applies does not interrupt the distance",
        arguments: [false, true]
    )
    func shortAutomaticPauseEndingAsNoLongerApplicable(byChangingWorkoutType: Bool) throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try run(recording, from: 0, at: 1, count: 3)
        try recording.process(location(steps: 3, at: 4, speed: 0))
        #expect(try recording.process(location(steps: 4, at: 5, speed: 0)).sample != nil)
        #expect(recording.state.status == .paused(manual: false))
        if byChangingWorkoutType {
            recording.state.changeWorkoutType(to: .hiking)
        } else {
            recording.state.update(basedOn: makeUser(pauseAutomatically: false))
        }
        #expect(try recording.process(location(steps: 5, at: 6, speed: 0)).pause == nil)
        #expect(recording.state.status == .recording)
        try run(recording, from: 6, at: 7, count: 2)
        try recording.end(on: date(9))
        expectMatchingDistances(recording)
    }

    @Test("A location timestamped before a manual pause but processed after it counts towards the distance")
    func delayedLocationBeforeManualPauseCounts() throws {
        let recording = try makeRecording()
        try run(recording, from: 0, at: 1, count: 3)
        try recording.pause(on: date(4.5))
        #expect(try recording.process(location(steps: 3, at: 4, speed: 3)).sample != nil)
        try recording.resume(on: date(10))
        try run(recording, from: 4, at: 11, count: 3)
        try recording.end(on: date(14))
        #expect(recording.pauses.count == 1)
        expectMatchingDistances(recording)
    }

    @Test("A location timestamped before a manual resume but processed after it does not count towards the distance")
    func delayedLocationBeforeManualResumeDoesNotCount() throws {
        let recording = try makeRecording()
        try run(recording, from: 0, at: 1, count: 3)
        try recording.pause(on: date(3.5))
        try recording.resume(on: date(10))
        #expect(try recording.process(location(steps: 3, at: 9.8, speed: 3)).sample != nil)
        try run(recording, from: 4, at: 11, count: 3)
        try recording.end(on: date(14))
        #expect(recording.pauses.count == 1)
        expectMatchingDistances(recording)
    }

    @Test("A location timestamped exactly at a manual pause counts towards the distance", arguments: [false, true])
    func locationAtManualPauseCounts(processedAfterPause: Bool) throws {
        let recording = try makeRecording()
        try run(recording, from: 0, at: 1, count: 3)
        if processedAfterPause { try recording.pause(on: date(4)) }
        #expect(try recording.process(location(steps: 3, at: 4, speed: 3)).sample != nil)
        if !processedAfterPause { try recording.pause(on: date(4)) }
        try recording.resume(on: date(10))
        try run(recording, from: 4, at: 11, count: 3)
        let expectedDistance = distance(alongSteps: 0, 1, 2, 3) + distance(alongSteps: 4, 5, 6)
        expectDistance(recording.state.distance, expectedDistance)
        expectDistance(try recording.end(on: date(14)), expectedDistance)
        #expect(recording.pauses.count == 1)
        expectMatchingDistances(recording)
    }

    @Test(
        "The step from a location timestamped exactly at a manual resume counts towards the distance",
        arguments: [false, true]
    )
    func stepFromLocationAtManualResumeCounts(processedAfterResume: Bool) throws {
        let recording = try makeRecording()
        try run(recording, from: 0, at: 1, count: 3)
        try recording.pause(on: date(3.5))
        if processedAfterResume { try recording.resume(on: date(10)) }
        #expect(try recording.process(location(steps: 3, at: 10, speed: 3)).sample != nil)
        if !processedAfterResume { try recording.resume(on: date(10)) }
        try run(recording, from: 4, at: 11, count: 3)
        let expectedDistance = distance(alongSteps: 0, 1, 2) + distance(alongSteps: 3, 4, 5, 6)
        expectDistance(recording.state.distance, expectedDistance)
        expectDistance(try recording.end(on: date(14)), expectedDistance)
        #expect(recording.pauses.count == 1)
        expectMatchingDistances(recording)
    }

    @Test("A manual pause without duration at the timestamp of a location does not interrupt the distance")
    func zeroLengthManualPauseAtLocation() throws {
        let recording = try makeRecording()
        try run(recording, from: 0, at: 1, count: 3)
        try recording.pause(on: date(4))
        try recording.resume(on: date(4))
        #expect(try recording.process(location(steps: 3, at: 4, speed: 3)).sample != nil)
        try run(recording, from: 4, at: 5, count: 3)
        let expectedDistance = distance(alongSteps: 0, 1, 2, 3, 4, 5, 6)
        expectDistance(recording.state.distance, expectedDistance)
        expectDistance(try recording.end(on: date(8)), expectedDistance)
        #expect(recording.pauses.count == 1)
        expectMatchingDistances(recording)
    }

    @Test("A manual pause without duration between two locations does not interrupt the distance")
    func zeroLengthManualPauseBetweenLocations() throws {
        let recording = try makeRecording()
        try run(recording, from: 0, at: 1, count: 3)
        try recording.pause(on: date(3.5))
        try recording.resume(on: date(3.5))
        try run(recording, from: 3, at: 4, count: 4)
        let expectedDistance = distance(alongSteps: 0, 1, 2, 3, 4, 5, 6)
        expectDistance(recording.state.distance, expectedDistance)
        expectDistance(try recording.end(on: date(8)), expectedDistance)
        #expect(recording.pauses.count == 1)
        expectMatchingDistances(recording)
    }

    @Test("A short automatic pause superseded by a manual pause is kept including the location starting it")
    func shortAutomaticPauseSupersededByManualPause() throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try run(recording, from: 0, at: 1, count: 3)
        #expect(try recording.process(location(steps: 3, at: 4, speed: 0)).sample != nil)
        #expect(try recording.process(location(steps: 4, at: 5, speed: 1.2)).sample != nil)
        try recording.pause(on: date(6))
        #expect(recording.pauses.first?.startDate == date(4))
        #expect(recording.pauses.first?.endDate == date(6))
        #expect(recording.pauses.first?.userInitiated == false)
        try recording.process(location(steps: 5, at: 7, speed: 3))
        try recording.resume(on: date(9))
        #expect(recording.state.status == .recording)
        try run(recording, from: 6, at: 10, count: 3)
        try recording.end(on: date(13))
        #expect(recording.pauses.count == 2)
        expectMatchingDistances(recording)
    }

    @Test("The distance during a short automatic pause superseded by a manual pause is not added back")
    func distanceDuringSupersededShortAutomaticPauseIsNotAddedBack() throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try run(recording, from: 0, at: 1, count: 3)
        #expect(try recording.process(location(steps: 2, at: 4, speed: 0)).sample == nil)
        #expect(try recording.process(location(steps: 3, at: 5, speed: 1.2)).sample != nil)
        try recording.pause(on: date(6))
        try recording.process(location(steps: 4, at: 7, speed: 3))
        try recording.resume(on: date(9))
        try run(recording, from: 5, at: 10, count: 3)
        try recording.end(on: date(13))
        #expect(recording.pauses.count == 2)
        expectMatchingDistances(recording)
    }

    @Test("The distance matches for an automatic pause continuing after a manual pause")
    func automaticPauseContinuingAfterManualPause() throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try run(recording, from: 0, at: 1, count: 2)
        try recording.pause(on: date(3))
        #expect(try recording.process(location(steps: 3, at: 4, speed: 0)).sample != nil)
        try recording.resume(on: date(10))
        #expect(recording.state.status == .paused(manual: false))
        #expect(try recording.process(location(steps: 4, at: 20, speed: 3)).pause?.startDate == date(10))
        try run(recording, from: 5, at: 21, count: 3)
        try recording.end(on: date(24))
        #expect(recording.pauses.count == 2)
        expectMatchingDistances(recording)
    }

    @Test("The distance matches for a short automatic pause continuing after a manual pause")
    func shortAutomaticPauseContinuingAfterManualPause() throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try run(recording, from: 0, at: 1, count: 2)
        try recording.pause(on: date(3))
        try recording.process(location(steps: 3, at: 4, speed: 0))
        try recording.resume(on: date(10))
        #expect(try recording.process(location(steps: 4, at: 11, speed: 0.5)).sample != nil)
        #expect(recording.state.status == .paused(manual: false))
        #expect(try recording.process(location(steps: 5, at: 12, speed: 3)).pause == nil)
        try run(recording, from: 6, at: 13, count: 2)
        try recording.end(on: date(15))
        #expect(recording.pauses.count == 1)
        expectMatchingDistances(recording)
    }

    @Test("Locations filtered out at automatic pause boundaries do not affect the distance", arguments: [6.0, 10.0])
    func filteredLocationsAtAutomaticPauseBoundaries(resumeOffset: TimeInterval) throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try run(recording, from: 0, at: 1, count: 3)
        #expect(try recording.process(location(steps: 3, at: 3.3, speed: 0)).sample == nil)
        #expect(recording.state.status == .paused(manual: false))
        #expect(try recording.process(location(steps: 3, at: 5, speed: 0)).sample != nil)
        #expect(try recording.process(location(steps: 3, at: resumeOffset, speed: 3)).sample == nil)
        #expect(recording.state.status == .recording)
        try run(recording, from: 4, at: resumeOffset + 1, count: 3)
        try recording.end(on: date(resumeOffset + 4))
        expectMatchingDistances(recording)
    }

    @Test(
        "The live distance matches the stored statistics in a randomized recording",
        arguments: [1, 7, 42, 1_234, 98_765, 2_718_281] as [UInt64]
    )
    func randomizedRecording(seed: UInt64) throws {
        let recording = try makeRecording(pauseAutomatically: true)
        let endOffset = try simulateRandomRecording(recording, locationsFrom: 0, tapsFrom: 0, seed: seed)
        try recording.end(on: date(endOffset))
        #expect(!recording.route.isEmpty)
        expectMatchingDistances(recording)
    }
}
