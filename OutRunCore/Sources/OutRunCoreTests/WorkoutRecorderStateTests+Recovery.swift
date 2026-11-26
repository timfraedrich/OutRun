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

    /// Starts recording a workout as returned by recovering it on `recoveryOffset` after the recording process was terminated: a route of
    /// one step per second, interrupted from 1.5 s to 2.5 s by a pause, a `storedDistance` that may be outdated and the pause that was
    /// running when terminated.
    /// - parameter routeSteps: The number of steps of the route, which by default leaves one step on each side of the pause.
    func makeRecoveredRecording(
        pauseAutomatically: Bool = false,
        distanceUnit: UnitLength? = nil,
        runningPause: RunningPause,
        recoveryOffset: TimeInterval,
        storedDistance: Double = .zero,
        routeSteps: Int = 4
    ) throws -> DistanceRecording {
        let route = (0...routeSteps).map { RawWorkoutRouteDataSample(from: location(steps: Double($0), at: Double($0), speed: 3)) }
        let workout = RawWorkout(
            id: .init(),
            type: .running,
            distance: storedDistance,
            startDate: startDate,
            endDate: nil,
            energy: nil,
            repetitions: nil,
            isRace: false,
            name: nil,
            comment: nil,
            creationDate: startDate,
            lastEditDate: date(Double(routeSteps)),
            source: .native,
            route: route,
            pauses: [RawWorkoutPause(startDate: date(1.5), endDate: date(2.5), userInitiated: true)]
        )
        let state = WorkoutRecorderState(
            user: makeUser(pauseAutomatically: pauseAutomatically, distanceUnit: distanceUnit),
            latestWorkoutType: .running
        )
        try state.signalSuccessfulInitialization()
        try state.startOrContinue(workout, on: date(recoveryOffset), runningPause: runningPause)
        return DistanceRecording(
            state: state,
            startDate: startDate,
            continuedWorkout: workout,
            recordingStartDate: date(recoveryOffset),
            runningPauseStart: runningPause.startDate
        )
    }

    func expectPause(
        _ pause: RawWorkoutPause?,
        from startDate: Date,
        to endDate: Date,
        userInitiated: Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(pause?.startDate == startDate, sourceLocation: sourceLocation)
        #expect(pause?.endDate == endDate, sourceLocation: sourceLocation)
        #expect(pause?.userInitiated == userInitiated, sourceLocation: sourceLocation)
    }

    @Test("The running pause follows manual and automatic pauses")
    func runningPauseFollowsPauseState() throws {
        let state = try makeState(pauseAutomatically: true)
        #expect(state.runningPause == nil)
        try run(state, from: 0, at: 1, count: 3)
        _ = try state.processLocation(location(steps: 3, at: 4, speed: 0), with: nil)
        #expect(state.runningPause == RunningPause(startDate: date(4), userInitiated: false))
        _ = try state.pause(on: date(6))
        #expect(state.runningPause == RunningPause(startDate: date(6), userInitiated: true))
        _ = try state.resume(on: date(10))
        #expect(state.runningPause == RunningPause(startDate: date(10), userInitiated: false))
        _ = try state.processLocation(location(steps: 4, at: 11, speed: 3), with: nil)
        #expect(state.runningPause == nil)
        _ = try state.pause(on: date(12))
        #expect(state.runningPause == RunningPause(startDate: date(12), userInitiated: true))
        _ = try state.end(on: date(13))
        #expect(state.runningPause == nil)
    }

    @Test("A workout recovered with a running manual pause stays manually paused until resumed")
    func recoveryWithRunningManualPause() throws {
        let recording = try makeRecoveredRecording(runningPause: .init(startDate: date(3.5), userInitiated: true), recoveryOffset: 20)
        #expect(recording.state.status == .paused(manual: true))
        #expect(recording.state.runningPause == RunningPause(startDate: date(3.5), userInitiated: true))
        #expect(recording.state.activeDuration.timeInterval(for: date(30)) == 2.5)
        let distanceBeforeResume = recording.state.distance
        try run(recording, from: 5, at: 21, count: 3)
        #expect(recording.state.status == .paused(manual: true))
        #expect(recording.state.distance == distanceBeforeResume)
        try recording.resume(on: date(25))
        #expect(recording.state.status == .recording)
        expectPause(recording.pauses.last, from: date(3.5), to: date(25), userInitiated: true)
        #expect(recording.state.activeDuration.timeInterval(for: date(35)) == 12.5)
        try run(recording, from: 8, at: 26, count: 3)
        try recording.end(on: date(29))
        expectMatchingDistances(recording)
    }

    @Test("A workout recovered with a running automatic pause stays automatically paused until a fast location ends it")
    func recoveryWithRunningAutomaticPause() throws {
        let recording = try makeRecoveredRecording(
            pauseAutomatically: true,
            runningPause: .init(startDate: date(3.5), userInitiated: false),
            recoveryOffset: 20
        )
        #expect(recording.state.status == .paused(manual: false))
        #expect(recording.state.runningPause == RunningPause(startDate: date(3.5), userInitiated: false))
        #expect(try recording.process(location(steps: 5, at: 21, speed: 0)).pause == nil)
        #expect(recording.state.status == .paused(manual: false))
        let pause = try recording.process(location(steps: 6, at: 22, speed: 3)).pause
        #expect(recording.state.status == .recording)
        expectPause(pause, from: date(3.5), to: date(22), userInitiated: false)
        #expect(recording.state.activeDuration.timeInterval(for: date(30)) == 10.5)
        try run(recording, from: 7, at: 23, count: 3)
        try recording.end(on: date(26))
        expectMatchingDistances(recording)
    }

    @Test(
        "A short running automatic pause of a recovered workout is discarded and adds back the steps after its start, including the step across the restart",
        arguments: [3.5, 4]
    )
    func shortRecoveredAutomaticPauseIsDiscarded(pauseStartOffset: TimeInterval) throws {
        let recording = try makeRecoveredRecording(
            pauseAutomatically: true,
            runningPause: .init(startDate: date(pauseStartOffset), userInitiated: false),
            recoveryOffset: 4.5
        )
        let distanceBeforePause = pauseStartOffset < 4 ? distance(alongSteps: 0, 1) : distance(alongSteps: 0, 1) + distance(alongSteps: 3, 4)
        expectDistance(recording.state.distance, distanceBeforePause)
        #expect(try recording.process(location(steps: 5, at: 6, speed: 3)).pause == nil)
        #expect(recording.state.status == .recording)
        expectDistance(recording.state.distance, distance(alongSteps: 0, 1) + distance(alongSteps: 3, 4, 5))
        #expect(recording.state.activeDuration.timeInterval(for: date(10)) == 9)
        try run(recording, from: 6, at: 7, count: 3)
        try recording.end(on: date(10))
        expectMatchingDistances(recording)
    }

    @Test("A short running automatic pause of a recovered workout ended with the recording is discarded and adds back its steps")
    func shortRecoveredAutomaticPauseDiscardedOnEnd() throws {
        let recording = try makeRecoveredRecording(
            pauseAutomatically: true,
            runningPause: .init(startDate: date(3.5), userInitiated: false),
            recoveryOffset: 4.5
        )
        try recording.process(location(steps: 5, at: 5, speed: 0))
        let distance = try recording.end(on: date(6))
        expectDistance(distance, self.distance(alongSteps: 0, 1) + self.distance(alongSteps: 3, 4, 5))
        #expect(recording.pauses.count == 1)
        expectMatchingDistances(recording)
    }

    @Test("The first location after restoring a workout is filtered against its last stored route sample")
    func firstLocationAfterRestoreIsFiltered() throws {
        let recording = try makeRecoveredRecording(runningPause: .init(startDate: date(4), userInitiated: true), recoveryOffset: 4.5)
        #expect(try recording.process(location(steps: 4, at: 4.8, speed: 0)).sample == nil)
        #expect(try recording.process(location(steps: 5, at: 5.5, speed: 0)).sample != nil)
    }

    @Test("A running automatic pause of a recovered workout ends at the next location if automatic pauses are disabled")
    func recoveredAutomaticPauseEndsWhenDisabled() throws {
        let recording = try makeRecoveredRecording(runningPause: .init(startDate: date(4), userInitiated: false), recoveryOffset: 20)
        #expect(recording.state.status == .paused(manual: false))
        let pause = try recording.process(location(steps: 5, at: 21, speed: 0)).pause
        #expect(recording.state.status == .recording)
        expectPause(pause, from: date(4), to: date(21), userInitiated: false)
        try run(recording, from: 6, at: 22, count: 3)
        try recording.end(on: date(25))
        expectMatchingDistances(recording)
    }

    @Test("A manual pause during a running automatic pause of a recovered workout supersedes it")
    func manualPauseSupersedesRecoveredAutomaticPause() throws {
        let recording = try makeRecoveredRecording(
            pauseAutomatically: true,
            runningPause: .init(startDate: date(3.5), userInitiated: false),
            recoveryOffset: 20
        )
        try recording.pause(on: date(25))
        #expect(recording.state.status == .paused(manual: true))
        expectPause(recording.pauses.last, from: date(3.5), to: date(25), userInitiated: false)
        #expect(recording.state.runningPause == RunningPause(startDate: date(25), userInitiated: true))
        try recording.resume(on: date(30))
        try run(recording, from: 5, at: 31, count: 3)
        try recording.end(on: date(34))
        expectMatchingDistances(recording)
    }

    @Test(
        "The distance of a recovered workout is recalculated from its route and pauses instead of using the stored distance",
        arguments: [true, false]
    )
    func recoveredDistanceIsRecalculated(userInitiated: Bool) throws {
        let recording = try makeRecoveredRecording(
            runningPause: .init(startDate: date(3.5), userInitiated: userInitiated),
            recoveryOffset: 20,
            storedDistance: 1_000
        )
        expectDistance(recording.state.distance, distance(alongSteps: 0, 1))
        expectMatchingDistances(recording)
    }

    @Test(
        "The live distance matches the stored statistics in a randomized recording of a recovered workout",
        arguments: [true, false], [1, 7, 42, 1_234, 98_765, 2_718_281] as [UInt64]
    )
    func randomizedRecoveredRecording(userInitiated: Bool, seed: UInt64) throws {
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
        let distance = try recording.end(on: date(endOffset))
        expectMatchingDistances(recording)
        expectMatchingProgress(recording, finalDistance: distance, endDate: date(endOffset))
    }
}
