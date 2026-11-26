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

    /// Drives a ``WorkoutRecorderState`` and keeps the samples and pauses it returns, as they are persisted, to compare its live and final
    /// distance with ``Calculation/calculateDistance(from:and:)``. A running pause is included as if it ended at the latest location.
    /// The events returned are kept, to compare the paused state changes among them with one event per change of the paused state, tracked
    /// from the statuses observed, the locations confirming an automatic pause and the taps, and the completed splits among them with
    /// ``Calculation/calculateSplits(from:splitDistance:)``.
    @BackgroundActor
    final class DistanceRecording {

        let state: WorkoutRecorderState
        private let startDate: Date
        /// The distance of the route and pauses the state started with, below which no split is announced again.
        private var initialDistance: Double = .zero
        private(set) var route: [RawWorkoutRouteDataSample] = []
        private(set) var pauses: [RawWorkoutPause] = []
        private(set) var mismatches: [String] = []
        private(set) var events: [WorkoutRecorderEvent] = []
        private(set) var expectedEvents: [WorkoutRecorderEvent] = []
        /// Whether the live distance is checked after every location instead of only at the start and end, which takes quadratic time.
        var checksDistanceOfEveryLocation = true
        /// Whether a manual pause or a confirmed automatic pause is running.
        private var isPaused: Bool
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
            self.isPaused = state.status.isPaused
            initialDistance = expectedDistance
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

        /// The completed splits of the route and pauses ending above the distance the state started with. A running pause is included as
        /// open-ended, as the steps after its start are not counted until it gets discarded.
        func expectedSplits(splitDistance: Double) -> [WorkoutSplit] {
            var pauses: [any WorkoutPauseProtocol] = pauses
            if let runningPauseStart {
                pauses.append(RawWorkoutPause(startDate: runningPauseStart, endDate: .distantFuture, userInitiated: false))
            }
            let progress = Calculation.calculateProgress(from: route, pauses: pauses, startDate: startDate, endDate: nil)
            return Calculation.calculateSplits(from: progress, splitDistance: splitDistance).filter { split in
                split.isComplete && Double(split.number) * splitDistance > initialDistance
            }
        }

        @discardableResult
        func process(
            _ location: CLLocation
        ) throws -> (sample: RawWorkoutRouteDataSample?, pause: RawWorkoutPause?, events: [WorkoutRecorderEvent]) {
            let previousStatus = state.status
            let result = try state.processLocation(location, with: nil)
            if let sample = result.sample { route.append(sample) }
            if let pause = result.pause { pauses.append(pause) }
            latestTimestamp = max(latestTimestamp, location.timestamp)
            if previousStatus == .paused(manual: false), let runningPauseStart, runningPauseStart.distance(to: location.timestamp) >= 5 {
                changePausedState(to: true, on: runningPauseStart)
            }
            if previousStatus == .recording, state.status == .paused(manual: false) {
                let pauseStart = max(location.timestamp, lastPauseStateChangeDate)
                runningPauseStart = pauseStart
                lastPauseStateChangeDate = pauseStart
            } else if previousStatus == .paused(manual: false), state.status == .recording {
                runningPauseStart = nil
                lastPauseStateChangeDate = max(location.timestamp, lastPauseStateChangeDate)
                changePausedState(to: false, on: lastPauseStateChangeDate)
            }
            events += result.events
            guard checksDistanceOfEveryLocation else { return result }
            check(state.distance, against: expectedDistance, at: "location at \(offset(of: location.timestamp)) s")
            return result
        }

        func pause(on date: Date) throws {
            let pauseStart = max(date, lastPauseStateChangeDate)
            let result = try state.pause(on: date)
            if let pause = result.pause { pauses.append(pause) }
            events += result.events
            changePausedState(to: true, on: pauseStart)
            runningPauseStart = pauseStart
            lastPauseStateChangeDate = pauseStart
        }

        func resume(on date: Date) throws {
            let resumeDate = max(date, lastPauseStateChangeDate)
            let result = try state.resume(on: date)
            if let pause = result.pause { pauses.append(pause) }
            events += result.events
            runningPauseStart = state.status == .paused(manual: false) ? resumeDate : nil
            lastPauseStateChangeDate = resumeDate
            if state.status == .recording { changePausedState(to: false, on: resumeDate) }
        }

        @discardableResult
        func end(on date: Date) throws -> Double {
            let result = try state.end(on: date)
            if let pause = result.pause { pauses.append(pause) }
            runningPauseStart = nil
            check(result.distance, against: expectedDistance, at: "end at \(offset(of: date)) s")
            return result.distance
        }

        private func changePausedState(to isPaused: Bool, on date: Date) {
            guard isPaused != self.isPaused else { return }
            self.isPaused = isPaused
            expectedEvents.append(isPaused ? .paused(since: date) : .resumed(at: date))
        }

        private func check(_ distance: Double, against expectedDistance: Double, at moment: String) {
            guard abs(distance - expectedDistance) > 1e-6 * max(1, abs(expectedDistance)) else { return }
            mismatches.append("\(distance) m instead of \(expectedDistance) m after \(moment)")
        }

        private func offset(of date: Date) -> TimeInterval {
            startDate.distance(to: date)
        }
    }
}
