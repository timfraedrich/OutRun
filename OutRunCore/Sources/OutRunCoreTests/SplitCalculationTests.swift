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

@Suite("Split Calculation Tests")
struct SplitCalculationTests {

    private let start = Date(timeIntervalSinceReferenceDate: 0)
    private let latitudeStep = 0.001

    private func date(_ offset: TimeInterval) -> Date {
        start.addingTimeInterval(offset)
    }

    private func sample(_ offset: TimeInterval, step: Double) -> RawWorkoutRouteDataSample {
        RawWorkoutRouteDataSample(
            timestamp: date(offset),
            latitude: step * latitudeStep,
            longitude: 0,
            altitude: 0,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            speed: 0
        )
    }

    private func distance(fromStep startStep: Double, toStep endStep: Double) -> Double {
        let startLocation = CLLocation(latitude: startStep * latitudeStep, longitude: 0)
        let endLocation = CLLocation(latitude: endStep * latitudeStep, longitude: 0)
        return startLocation.distance(from: endLocation)
    }

    private func pause(_ startOffset: TimeInterval, _ endOffset: TimeInterval, userInitiated: Bool = true) -> RawWorkoutPause {
        RawWorkoutPause(startDate: date(startOffset), endDate: date(endOffset), userInitiated: userInitiated)
    }

    private func progress(_ checkpoints: (distance: Double, activeDuration: TimeInterval)...) -> [WorkoutProgress] {
        checkpoints.map { WorkoutProgress(distance: $0.distance, activeDuration: $0.activeDuration) }
    }

    private func isClose(_ value: Double?, _ expected: Double, tolerance: Double = 0.001) -> Bool {
        guard let value else { return false }
        return abs(value - expected) < tolerance
    }

