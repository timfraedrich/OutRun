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

@Suite("Workout Recorder State Tests")
@BackgroundActor
struct WorkoutRecorderStateTests {

    private let startDate = Date(timeIntervalSinceReferenceDate: 0)
    /// Roughly 11 meters in latitude.
    private let step: CLLocationDegrees = 0.0001

    private func makeUser(pauseAutomatically: Bool) -> RawUser {
        let preferences = UserPreferences(preferences: [:])
        preferences.pauseAutomatically = pauseAutomatically
        return RawUser(name: "Test", preferences: preferences.preferences, creationDate: startDate)
    }

    private func makeState(
        pauseAutomatically: Bool = false,
        type: WorkoutType = .running,
        locationBeforeStart: CLLocation? = nil
    ) throws -> WorkoutRecorderState {
        let state = WorkoutRecorderState(user: makeUser(pauseAutomatically: pauseAutomatically), latestWorkoutType: type)
        try state.signalSuccessfulInitialization()
        if let locationBeforeStart {
            _ = try state.processLocation(locationBeforeStart, with: nil)
        }
        let workout = RawWorkout(
            id: .init(),
            type: type,
            distance: .zero,
            startDate: startDate,
            endDate: nil,
            energy: nil,
            repetitions: nil,
            isRace: false,
            name: nil,
            comment: nil,
            creationDate: startDate,
            lastEditDate: startDate,
            source: .native
        )
        try state.startOrContinue(workout, on: startDate)
        return state
    }

    private func location(
        steps: Double,
        at offset: TimeInterval,
        speed: CLLocationSpeed = -1,
        accuracy: CLLocationAccuracy = 5
    ) -> CLLocation {
        CLLocation(
            coordinate: .init(latitude: Double(steps) * step, longitude: 0),
            altitude: 0,
            horizontalAccuracy: accuracy,
            verticalAccuracy: 5,
            course: -1,
            speed: speed,
            timestamp: startDate.addingTimeInterval(offset)
        )
    }

    private func date(_ offset: TimeInterval) -> Date {
        startDate.addingTimeInterval(offset)
    }

    /// Feeds one location per second at running speed, starting at the given step and offset.
    @discardableResult
    private func run(
        _ state: WorkoutRecorderState,
        from steps: Int,
        at offset: TimeInterval,
        count: Int
    ) throws -> [RawWorkoutPause] {
        try (0..<count).compactMap { index in
            try state.processLocation(location(steps: Double(steps + index), at: offset + Double(index), speed: 3), with: nil).pause
        }
    }

    private func makeRecording(pauseAutomatically: Bool = false, type: WorkoutType = .running) throws -> DistanceRecording {
        DistanceRecording(state: try makeState(pauseAutomatically: pauseAutomatically, type: type), startDate: startDate)
    }

    /// Starts recording a workout as returned by continuing or recovering it on `continueOffset`: a route with one step on each side
    /// of a pause, followed by the pause inserted from the end of the recording interruption up to `continueOffset`.
    /// - parameter storedDistance: The distance stored with the workout, by default the one calculated from its route and pauses.
    private func makeContinuedRecording(
        pauseAutomatically: Bool = false,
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
        let state = WorkoutRecorderState(user: makeUser(pauseAutomatically: pauseAutomatically), latestWorkoutType: .running)
        try state.signalSuccessfulInitialization()
        try state.startOrContinue(workout, on: date(continueOffset))
        return DistanceRecording(state: state, startDate: startDate, continuedWorkout: workout, recordingStartDate: date(continueOffset))
    }

    /// Starts recording a workout as returned by recovering it on `recoveryOffset` after the recording process was terminated: a route
    /// with one step on each side of a pause, a `storedDistance` that may be outdated and the pause that was running when terminated.
    private func makeRecoveredRecording(
        pauseAutomatically: Bool = false,
        runningPause: RunningPause,
        recoveryOffset: TimeInterval,
        storedDistance: Double = .zero
    ) throws -> DistanceRecording {
        let route = (0...4).map { RawWorkoutRouteDataSample(from: location(steps: Double($0), at: Double($0), speed: 3)) }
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
            lastEditDate: date(4),
            source: .native,
            route: route,
            pauses: [RawWorkoutPause(startDate: date(1.5), endDate: date(2.5), userInitiated: true)]
        )
        let state = WorkoutRecorderState(user: makeUser(pauseAutomatically: pauseAutomatically), latestWorkoutType: .running)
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

