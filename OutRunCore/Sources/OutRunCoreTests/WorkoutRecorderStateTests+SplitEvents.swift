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

    func location(meters: Double, at offset: TimeInterval, speed: CLLocationSpeed = 3) -> CLLocation {
        location(steps: meters / distance(alongSteps: 0, 1), at: offset, speed: speed)
    }

    /// Feeds one location per second at running speed, 10 m apart, starting at the given position and offset.
    /// - returns: The events of all locations.
    @discardableResult
    func walk(_ recording: DistanceRecording, from meters: Double, at offset: TimeInterval, count: Int) throws -> [WorkoutRecorderEvent] {
        try (0..<count).flatMap { index in
            try recording.process(location(meters: meters + 10 * Double(index), at: offset + Double(index))).events
        }
    }

    func isClose(_ value: Double, _ expectedValue: Double) -> Bool {
        abs(value - expectedValue) <= 1e-6 * max(1, abs(expectedValue))
    }

    /// Compares the events in order, the distance and duration of completed splits within a small tolerance.
    func expectEvents(
        _ events: [WorkoutRecorderEvent],
        _ expectedEvents: [WorkoutRecorderEvent],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let isMatching = events.count == expectedEvents.count && zip(events, expectedEvents).allSatisfy { event, expectedEvent in
            guard let split = event.split, let expectedSplit = expectedEvent.split else { return event == expectedEvent }
            return isClose(split.distance, expectedSplit.distance) && isClose(split.duration, expectedSplit.duration)
        }
        #expect(isMatching, "\(events) instead of \(expectedEvents)", sourceLocation: sourceLocation)
    }

    /// The step from 990 m at 99 s to 1010 m at 105 s crosses 1 km at 102 s.
    @Test("A split completes at 1 km with the interpolated active duration")
    func completesSplitAtKilometer() throws {
        let recording = try makeRecording(distanceUnit: .kilometers)
        expectEvents(try walk(recording, from: 0, at: 0, count: 100), [])
        let events = try recording.process(location(meters: 1010, at: 105)).events
        expectEvents(events, [.splitCompleted(at: 1000, duration: 102)])
        expectMatchingDistances(recording)
    }

    /// The jump from 990 m at 99 s to 3990 m at 129 s crosses 1, 2 and 3 km at 99.1 s, 109.1 s and 119.1 s.
    @Test("A step crossing several boundaries completes a split for each in order")
    func completesSplitsAcrossJump() throws {
        let recording = try makeRecording(distanceUnit: .kilometers)
        try walk(recording, from: 0, at: 0, count: 100)
        let events = try recording.process(location(meters: 3990, at: 129)).events
        expectEvents(events, [
            .splitCompleted(at: 1000, duration: 99.1),
            .splitCompleted(at: 2000, duration: 10),
            .splitCompleted(at: 3000, duration: 10),
        ])
    }

    /// At 10 m per second, 1 mi of 1609.344 m takes 160.9344 s.
    @Test("A split completes at each full mile for a user preferring miles")
    func completesSplitsInMiles() throws {
        let recording = try makeRecording(distanceUnit: .miles)
        let events = try walk(recording, from: 0, at: 0, count: 330)
        expectEvents(events, [
            .splitCompleted(at: 1609.344, duration: 160.9344),
            .splitCompleted(at: 3218.688, duration: 160.9344),
        ])
    }

    @Test("Without a distance unit, splits use the unit of the locale")
    func usesLocaleUnitByDefault() throws {
        let recording = try makeRecording()
        let unitDistance = Measurement(value: 1, unit: UserPreferences.fallbackDistanceUnit()).converted(to: .meters).value
        let events = try walk(recording, from: 0, at: 0, count: Int(unitDistance / 10) + 2)
        expectEvents(events, [.splitCompleted(at: unitDistance, duration: unitDistance / 10)])
    }

    /// The pause runs from 99.5 s to 125 s, after which the step from 990 m to 1010 m crosses 1 km at 127 s, 101.5 s active.
    @Test("No split completes while paused and the pause does not count")
    func noSplitWhilePaused() throws {
        let recording = try makeRecording(distanceUnit: .kilometers)
        try walk(recording, from: 0, at: 0, count: 100)
        try recording.pause(on: date(99.5))
        expectEvents(try walk(recording, from: 1000, at: 100, count: 21), [])
        #expect(recording.state.distance < 1000)
        try recording.resume(on: date(125))
        expectEvents(try recording.process(location(meters: 1210, at: 126)).events, [])
        let events = try recording.process(location(meters: 1230, at: 128)).events
        expectEvents(events, [.splitCompleted(at: 1000, duration: 101.5)])
        expectMatchingDistances(recording)
    }

    /// The location at 1010 m and 100 s arrives after the pause from 100.5 s to 101 s started or also ended. Its step crosses 1 km at
    /// 99.5 s, before the pause.
    @Test("A delayed step before a pause completes its split without the pause", arguments: [false, true])
    func delayedStepBeforePause(processedAfterResume: Bool) throws {
        let recording = try makeRecording(distanceUnit: .kilometers)
        try walk(recording, from: 0, at: 0, count: 100)
        try recording.pause(on: date(100.5))
        if processedAfterResume { try recording.resume(on: date(101)) }
        let events = try recording.process(location(meters: 1010, at: 100)).events
        expectEvents(events, [.splitCompleted(at: 1000, duration: 99.5)])
        expectMatchingDistances(recording)
    }

    /// The pause runs from 100 s to 120 s, after which the step from 990 m to 1010 m crosses 1 km at 120.5 s, 100.5 s active.
    @Test("A kept automatic pause does not count towards the split duration")
    func keptAutomaticPauseDoesNotCount() throws {
        let recording = try makeRecording(pauseAutomatically: true, distanceUnit: .kilometers)
        try walk(recording, from: 0, at: 0, count: 100)
        expectEvents(try recording.process(location(meters: 990, at: 100, speed: 0)).events, [])
        expectEvents(try recording.process(location(meters: 990, at: 110, speed: 0)).events, [.paused(since: date(100))])
        expectEvents(try recording.process(location(meters: 1000, at: 120)).events, [.resumed(at: date(120))])
        let events = try recording.process(location(meters: 1020, at: 121)).events
        expectEvents(events, [.splitCompleted(at: 1000, duration: 100.5)])
        expectMatchingDistances(recording)
    }

    /// The pauses from 99 s to 110 s are kept, the automatic pause continuing from 110 s is discarded at 114 s. Its held-back steps cross
    /// 1 km at 111.5 s, 100.5 s active, and the jump ending it crosses 2 km at 113.5 s, 102.5 s active.
    @Test("Splits of added-back steps follow resumed and precede the location's own")
    func addedBackStepsFollowResumed() throws {
        let recording = try makeRecording(pauseAutomatically: true, distanceUnit: .kilometers)
        try walk(recording, from: 0, at: 0, count: 99)
        try recording.process(location(meters: 990, at: 99, speed: 0))
        try recording.pause(on: date(100))
        try recording.resume(on: date(110))
        #expect(recording.state.status == .paused(manual: false))
        let heldBackEvents = try [(1000.0, 111.0), (1020, 112), (1040, 113)].flatMap { meters, offset in
            try recording.process(location(meters: meters, at: offset, speed: 0.5)).events
        }
        expectEvents(heldBackEvents, [])
        #expect(recording.state.distance < 1000)
        let events = try recording.process(location(meters: 2980, at: 114)).events
        expectEvents(events, [
            .resumed(at: date(114)),
            .splitCompleted(at: 1000, duration: 100.5),
            .splitCompleted(at: 2000, duration: 2),
        ])
        expectMatchingDistances(recording)
    }

    /// The first recording ends at 1010 m by adding back the steps of a discarded automatic pause. The next one starts at 200 s and crosses
    /// 1 km at 302 s.
    @Test("Ending emits no split and leaves none for the next recording")
    func endLeavesNoSplit() throws {
        let recording = try makeRecording(pauseAutomatically: true, distanceUnit: .kilometers)
        try walk(recording, from: 0, at: 0, count: 99)
        try recording.process(location(meters: 990, at: 99, speed: 0))
        try recording.process(location(meters: 1010, at: 100, speed: 0.5))
        #expect(try recording.end(on: date(101)) > 1000)
        expectEvents(recording.events.filter { $0.split != nil }, [])
        try recording.state.startOrContinue(makeWorkout(), on: date(200))
        let nextRecording = DistanceRecording(state: recording.state, startDate: date(200))
        expectEvents(try walk(nextRecording, from: 0, at: 200, count: 100), [])
        let events = try nextRecording.process(location(meters: 1010, at: 305)).events
        expectEvents(events, [.splitCompleted(at: 1000, duration: 102)])
    }
}
