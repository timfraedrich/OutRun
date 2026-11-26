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

    /// Starts recording a workout as returned by continuing or recovering it on `continueOffset`: a route with one step on each side
    /// of a pause, followed by the pause inserted from the end of the recording interruption up to `continueOffset`.
    /// - parameter storedDistance: The distance stored with the workout, by default the one calculated from its route and pauses.
    func makeContinuedRecording(
        pauseAutomatically: Bool = false,
        distanceUnit: UnitLength? = nil,
        interruptedByUser: Bool,
        continueOffset: TimeInterval,
        storedDistance: Double? = nil
    ) throws -> DistanceRecording {
        let route = (0...4).map { RawWorkoutRouteDataSample(from: location(steps: Double($0), at: Double($0), speed: 3)) }
        let pauses = [
            RawWorkoutPause(startDate: date(1.5), endDate: date(2.5), userInitiated: true),
            RawWorkoutPause(startDate: date(5), endDate: date(continueOffset), userInitiated: interruptedByUser)
        ]
        let workout = RawWorkout(
            id: .init(),
            type: .running,
            distance: storedDistance ?? Calculation.calculateDistance(from: route, and: pauses) ?? .zero,
            startDate: startDate,
            endDate: nil,
            energy: nil,
            repetitions: nil,
            isRace: false,
            name: nil,
            comment: nil,
            creationDate: startDate,
            lastEditDate: date(5),
            source: .native,
            route: route,
            pauses: pauses
        )
        let state = WorkoutRecorderState(
            user: makeUser(pauseAutomatically: pauseAutomatically, distanceUnit: distanceUnit),
            latestWorkoutType: .running
        )
        try state.signalSuccessfulInitialization()
        try state.startOrContinue(workout, on: date(continueOffset))
        return DistanceRecording(state: state, startDate: startDate, continuedWorkout: workout, recordingStartDate: date(continueOffset))
    }

    @Test("A location timestamped before the start is ignored")
    func locationBeforeStartIsIgnored() throws {
        let recording = try makeRecording()
        let result = try recording.process(location(steps: 0, at: -1, speed: 3))
        #expect(result.sample == nil)
        #expect(result.pause == nil)
        #expect(recording.state.route.isEmpty)
        #expect(recording.state.distance == .zero)
        try run(recording, from: 1, at: 1, count: 3)
        #expect(recording.state.route.count == 3)
        try recording.end(on: date(4))
        expectMatchingDistances(recording)
    }

    @Test("A location timestamped before the start does not filter out the first location after it")
    func locationBeforeStartDoesNotFilterNextLocation() throws {
        let recording = try makeRecording()
        try recording.process(location(steps: 0, at: -0.3, speed: 3))
        #expect(try recording.process(location(steps: 0.1, at: 0.1, speed: 3)).sample != nil)
        try run(recording, from: 1, at: 1, count: 2)
        try recording.end(on: date(3))
        expectMatchingDistances(recording)
    }

    @Test("A slow location timestamped before the start does not start an automatic pause")
    func locationBeforeStartDoesNotStartAutomaticPause() throws {
        let recording = try makeRecording(pauseAutomatically: true)
        try recording.process(location(steps: 0, at: -1, speed: 0))
        #expect(recording.state.status == .recording)
        try run(recording, from: 1, at: 6, count: 3)
        try recording.end(on: date(9))
        #expect(recording.pauses.isEmpty)
        expectMatchingDistances(recording)
    }

    @Test("A location timestamped before the start does not drive the live speed")
    func locationBeforeStartDoesNotDriveSpeed() throws {
        let recording = try makeRecording()
        try recording.process(location(steps: 0, at: -1, speed: 3))
        #expect(recording.state.speedMeasurement.converted(to: .metersPerSecond).value == .zero)
        try recording.process(location(steps: 1, at: 1, speed: 2))
        #expect(recording.state.speedMeasurement.converted(to: .metersPerSecond).value == 2)
    }

    @Test("A location received before the recording was started does not drive the live speed")
    func locationReceivedWhileIdleDoesNotDriveSpeed() throws {
        let state = try makeState(locationBeforeStart: location(steps: 0, at: -1, speed: 3))
        #expect(state.speedMeasurement.converted(to: .metersPerSecond).value == .zero)
    }

    @Test("A late location timestamped during the interruption of a continued workout does not drive the live speed")
    func lateLocationDuringInterruptionDoesNotDriveSpeed() throws {
        let recording = try makeContinuedRecording(interruptedByUser: true, continueOffset: 20)
        try recording.process(location(steps: 5, at: 19.5, speed: 3))
        #expect(recording.state.speedMeasurement.converted(to: .metersPerSecond).value == .zero)
    }

    @Test("A location timestamped exactly at the start is recorded and counts towards the distance")
    func locationAtStartCounts() throws {
        let recording = try makeRecording()
        #expect(try recording.process(location(steps: 0, at: 0, speed: 3)).sample != nil)
        try run(recording, from: 1, at: 1, count: 2)
        #expect(recording.state.distance > 20)
        let distance = try recording.end(on: date(3))
        expectMatchingDistances(recording)
        expectMatchingProgress(recording, finalDistance: distance, endDate: date(3))
    }

    @Test("The progress used for splits matches the distance when a location before the start was delivered")
    func progressMatchesDistanceWithLocationBeforeStart() throws {
        let recording = try makeRecording()
        try recording.process(location(steps: 0, at: -1, speed: 3))
        try run(recording, from: 1, at: 1, count: 4)
        let distance = try recording.end(on: date(5))
        #expect(distance > 30)
        expectMatchingDistances(recording)
        expectMatchingProgress(recording, finalDistance: distance, endDate: date(5))
    }

    @Test(
        "The progress used for splits matches the distance in a randomized recording with locations before the start",
        arguments: [1, 7, 42, 1_234, 98_765, 2_718_281] as [UInt64]
    )
    func randomizedRecordingWithLocationsBeforeStart(seed: UInt64) throws {
        let recording = try makeRecording(pauseAutomatically: true)
        let endOffset = try simulateRandomRecording(recording, locationsFrom: -2, tapsFrom: 0, seed: seed)
        let distance = try recording.end(on: date(endOffset))
        #expect(!recording.route.isEmpty)
        expectMatchingDistances(recording)
        expectMatchingProgress(recording, finalDistance: distance, endDate: date(endOffset))
    }

    @Test("A late location timestamped during the interruption of a continued or recovered workout is ignored", arguments: [true, false])
    func lateLocationDuringInterruptionIsIgnored(interruptedByUser: Bool) throws {
        let recording = try makeContinuedRecording(interruptedByUser: interruptedByUser, continueOffset: 20)
        #expect(try recording.process(location(steps: 5, at: 19.5, speed: 3)).sample == nil)
        #expect(recording.state.route.count == 5)
        try run(recording, from: 6, at: 21, count: 3)
        #expect(recording.state.route.count == 8)
        try recording.end(on: date(24))
        expectMatchingDistances(recording)
    }

    @Test(
        "A location timestamped exactly at the continue date of a continued or recovered workout is recorded like any other",
        arguments: [true, false]
    )
    func locationAtContinueDateIsRecorded(interruptedByUser: Bool) throws {
        let recording = try makeContinuedRecording(interruptedByUser: interruptedByUser, continueOffset: 20)
        #expect(try recording.process(location(steps: 5, at: 20, speed: 3)).sample != nil)
        try run(recording, from: 6, at: 21, count: 3)
        try recording.end(on: date(24))
        expectMatchingDistances(recording)
    }

    @Test(
        "The live distance matches the stored statistics in a randomized recording of a continued or recovered workout",
        arguments: [true, false], [1, 7, 42, 1_234, 98_765, 2_718_281] as [UInt64]
    )
    func randomizedContinuedRecording(interruptedByUser: Bool, seed: UInt64) throws {
        let recording = try makeContinuedRecording(pauseAutomatically: true, interruptedByUser: interruptedByUser, continueOffset: 20)
        let endOffset = try simulateRandomRecording(recording, locationsFrom: 18, tapsFrom: 20, seed: seed)
        try recording.end(on: date(endOffset))
        expectMatchingDistances(recording)
    }

    /// The stored distance of an edited or imported workout may differ from its route, but the splits follow the route, so the live
    /// distance has to as well.
    @Test("A continued workout starts from the distance of its route", arguments: [true, false])
    func continuedDistanceFollowsRoute(interruptedByUser: Bool) throws {
        let recording = try makeContinuedRecording(interruptedByUser: interruptedByUser, continueOffset: 20, storedDistance: 1_000)
        expectDistance(recording.state.distance, distance(alongSteps: 0, 1) + distance(alongSteps: 3, 4))
        try run(recording, from: 5, at: 21, count: 3)
        expectMatchingDistances(recording)
    }
}