    /// Feeds moving and standing locations with delayed delivery and manual pause taps.
    /// - returns: The offset to end the recording on.
    private func simulateRandomRecording(
        _ recording: DistanceRecording,
        locationsFrom firstOffset: TimeInterval,
        tapsFrom tapOffset: TimeInterval,
        startingManuallyPaused: Bool = false,
        seed: UInt64
    ) throws -> TimeInterval {
        var generator = SeededGenerator(seed: seed)
        let endOfLocations = firstOffset + TimeInterval(Int.random(in: 60...300, using: &generator))
        var offset = firstOffset
        var deliveryOffset = firstOffset
        var position: Double = 0
        var isStanding = true
        var modeEndOffset = firstOffset
        var isManuallyPaused = startingManuallyPaused
        var nextTapOffset = tapOffset + Double.random(in: 2...30, using: &generator)

        func tap(upTo limit: TimeInterval) throws {
            while nextTapOffset <= limit {
                if isManuallyPaused {
                    try recording.resume(on: date(nextTapOffset))
                } else {
                    try recording.pause(on: date(nextTapOffset))
                }
                isManuallyPaused.toggle()
                nextTapOffset += Double.random(in: 1...40, using: &generator)
            }
        }

        while offset < endOfLocations {
            let interval = Double.random(in: 0.3...2, using: &generator)
            offset += interval
            if offset >= modeEndOffset {
                isStanding.toggle()
                modeEndOffset = offset + (isStanding ? Double.random(in: 1...15, using: &generator) : Double.random(in: 3...40, using: &generator))
            }
            var speed = isStanding ? Double.random(in: 0...0.8, using: &generator) : Double.random(in: 2...4, using: &generator)
            position += isStanding ? Double.random(in: -0.02...0.02, using: &generator) : speed * interval / 11.1
            if Int.random(in: 0..<20, using: &generator) == 0 { speed = -1 }
            let accuracy: CLLocationAccuracy = Int.random(in: 0..<20, using: &generator) == 0 ? 165 : 5
            deliveryOffset = max(deliveryOffset, offset + Double.random(in: 0...1.5, using: &generator))
            try tap(upTo: deliveryOffset)
            try recording.process(location(steps: position, at: offset, speed: speed, accuracy: accuracy))
        }
        let endOffset = deliveryOffset + Double.random(in: 0...3, using: &generator)
        try tap(upTo: endOffset)
        return endOffset
    }