    private func expectProgress(
        _ actual: [WorkoutProgress],
        _ expected: [WorkoutProgress],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(actual.count == expected.count, sourceLocation: sourceLocation)
        for (index, (actualElement, expectedElement)) in zip(actual, expected).enumerated() {
            #expect(
                isClose(actualElement.distance, expectedElement.distance)
                    && isClose(actualElement.activeDuration, expectedElement.activeDuration),
                "Progress \(index): \(actualElement) is not \(expectedElement)",
                sourceLocation: sourceLocation
            )
        }
    }

    private func isClose(_ split: WorkoutSplit?, to expected: WorkoutSplit) -> Bool {
        guard let split else { return false }
        return split.number == expected.number
            && split.isComplete == expected.isComplete
            && isClose(split.distance, expected.distance)
            && isClose(split.activeDuration, expected.activeDuration)
    }

    private func expectSplits(
        _ actual: [WorkoutSplit],
        _ expected: [WorkoutSplit],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(actual.count == expected.count, sourceLocation: sourceLocation)
        for (actualElement, expectedElement) in zip(actual, expected) {
            #expect(
                isClose(actualElement, to: expectedElement),
                "\(actualElement) is not \(expectedElement)",
                sourceLocation: sourceLocation
            )
        }
    }

    private var routeWithPause: [RawWorkoutRouteDataSample] {
        [
            sample(0, step: 0),
            sample(10, step: 1),
            sample(20, step: 2),
            sample(30, step: 5),
            sample(50, step: 8),
            sample(60, step: 9),
        ]
    }

    // MARK: calculateProgress

    @Test("Progress Of Empty Route Is Empty")
    func progressOfEmptyRoute() {
        #expect(Calculation.calculateProgress(from: [], pauses: [pause(10, 20)], startDate: start).isEmpty)
    }

    @Test("Progress Without Pauses Accumulates Distance And Elapsed Time")
    func progressWithoutPauses() {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(20, step: 3), sample(30, step: 4)]
        let result = Calculation.calculateProgress(from: route, pauses: [], startDate: start)
        let first = distance(fromStep: 0, toStep: 1)
        let second = first + distance(fromStep: 1, toStep: 3)
        let third = second + distance(fromStep: 3, toStep: 4)
        expectProgress(result, progress((0, 0), (first, 10), (second, 20), (third, 30)))
    }

    @Test("Progress Is Sorted By Timestamp For Unsorted Route")
    func progressOfUnsortedRoute() {
        let route = [sample(30, step: 4), sample(0, step: 0), sample(20, step: 3), sample(10, step: 1)]
        let result = Calculation.calculateProgress(from: route, pauses: [], startDate: start)
        let first = distance(fromStep: 0, toStep: 1)
        let second = first + distance(fromStep: 1, toStep: 3)
        let third = second + distance(fromStep: 3, toStep: 4)
        expectProgress(result, progress((0, 0), (first, 10), (second, 20), (third, 30)))
    }

    @Test("Distance Is Not Counted During And Across A Pause")
    func progressDistanceExcludesPause() {
        let result = Calculation.calculateProgress(from: routeWithPause, pauses: [pause(15, 45)], startDate: start)
        let beforePause = distance(fromStep: 0, toStep: 1)
        let afterPause = beforePause + distance(fromStep: 8, toStep: 9)
        #expect(result.count == 6)
        #expect(result.map(\.distance).enumerated().allSatisfy { index, value in
            isClose(value, index < 5 ? (index == 0 ? 0 : beforePause) : afterPause)
        })
    }

    @Test("Active Duration Is Frozen During A Pause")
    func progressActiveDurationFrozenDuringPause() {
        let result = Calculation.calculateProgress(from: routeWithPause, pauses: [pause(15, 45)], startDate: start)
        let durations = result.map(\.activeDuration)
        #expect(durations.count == 6)
        for (value, expected) in zip(durations, [0, 10, 15, 15, 20, 30] as [TimeInterval]) {
            #expect(isClose(value, expected), "\(value) is not \(expected)")
        }
    }

    @Test("Multiple Unsorted Pauses Are Subtracted Cumulatively")
    func progressWithMultiplePauses() {
        let route = [
            sample(0, step: 0),
            sample(5, step: 1),
            sample(25, step: 2),
            sample(28, step: 4),
            sample(60, step: 5),
            sample(70, step: 7),
        ]
        let pauses = [pause(30, 45), pause(10, 20, userInitiated: false)]
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start)
        let first = distance(fromStep: 0, toStep: 1)
        let second = first + distance(fromStep: 2, toStep: 4)
        let third = second + distance(fromStep: 5, toStep: 7)
        expectProgress(result, progress((0, 0), (first, 5), (first, 15), (second, 18), (second, 35), (third, 45)))
    }

    @Test("Adjacent And Overlapping Pauses Are Not Subtracted Twice")
    func progressWithAdjacentAndOverlappingPauses() {
        let route = [sample(5, step: 0), sample(30, step: 1), sample(60, step: 2), sample(70, step: 3)]
        let pauses = [
            pause(10, 20, userInitiated: false),
            pause(20, 40),
            pause(35, 50, userInitiated: false),
        ]
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start)
        let afterPause = distance(fromStep: 2, toStep: 3)
        expectProgress(result, progress((0, 5), (0, 10), (0, 20), (afterPause, 30)))
    }

    @Test("Nested Overlapping Pauses Are Not Subtracted Twice")
    func progressWithNestedPauses() {
        let route = [sample(0, step: 0), sample(35, step: 1), sample(50, step: 2)]
        let pauses = [pause(10, 30), pause(20, 40, userInitiated: false), pause(22, 25)]
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start)
        let durations = result.map(\.activeDuration)
        #expect(durations.count == 3)
        for (value, expected) in zip(durations, [0, 10, 20] as [TimeInterval]) {
            #expect(isClose(value, expected), "\(value) is not \(expected)")
        }
    }

    @Test("First Sample After Start Date Has Elapsed Active Time And No Distance")
    func progressWithDelayedFirstSample() {
        let route = [sample(8, step: 0), sample(18, step: 1)]
        let result = Calculation.calculateProgress(from: route, pauses: [], startDate: start)
        expectProgress(result, progress((0, 8), (distance(fromStep: 0, toStep: 1), 18)))
    }

    @Test("Final Progress Distance Matches Total Distance Calculation")
    func progressMatchesDistanceCalculation() {
        let route = [
            sample(40, step: 4),
            sample(0, step: 0),
            sample(10, step: 1.5),
            sample(20, step: 3),
            sample(25, step: 7),
            sample(30, step: 12),
            sample(50, step: 13),
            sample(65, step: 20),
            sample(70, step: 21),
            sample(80, step: 23.5),
        ]
        let pauses = [pause(55, 75, userInitiated: false), pause(22, 33)]
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start)
        let total = Calculation.calculateDistance(from: route, and: pauses)
        #expect(result.count == route.count)
        #expect(isClose(total, result.last?.distance ?? -1))
    }

    // MARK: calculateActiveDuration

    @Test("Active Duration At Distance Of Empty Progress Is Nil")
    func activeDurationOfEmptyProgress() {
        #expect(Calculation.calculateActiveDuration(atDistance: 0, in: []) == nil)
        #expect(Calculation.calculateActiveDuration(atDistance: 100, in: []) == nil)
    }

    @Test("Active Duration At Zero Distance Is Workout Start")
    func activeDurationAtZeroDistance() {
        let checkpoints = progress((0, 5), (100, 25))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 0, in: checkpoints), 0))
    }

    @Test("Active Duration At Checkpoint Distance Is The Checkpoint Duration")
    func activeDurationAtCheckpoint() {
        let checkpoints = progress((0, 5), (100, 25), (300, 65))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 100, in: checkpoints), 25))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 300, in: checkpoints), 65))
    }

    @Test("Active Duration Between Checkpoints Is Interpolated Linearly")
    func activeDurationIsInterpolated() {
        let checkpoints = progress((0, 5), (100, 25), (300, 65))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 50, in: checkpoints), 15))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 250, in: checkpoints), 55))
    }

    @Test("Active Duration Beyond Last Checkpoint Is Nil")
    func activeDurationBeyondProgress() {
        let checkpoints = progress((0, 5), (100, 25), (300, 65))
        #expect(Calculation.calculateActiveDuration(atDistance: 300.01, in: checkpoints) == nil)
    }

    @Test("Active Duration On A Distance Plateau Uses Its Earliest And Latest Checkpoint")
    func activeDurationOnPlateau() {
        let checkpoints = progress((0, 0), (100, 20), (100, 30), (100, 40), (200, 60))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 100, in: checkpoints), 20))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 150, in: checkpoints), 50))
    }

    // MARK: calculateSplit

    private let regularProgress = [
        WorkoutProgress(distance: 0, activeDuration: 0),
        WorkoutProgress(distance: 500, activeDuration: 150),
        WorkoutProgress(distance: 1000, activeDuration: 300),
        WorkoutProgress(distance: 1500, activeDuration: 480),
        WorkoutProgress(distance: 2000, activeDuration: 600),
        WorkoutProgress(distance: 2300, activeDuration: 700),
    ]

    @Test("Completed Split Has Split Distance And Duration Between Its Boundaries")
    func completedSplit() {
        let first = Calculation.calculateSplit(number: 1, splitDistance: 1000, from: regularProgress)
        let second = Calculation.calculateSplit(number: 2, splitDistance: 1000, from: regularProgress)
        let interpolated = Calculation.calculateSplit(number: 3, splitDistance: 700, from: regularProgress)
        #expect(isClose(first, to: .init(number: 1, distance: 1000, activeDuration: 300, isComplete: true)), "\(String(describing: first))")
        #expect(isClose(second, to: .init(number: 2, distance: 1000, activeDuration: 300, isComplete: true)), "\(String(describing: second))")
        #expect(
            isClose(interpolated, to: .init(number: 3, distance: 700, activeDuration: (600 + 100.0 / 3) - (300 + 0.8 * 180), isComplete: true)),
            "\(String(describing: interpolated))"
        )
    }

    @Test("Split Ending At Last Checkpoint Is Complete")
    func splitEndingAtLastCheckpoint() {
        let checkpoints = Array(regularProgress.prefix(5))
        let split = Calculation.calculateSplit(number: 2, splitDistance: 1000, from: checkpoints)
        #expect(isClose(split, to: .init(number: 2, distance: 1000, activeDuration: 300, isComplete: true)), "\(String(describing: split))")
    }

    @Test("Split Not Completed Yet Is Nil")
    func uncompletedSplit() {
        #expect(Calculation.calculateSplit(number: 3, splitDistance: 1000, from: regularProgress) == nil)
        #expect(Calculation.calculateSplit(number: 10, splitDistance: 1000, from: regularProgress) == nil)
    }

    @Test("Split With Invalid Input Is Nil")
    func splitWithInvalidInput() {
        #expect(Calculation.calculateSplit(number: 0, splitDistance: 1000, from: regularProgress) == nil)
        #expect(Calculation.calculateSplit(number: -1, splitDistance: 1000, from: regularProgress) == nil)
        #expect(Calculation.calculateSplit(number: 1, splitDistance: 0, from: regularProgress) == nil)
        #expect(Calculation.calculateSplit(number: 1, splitDistance: -500, from: regularProgress) == nil)
        #expect(Calculation.calculateSplit(number: 1, splitDistance: 1000, from: []) == nil)
    }

    @Test("Mile Split Is Calculated From Progress With Kilometer Spacing")
    func splitAfterUnitChange() {
        let checkpoints = progress((0, 0), (1000, 300), (2000, 620), (3000, 930), (4000, 1260))
        let mile = 1609.344
        let splitStart = 300 + (mile - 1000) / 1000 * 320
        let splitEnd = 930 + (2 * mile - 3000) / 1000 * 330
        let split = Calculation.calculateSplit(number: 2, splitDistance: mile, from: checkpoints)
        #expect(
            isClose(split, to: .init(number: 2, distance: mile, activeDuration: splitEnd - splitStart, isComplete: true)),
            "\(String(describing: split))"
        )
    }

    // MARK: calculateSplits

    @Test("Splits Of Empty Progress Or Invalid Split Distance Are Empty")
    func splitsWithInvalidInput() {
        #expect(Calculation.calculateSplits(from: [], splitDistance: 1000).isEmpty)
        #expect(Calculation.calculateSplits(from: regularProgress, splitDistance: 0).isEmpty)
        #expect(Calculation.calculateSplits(from: regularProgress, splitDistance: -1000).isEmpty)
        #expect(Calculation.calculateSplits(from: progress((0, 0), (0, 10)), splitDistance: 1000).isEmpty)
    }

    @Test("Splits Contain Completed Splits And Trailing Partial Split")
    func splitsWithPartialSplit() {
        let splits = Calculation.calculateSplits(from: regularProgress, splitDistance: 1000)
        expectSplits(splits, [
            .init(number: 1, distance: 1000, activeDuration: 300, isComplete: true),
            .init(number: 2, distance: 1000, activeDuration: 300, isComplete: true),
            .init(number: 3, distance: 300, activeDuration: 100, isComplete: false),
        ])
    }

    @Test("Splits Of Exact Multiple Distance Have No Partial Split")
    func splitsWithoutPartialSplit() {
        let splits = Calculation.calculateSplits(from: Array(regularProgress.prefix(5)), splitDistance: 1000)
        expectSplits(splits, [
            .init(number: 1, distance: 1000, activeDuration: 300, isComplete: true),
            .init(number: 2, distance: 1000, activeDuration: 300, isComplete: true),
        ])
    }

    @Test("Large Jump Between Checkpoints Yields Every Crossed Split")
    func splitsAcrossLargeJump() {
        let checkpoints = progress((0, 0), (500, 100), (3500, 700), (3700, 760))
        let splits = Calculation.calculateSplits(from: checkpoints, splitDistance: 1000)
        expectSplits(splits, [
            .init(number: 1, distance: 1000, activeDuration: 200, isComplete: true),
            .init(number: 2, distance: 1000, activeDuration: 200, isComplete: true),
            .init(number: 3, distance: 1000, activeDuration: 200, isComplete: true),
            .init(number: 4, distance: 700, activeDuration: 160, isComplete: false),
        ])
    }

    @Test("Splits Exclude Pause Time")
    func splitsExcludePauseTime() {
        let beforePause = (0...5).map { sample(TimeInterval($0) * 10, step: Double($0)) }
        let duringPause = (1...9).map { sample(50 + TimeInterval($0) * 10, step: 5 + Double($0) * 3) }
        let afterPause = (0...10).map { sample(150 + TimeInterval($0) * 10, step: 40 + Double($0)) }
        let route = beforePause + duringPause + afterPause
        let checkpoints = Calculation.calculateProgress(from: route, pauses: [pause(50.001, 149.999)], startDate: start)
        let splitDistance = 300.0
        let movingDuration = splitDistance / distance(fromStep: 0, toStep: 1) * 10
        let splits = Calculation.calculateSplits(from: checkpoints, splitDistance: splitDistance)
        #expect(splits.filter(\.isComplete).count == 5)
        #expect(isClose(splits.first?.activeDuration, movingDuration))
        #expect(isClose(splits.dropFirst().first?.activeDuration, movingDuration + 0.002))
    }

    @Test("Completed Splits Match Individually Calculated Splits")
    func splitsMatchIndividualSplits() {
        let checkpoints = progress((0, 3), (180, 50), (420, 130), (420, 130), (1100, 300), (1250, 360), (2600, 800), (3050, 950))
        let splits = Calculation.calculateSplits(from: checkpoints, splitDistance: 750)
        #expect(splits.filter(\.isComplete).count == 4)
        #expect(splits.map(\.number) == splits.indices.map { $0 + 1 })
        for split in splits where split.isComplete {
            let individual = Calculation.calculateSplit(number: split.number, splitDistance: 750, from: checkpoints)
            #expect(isClose(individual, to: split), "\(String(describing: individual)) is not \(split)")
        }
    }
}
