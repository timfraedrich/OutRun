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

extension SplitCalculationTests {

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

    // MARK: calculateSplit

    @Test("Completed Split Has Split Distance And Duration Between Its Boundaries")
    func completedSplit() {
        let first = Calculation.calculateSplit(number: 1, splitDistance: 1000, from: regularProgress)
        let second = Calculation.calculateSplit(number: 2, splitDistance: 1000, from: regularProgress)
        let interpolated = Calculation.calculateSplit(number: 3, splitDistance: 700, from: regularProgress)
        #expect(
            isClose(first, to: .init(number: 1, distance: 1000, activeDuration: 300, isComplete: true)),
            "\(String(describing: first))"
        )
        #expect(
            isClose(second, to: .init(number: 2, distance: 1000, activeDuration: 300, isComplete: true)),
            "\(String(describing: second))"
        )
        #expect(
            isClose(
                interpolated,
                to: .init(number: 3, distance: 700, activeDuration: (600 + 100.0 / 3) - (300 + 0.8 * 180), isComplete: true)
            ),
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

    @Test("Split Before First Checkpoint Is Interpolated From Workout Start")
    func splitBeforeFirstCheckpoint() {
        let checkpoints = progress((50, 20), (100, 40))
        for number in [1, 3, 6] {
            let split = Calculation.calculateSplit(number: number, splitDistance: 10, from: checkpoints)
            #expect(
                isClose(split, to: .init(number: number, distance: 10, activeDuration: 4, isComplete: true)),
                "\(String(describing: split))"
            )
        }
    }

    @Test("Split Of Non-Finite Progress Is Nil")
    func splitOfNonFiniteProgress() {
        #expect(Calculation.calculateSplit(number: 1, splitDistance: 50, from: notANumberProgress) == nil)
        #expect(Calculation.calculateSplit(number: 3, splitDistance: 50, from: notANumberProgress) == nil)
        #expect(Calculation.calculateSplit(number: 1, splitDistance: 50, from: infiniteProgress) == nil)
        #expect(Calculation.calculateSplit(number: 3, splitDistance: 50, from: infiniteProgress) == nil)
    }

    @Test("Standing Time Exactly At A Split Boundary Belongs To The Next Split")
    func standingTimeAtSplitBoundary() {
        let checkpoints = progress((0, 0), (500, 150), (1000, 300), (1000, 360), (1500, 510), (2000, 660))
        let first = Calculation.calculateSplit(number: 1, splitDistance: 1000, from: checkpoints)
        let second = Calculation.calculateSplit(number: 2, splitDistance: 1000, from: checkpoints)
        #expect(
            isClose(first, to: .init(number: 1, distance: 1000, activeDuration: 300, isComplete: true)),
            "\(String(describing: first))"
        )
        #expect(
            isClose(second, to: .init(number: 2, distance: 1000, activeDuration: 360, isComplete: true)),
            "\(String(describing: second))"
        )
        expectSplits(
            Calculation.calculateSplits(from: checkpoints, splitDistance: 1000),
            [
                .init(number: 1, distance: 1000, activeDuration: 300, isComplete: true),
                .init(number: 2, distance: 1000, activeDuration: 360, isComplete: true),
            ]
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
        let checkpoints = Calculation.calculateProgress(from: route, pauses: [pause(50.001, 149.999)], startDate: start, endDate: nil)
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

    @Test("Only The Last Split Is Partial And Splits Add Up To The Whole Progress")
    func splitsAddUpToProgress() {
        let checkpoints = progress((0, 3), (180, 50), (420, 130), (420, 130), (1100, 300), (1250, 360), (2600, 800), (3050, 950))
        let splits = Calculation.calculateSplits(from: checkpoints, splitDistance: 750)
        #expect(splits.dropLast().allSatisfy { $0.isComplete })
        #expect(splits.last?.isComplete == false)
        #expect(isClose(splits.last?.distance, 50))
        #expect(isClose(splits.reduce(0) { $0 + $1.distance }, 3050))
        #expect(isClose(splits.reduce(0) { $0 + $1.activeDuration }, 950))
    }

    @Test("Splits Before First Checkpoint Are Interpolated From Workout Start")
    func splitsBeforeFirstCheckpoint() {
        let splits = Calculation.calculateSplits(from: progress((50, 20), (100, 40)), splitDistance: 10)
        expectSplits(splits, (1...10).map { .init(number: $0, distance: 10, activeDuration: 4, isComplete: true) })
    }

    @Test("Splits Of Route Shorter Than One Split Are A Single Partial Split")
    func splitsOfShortRoute() {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(20, step: 2)]
        let checkpoints = Calculation.calculateProgress(from: route, pauses: [], startDate: start, endDate: nil)
        let splits = Calculation.calculateSplits(from: checkpoints, splitDistance: 1000)
        expectSplits(splits, [.init(number: 1, distance: distance(alongSteps: 0, 1, 2), activeDuration: 20, isComplete: false)])
    }

    @Test("Splits Of Non-Finite Progress Are Empty")
    func splitsOfNonFiniteProgress() {
        #expect(Calculation.calculateSplits(from: notANumberProgress, splitDistance: 50).isEmpty)
        #expect(Calculation.calculateSplits(from: infiniteProgress, splitDistance: 50).isEmpty)
    }
}