    private func expectMatchingProgress(
        _ recording: DistanceRecording,
        finalDistance: Double,
        endDate: Date,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let progress = Calculation.calculateProgress(from: recording.route, pauses: recording.pauses, startDate: startDate, endDate: endDate)
        let progressDistance = progress.last?.distance ?? .zero
        #expect(
            abs(progressDistance - finalDistance) <= 1e-6 * max(1, finalDistance),
            "Progress distance \(progressDistance) m instead of \(finalDistance) m",
            sourceLocation: sourceLocation
        )
    }

    private func run(_ recording: DistanceRecording, from steps: Int, at offset: TimeInterval, count: Int) throws {
        for index in 0..<count {
            try recording.process(location(steps: Double(steps + index), at: offset + Double(index), speed: 3))
        }
    }

    private func distance(alongSteps steps: Double...) -> CLLocationDistance {
        zip(steps, steps.dropFirst()).reduce(0) { $0 + location(steps: $1.0, at: 0).distance(from: location(steps: $1.1, at: 0)) }
    }

    private func expectDistance(_ distance: Double, _ expectedDistance: Double, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(
            abs(distance - expectedDistance) <= 1e-6 * max(1, expectedDistance),
            "\(distance) m instead of \(expectedDistance) m",
            sourceLocation: sourceLocation
        )
    }

    private func expectPause(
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

    private func expectMatchingDistances(_ recording: DistanceRecording, sourceLocation: SourceLocation = #_sourceLocation) {
        let mismatches = recording.mismatches
        #expect(
            mismatches.isEmpty,
            "\(mismatches.count) mismatches: \(mismatches.prefix(5).joined(separator: "; "))",
            sourceLocation: sourceLocation
        )
    }

    /// Drives a ``WorkoutRecorderState`` and keeps the samples and pauses it returns, as they are persisted, to compare its live and final
    /// distance with ``Calculation/calculateDistance(from:and:)``. A running pause is included as if it ended at the latest location.
    @BackgroundActor
    private final class DistanceRecording {

        let state: WorkoutRecorderState
        private let startDate: Date
        private(set) var route: [RawWorkoutRouteDataSample] = []
        private(set) var pauses: [RawWorkoutPause] = []
        private(set) var mismatches: [String] = []
        private var runningPauseStart: Date?
        private var lastPauseStateChangeDate: Date
        private var latestTimestamp: Date

        /// - parameter continuedWorkout: The workout the state was started with by continuing or recovering it on `recordingStartDate`,
        /// whose route and pauses are already persisted, and with the start of the pause that was running when it was terminated.
        init(
            state: WorkoutRecorderState,
            startDate: Date,
            continuedWorkout: RawWorkout? = nil,
            recordingStartDate: Date? = nil,
            runningPauseStart: Date? = nil
        ) {
            self.state = state
            self.startDate = startDate
            self.route = continuedWorkout?.route ?? []
            self.pauses = continuedWorkout?.pauses ?? []
            self.runningPauseStart = runningPauseStart
            self.lastPauseStateChangeDate = recordingStartDate ?? startDate
            self.latestTimestamp = recordingStartDate ?? startDate
            check(state.distance, against: expectedDistance, at: "start")
        }

        var expectedDistance: Double {
            var pauses: [any WorkoutPauseProtocol] = pauses
            if let runningPauseStart {
                let end = max(runningPauseStart, latestTimestamp)
                pauses.append(RawWorkoutPause(startDate: runningPauseStart, endDate: end, userInitiated: false))
            }
            return Calculation.calculateDistance(from: route, and: pauses) ?? .zero
        }

        @discardableResult
        func process(_ location: CLLocation) throws -> (sample: RawWorkoutRouteDataSample?, pause: RawWorkoutPause?) {
            let previousStatus = state.status
            let result = try state.processLocation(location, with: nil)
            if let sample = result.sample { route.append(sample) }
            if let pause = result.pause { pauses.append(pause) }
            latestTimestamp = max(latestTimestamp, location.timestamp)
            if previousStatus == .recording, state.status == .paused(manual: false) {
                let pauseStart = max(location.timestamp, lastPauseStateChangeDate)
                runningPauseStart = pauseStart
                lastPauseStateChangeDate = pauseStart
            } else if previousStatus == .paused(manual: false), state.status == .recording {
                runningPauseStart = nil
                lastPauseStateChangeDate = max(location.timestamp, lastPauseStateChangeDate)
            }
            check(state.distance, against: expectedDistance, at: "location at \(offset(of: location.timestamp)) s")
            return result
        }

        func pause(on date: Date) throws {
            let pauseStart = max(date, lastPauseStateChangeDate)
            if let pause = try state.pause(on: date) { pauses.append(pause) }
            runningPauseStart = pauseStart
            lastPauseStateChangeDate = pauseStart
        }

        func resume(on date: Date) throws {
            let resumeDate = max(date, lastPauseStateChangeDate)
            if let pause = try state.resume(on: date) { pauses.append(pause) }
            runningPauseStart = state.status == .paused(manual: false) ? resumeDate : nil
            lastPauseStateChangeDate = resumeDate
        }

        @discardableResult
        func end(on date: Date) throws -> Double {
            let result = try state.end(on: date)
            if let pause = result.pause { pauses.append(pause) }
            runningPauseStart = nil
            check(result.distance, against: expectedDistance, at: "end at \(offset(of: date)) s")
            return result.distance
        }

        private func check(_ distance: Double, against expectedDistance: Double, at moment: String) {
            guard abs(distance - expectedDistance) > 1e-6 * max(1, abs(expectedDistance)) else { return }
            mismatches.append("\(distance) m instead of \(expectedDistance) m after \(moment)")
        }

        private func offset(of date: Date) -> TimeInterval {
            startDate.distance(to: date)
        }
    }

    @Test("Locations are recorded during a pause without changing the live metrics")
    func locationsAreRecordedDuringPause() throws {
        let state = try makeState()
        #expect(try state.processLocation(location(steps: 0, at: 1), with: nil).sample != nil)
        #expect(try state.processLocation(location(steps: 1, at: 3), with: nil).sample != nil)
        let distanceBeforePause = state.distance
        #expect(distanceBeforePause > 10)

        _ = try state.pause(on: startDate.addingTimeInterval(4))
        #expect(try state.processLocation(location(steps: 1, at: 15), with: nil).sample != nil)
        #expect(try state.processLocation(location(steps: 1, at: 27), with: nil).sample != nil)
        #expect(try state.processLocation(location(steps: 2, at: 29), with: nil).sample != nil)
        #expect(state.distance == distanceBeforePause)

        _ = try state.resume(on: startDate.addingTimeInterval(30))
        #expect(try state.processLocation(location(steps: 3, at: 32), with: nil).sample != nil)
        #expect(state.distance == distanceBeforePause)
        #expect(try state.processLocation(location(steps: 4, at: 34), with: nil).sample != nil)
        #expect(state.distance > distanceBeforePause + 10)
        #expect(state.route.count == 7)
    }

    @Test("Locations recorded during a pause are filtered by time and distance")
    func locationsDuringPauseAreFiltered() throws {
        let state = try makeState()
        #expect(try state.processLocation(location(steps: 0, at: 1), with: nil).sample != nil)
        _ = try state.pause(on: startDate.addingTimeInterval(2))
        #expect(try state.processLocation(location(steps: 0, at: 5), with: nil).sample == nil)
        #expect(try state.processLocation(location(steps: 0, at: 12), with: nil).sample != nil)
    }

    @Test("Locations with invalid accuracy are rejected")
    func invalidAccuracyIsRejected() throws {
        let state = try makeState()
        #expect(try state.processLocation(location(steps: 0, at: 1, accuracy: -1), with: nil).sample == nil)
        #expect(state.route.isEmpty)
    }

    @Test("Relative altitude is applied on top of the altitude of the first sample")
    func relativeAltitudeIsRefined() throws {
        let state = try makeState()
        let altitude = { (value: Double) in AltitudeService.AltitudeSample(isAbsolute: false, timestamp: .now, altitude: value) }
        let first = try state.processLocation(location(steps: 0, at: 1), with: altitude(2)).sample
        let second = try state.processLocation(location(steps: 1, at: 2), with: altitude(5)).sample
        #expect(first?.altitude == 0)
        #expect(second?.altitude == 3)
    }

    @Test("Ending during a manual pause returns the running pause")
    func endReturnsRunningManualPause() throws {
        let state = try makeState()
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.pause(on: date(3))
        let pause = try state.end(on: date(20)).pause
        #expect(pause?.startDate == date(3))
        #expect(pause?.endDate == date(20))
        #expect(pause?.userInitiated == true)
        #expect(state.status == .idle)
    }

    @Test("Ending during an automatic pause returns the running pause")
    func endReturnsRunningAutomaticPause() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        let pause = try state.end(on: date(20)).pause
        #expect(pause?.startDate == date(3))
        #expect(pause?.endDate == date(20))
        #expect(pause?.userInitiated == false)
    }

    @Test("Slow locations are recorded during a manual pause and continue as an automatic pause after it")
    func automaticPauseDuringManualPause() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.pause(on: date(3))
        let result = try state.processLocation(location(steps: 3, at: 4, speed: 0), with: nil)
        #expect(result.sample != nil)
        #expect(result.pause == nil)
        #expect(state.status == .paused(manual: true))

        let manualPause = try state.resume(on: date(10))
        #expect(manualPause?.startDate == date(3))
        #expect(manualPause?.userInitiated == true)
        #expect(state.status == .paused(manual: false))

        let automaticPause = try state.processLocation(location(steps: 4, at: 20, speed: 3), with: nil).pause
        #expect(state.status == .recording)
        #expect(automaticPause?.startDate == date(10))
        #expect(automaticPause?.endDate == date(20))
        #expect(automaticPause?.userInitiated == false)
    }

    @Test("A discarded short automatic pause counts towards the active duration")
    func shortAutomaticPauseCountsAsActive() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 0, count: 3)
        _ = try state.processLocation(location(steps: 3, at: 3, speed: 0), with: nil)
        let pause = try state.processLocation(location(steps: 4, at: 5, speed: 3), with: nil).pause
        #expect(pause == nil)
        #expect(state.activeDuration.timeInterval(for: date(10)) == 10)
    }

    @Test("An automatic pause detected from a delayed location does not start before a manual resume")
    func delayedLocationDoesNotStartPauseBeforeResume() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.pause(on: date(3))
        _ = try state.resume(on: date(10))
        _ = try state.processLocation(location(steps: 2, at: 9.5, speed: 0), with: nil)
        #expect(state.status == .paused(manual: false))
        #expect(state.activeDuration.timeInterval(for: date(20)) == 3)
        let pause = try state.end(on: date(20)).pause
        #expect(pause?.startDate == date(10))
    }

    @Test("An automatic pause ended by a delayed location does not end before the manual resume it continued from")
    func delayedLocationDoesNotEndPauseBeforeResume() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        _ = try state.pause(on: date(5))
        _ = try state.resume(on: date(20))
        #expect(state.status == .paused(manual: false))
        #expect(try state.processLocation(location(steps: 3, at: 19, speed: 3), with: nil).pause == nil)
        #expect(state.status == .recording)
        #expect(state.activeDuration.timeInterval(for: date(30)) == 13)
        _ = try state.processLocation(location(steps: 3, at: 19.5, speed: 0), with: nil)
        #expect(state.status == .paused(manual: false))
        #expect(state.activeDuration.timeInterval(for: date(30)) == 3)
        let pause = try state.end(on: date(30)).pause
        #expect(pause?.startDate == date(20))
    }

    @Test("A manual resume dated before the start of its pause ends it without duration")
    func manualResumeBeforePauseStart() throws {
        let state = try makeState()
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.pause(on: date(10))
        let pause = try state.resume(on: date(8))
        #expect(pause?.startDate == date(10))
        #expect(pause?.endDate == date(10))
        #expect(state.status == .recording)
        #expect(state.activeDuration.timeInterval(for: date(20)) == 20)
    }

    @Test("Recording continues after a GPS outage")
    func recordingContinuesAfterGPSOutage() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 5)
        let distanceBeforeOutage = state.distance
        for offset in stride(from: 6.0, to: 66, by: 1) {
            #expect(try state.processLocation(location(steps: 4, at: offset, accuracy: 165), with: nil).sample == nil)
        }
        #expect(try state.processLocation(location(steps: 30, at: 66, speed: 3), with: nil).sample != nil)
        #expect(state.status == .recording)
        #expect(state.distance > distanceBeforeOutage + 250)
    }

    @Test("An automatic pause started before a GPS outage ends once a valid speed is reported again")
    func automaticPauseEndsAfterGPSOutage() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 3)
        _ = try state.processLocation(location(steps: 3, at: 4, speed: 0.5), with: nil)
        #expect(state.status == .paused(manual: false))
        #expect(try state.processLocation(location(steps: 10, at: 60), with: nil).sample != nil)
        #expect(state.status == .paused(manual: false))
        let pause = try state.processLocation(location(steps: 11, at: 61, speed: 3), with: nil).pause
        #expect(state.status == .recording)
        #expect(pause?.startDate == date(4))
        #expect(pause?.endDate == date(61))
        let distanceAfterResume = state.distance
        try run(state, from: 12, at: 62, count: 3)
        #expect(state.distance > distanceAfterResume + 20)
    }

    @Test("Slow locations do not pause the workout when automatic pauses are disabled")
    func noAutomaticPauseWhenDisabled() throws {
        let state = try makeState(pauseAutomatically: false, locationBeforeStart: location(steps: 0, at: -1, speed: 0))
        #expect(state.status == .recording)
        _ = try state.processLocation(location(steps: 0, at: 1, speed: 0), with: nil)
        #expect(state.status == .recording)
    }

    @Test("Disabling automatic pauses ends a running automatic pause")
    func disablingAutomaticPausesEndsPause() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        #expect(state.status == .paused(manual: false))
        state.update(basedOn: makeUser(pauseAutomatically: false))
        let pause = try state.processLocation(location(steps: 3, at: 10, speed: 0), with: nil).pause
        #expect(state.status == .recording)
        #expect(pause?.startDate == date(3))
        #expect(pause?.endDate == date(10))
    }

    @Test("Switching to a workout type without automatic pauses ends a running automatic pause")
    func switchingToTypeWithoutAutomaticPausesEndsPause() throws {
        let state = try makeState(pauseAutomatically: true)
        try run(state, from: 0, at: 1, count: 2)
        _ = try state.processLocation(location(steps: 2, at: 3, speed: 0), with: nil)
        #expect(state.status == .paused(manual: false))
        state.changeWorkoutType(to: .hiking)
        let pause = try state.processLocation(location(steps: 3, at: 10, speed: 0), with: nil).pause
        #expect(state.status == .recording)
        #expect(pause?.startDate == date(3))
    }

    // MARK: Distance Consistency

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

    // MARK: Recording Start Boundaries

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

    @Test(
        "The distance of a continued workout is recalculated from its route and pauses instead of using the stored distance",
        arguments: [true, false]
    )
    func continuedDistanceIsRecalculated(interruptedByUser: Bool) throws {
        let recording = try makeContinuedRecording(interruptedByUser: interruptedByUser, continueOffset: 20, storedDistance: 1_000)
        expectDistance(recording.state.distance, distance(alongSteps: 0, 1) + distance(alongSteps: 3, 4))
        try run(recording, from: 5, at: 21, count: 3)
        try recording.end(on: date(24))
        expectMatchingDistances(recording)
    }

    // MARK: Recovery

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
