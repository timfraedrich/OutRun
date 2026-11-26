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

    func expectMatchingSplits(_ recording: DistanceRecording, splitDistance: Double, sourceLocation: SourceLocation = #_sourceLocation) {
        let splits = recording.events.compactMap(\.split)
        expectMatchingSplits(splits, recording.expectedSplits(splitDistance: splitDistance), sourceLocation: sourceLocation)
    }

    func expectMatchingSplits(
        _ splits: [(distance: Double, duration: TimeInterval)],
        _ expectedSplits: [WorkoutSplit],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(
            splits.count == expectedSplits.count,
            "\(splits.count) splits instead of \(expectedSplits.count)",
            sourceLocation: sourceLocation
        )
        let mismatches = zip(splits, expectedSplits).compactMap { split, expectedSplit -> String? in
            let expectedDistance = Double(expectedSplit.number) * expectedSplit.distance
            guard !isClose(split.distance, expectedDistance) || !isClose(split.duration, expectedSplit.activeDuration) else { return nil }
            return "split at \(split.distance) m in \(split.duration) s instead of at \(expectedDistance) m "
                + "in \(expectedSplit.activeDuration) s"
        }
        #expect(
            mismatches.isEmpty,
            "\(mismatches.count) mismatches: \(mismatches.prefix(5).joined(separator: "; "))",
            sourceLocation: sourceLocation
        )
    }

    @Test(
        "Splits match the stored data in a randomized recording",
        arguments: [1, 7, 42, 1_234, 98_765, 2_718_281] as [UInt64]
    )
    func randomizedRecordingSplits(seed: UInt64) throws {
        let recording = try makeRecording(pauseAutomatically: true, distanceUnit: .kilometers)
        recording.checksDistanceOfEveryLocation = false
        let endOffset = try simulateRandomRecording(recording, locationsFrom: 0, tapsFrom: 0, durations: 6_000...9_000, seed: seed)
        #expect(recording.state.distance > 3_000)
        expectMatchingSplits(recording, splitDistance: 1_000)
        try recording.end(on: date(endOffset))
        expectMatchingDistances(recording)
    }

    /// The restored route of 140 steps reaches about 1.5 km.
    @Test(
        "Splits match the stored data in a randomized recovered recording",
        arguments: [true, false], [1, 7, 42, 1_234, 98_765, 2_718_281] as [UInt64]
    )
    func randomizedRecoveredRecordingSplits(userInitiated: Bool, seed: UInt64) throws {
        let recording = try makeRecoveredRecording(
            pauseAutomatically: true,
            distanceUnit: .kilometers,
            runningPause: .init(startDate: date(140.5), userInitiated: userInitiated),
            recoveryOffset: 160,
            routeSteps: 140
        )
        recording.checksDistanceOfEveryLocation = false
        let endOffset = try simulateRandomRecording(
            recording,
            locationsFrom: 158,
            tapsFrom: 160,
            startingManuallyPaused: userInitiated,
            durations: 6_000...9_000,
            seed: seed
        )
        #expect(recording.state.distance > 4_500)
        expectMatchingSplits(recording, splitDistance: 1_000)
        try recording.end(on: date(endOffset))
        expectMatchingDistances(recording)
    }

    /// The stored 1.5 km are not on the route of two counted steps. Continued at 20 s from 4 s active, the walk adds route distance at
    /// 10 m per second from 21 s.
    @Test("A continued workout counts splits from its route, not its stored distance")
    func continuedSplitsFollowRoute() throws {
        let recording = try makeContinuedRecording(
            distanceUnit: .kilometers,
            interruptedByUser: true,
            continueOffset: 20,
            storedDistance: 1_500
        )
        let routeDistance = distance(alongSteps: 0, 1) + distance(alongSteps: 3, 4)
        let events = try walk(recording, from: 100, at: 21, count: 110)
        #expect(recording.state.distance > 2_000)
        expectEvents(events, [.splitCompleted(at: 1000, duration: 5 + (1000 - routeDistance) / 10)])
        expectMatchingSplits(recording, splitDistance: 1000)
    }

    /// On the restored route of one step per second, 1 km takes one second per step plus 1 s, as the pause of 1 s interrupts the 2 s of
    /// the steps around it. After the restored pause ends at 211 s, the walk continues from 139.5 s active and crosses 2 km.
    @Test("A recovered recording completes its split in progress from stored data", arguments: [true, false])
    func recoveredSplitInProgress(userInitiated: Bool) throws {
        let recording = try makeRecoveredRecording(
            pauseAutomatically: true,
            distanceUnit: .kilometers,
            runningPause: .init(startDate: date(140.5), userInitiated: userInitiated),
            recoveryOffset: 200,
            routeSteps: 140
        )
        let restoredDistance = distance(alongSteps: 0, 1) + distance(alongSteps: 3, 140)
        expectDistance(recording.state.distance, restoredDistance)
        if userInitiated { try recording.resume(on: date(211)) }
        try walk(recording, from: 1550, at: 211, count: 60)
        let activeDurationAtFirstBoundary = 1 + 1000 / distance(alongSteps: 0, 1)
        let activeDurationAtSecondBoundary = 139.5 + (2000 - restoredDistance) / 10
        expectEvents(recording.events, [
            .resumed(at: date(211)),
            .splitCompleted(at: 2000, duration: activeDurationAtSecondBoundary - activeDurationAtFirstBoundary),
        ])
        expectMatchingDistances(recording)
    }
}
