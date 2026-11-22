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

    @Test("Progress Of Empty Route Is Empty")
    func progressOfEmptyRoute() {
        #expect(Calculation.calculateProgress(from: [], pauses: [pause(10, 20)], startDate: start, endDate: nil).isEmpty)
    }

    @Test("Progress Without Pauses Accumulates Distance And Elapsed Time")
    func progressWithoutPauses() {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(20, step: 3), sample(30, step: 4)]
        let result = Calculation.calculateProgress(from: route, pauses: [], startDate: start, endDate: nil)
        let first = distance(fromStep: 0, toStep: 1)
        let second = first + distance(fromStep: 1, toStep: 3)
        let third = second + distance(fromStep: 3, toStep: 4)
        expectProgress(result, progress((0, 0), (first, 10), (second, 20), (third, 30)))
    }

    @Test("Progress Is Sorted By Timestamp For Unsorted Route")
    func progressOfUnsortedRoute() {
        let route = [sample(30, step: 4), sample(0, step: 0), sample(20, step: 3), sample(10, step: 1)]
        let result = Calculation.calculateProgress(from: route, pauses: [], startDate: start, endDate: nil)
        let first = distance(fromStep: 0, toStep: 1)
        let second = first + distance(fromStep: 1, toStep: 3)
        let third = second + distance(fromStep: 3, toStep: 4)
        expectProgress(result, progress((0, 0), (first, 10), (second, 20), (third, 30)))
    }

    @Test("Distance Is Not Counted During And Across A Pause")
    func progressDistanceExcludesPause() {
        let result = Calculation.calculateProgress(from: routeWithPause, pauses: [pause(15, 45)], startDate: start, endDate: nil)
        let beforePause = distance(fromStep: 0, toStep: 1)
        let afterPause = beforePause + distance(fromStep: 8, toStep: 9)
        #expect(result.count == 6)
        #expect(result.map(\.distance).enumerated().allSatisfy { index, value in
            isClose(value, index < 5 ? (index == 0 ? 0 : beforePause) : afterPause)
        })
    }

    @Test("Active Duration Is Frozen During A Pause")
    func progressActiveDurationFrozenDuringPause() {
        let result = Calculation.calculateProgress(from: routeWithPause, pauses: [pause(15, 45)], startDate: start, endDate: nil)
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
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start, endDate: nil)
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
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start, endDate: nil)
        let afterPause = distance(fromStep: 2, toStep: 3)
        expectProgress(result, progress((0, 5), (0, 10), (0, 20), (afterPause, 30)))
    }

    @Test("Nested Overlapping Pauses Are Not Subtracted Twice")
    func progressWithNestedPauses() {
        let route = [sample(0, step: 0), sample(35, step: 1), sample(50, step: 2)]
        let pauses = [pause(10, 30), pause(20, 40, userInitiated: false), pause(22, 25)]
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start, endDate: nil)
        let durations = result.map(\.activeDuration)
        #expect(durations.count == 3)
        for (value, expected) in zip(durations, [0, 10, 20] as [TimeInterval]) {
            #expect(isClose(value, expected), "\(value) is not \(expected)")
        }
    }

    @Test("First Sample After Start Date Has Elapsed Active Time And No Distance")
    func progressWithDelayedFirstSample() {
        let route = [sample(8, step: 0), sample(18, step: 1)]
        let result = Calculation.calculateProgress(from: route, pauses: [], startDate: start, endDate: nil)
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
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start, endDate: nil)
        let total = Calculation.calculateDistance(from: route, and: pauses)
        #expect(result.count == route.count)
        #expect(isClose(total, result.last?.distance ?? -1))
    }

    @Test("Samples Before Start Date Are Ignored")
    func progressIgnoresSamplesBeforeStart() {
        let route = [sample(-20, step: -2), sample(-10, step: -1), sample(5, step: 0), sample(15, step: 1), sample(25, step: 2)]
        let result = Calculation.calculateProgress(from: route, pauses: [], startDate: start, endDate: nil)
        expectProgress(result, progress((0, 5), (distance(alongSteps: 0, 1), 15), (distance(alongSteps: 0, 1, 2), 25)))
    }

    @Test("Sample Exactly At Start Date Is Kept")
    func progressKeepsSampleAtStart() {
        let route = [sample(5, step: 0), sample(10, step: 1), sample(20, step: 3)]
        let result = Calculation.calculateProgress(from: route, pauses: [], startDate: date(10), endDate: nil)
        expectProgress(result, progress((0, 0), (distance(fromStep: 1, toStep: 3), 10)))
    }

    @Test("Samples After End Date Are Ignored")
    func progressIgnoresSamplesAfterEnd() {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(20, step: 2), sample(30, step: 3), sample(40, step: 4)]
        let result = Calculation.calculateProgress(from: route, pauses: [], startDate: start, endDate: date(25))
        expectProgress(result, progress((0, 0), (distance(alongSteps: 0, 1), 10), (distance(alongSteps: 0, 1, 2), 20)))
    }

    @Test("Sample Exactly At End Date Is Dropped")
    func progressDropsSampleAtEnd() {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(20, step: 2), sample(30, step: 3)]
        let result = Calculation.calculateProgress(from: route, pauses: [], startDate: start, endDate: date(20))
        expectProgress(result, progress((0, 0), (distance(fromStep: 0, toStep: 1), 10)))
    }

    @Test("Samples Are Not Bounded Without End Date")
    func progressWithoutEndDateKeepsLateSamples() {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(3600, step: 2)]
        let result = Calculation.calculateProgress(from: route, pauses: [], startDate: start, endDate: nil)
        expectProgress(result, progress((0, 0), (distance(alongSteps: 0, 1), 10), (distance(alongSteps: 0, 1, 2), 3600)))
    }

    @Test("Pause Starting Before Start Date Is Clamped To Start Date")
    func progressClampsPauseBeforeStart() {
        let route = [sample(0, step: 0), sample(5, step: 1), sample(10, step: 2), sample(20, step: 3), sample(30, step: 5)]
        let result = Calculation.calculateProgress(from: route, pauses: [pause(-30, 10)], startDate: start, endDate: nil)
        expectProgress(
            result,
            progress((0, 0), (0, 0), (0, 0), (distance(fromStep: 2, toStep: 3), 10), (distance(alongSteps: 2, 3, 5), 20))
        )
    }

    @Test("Pause Ending After End Date Is Clamped To End Date")
    func progressClampsPauseAfterEnd() {
        let route = [
            sample(0, step: 0),
            sample(10, step: 1),
            sample(20, step: 2),
            sample(25, step: 3),
            sample(40, step: 6),
            sample(70, step: 8),
        ]
        let result = Calculation.calculateProgress(from: route, pauses: [pause(20, 60)], startDate: start, endDate: date(30))
        let beforePause = distance(alongSteps: 0, 1, 2)
        expectProgress(result, progress((0, 0), (distance(fromStep: 0, toStep: 1), 10), (beforePause, 20), (beforePause, 20)))
    }

    @Test("Pause Entirely Before Start Date Has No Effect")
    func progressIgnoresPauseBeforeStart() {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(20, step: 2)]
        let result = Calculation.calculateProgress(from: route, pauses: [pause(-50, -20)], startDate: start, endDate: nil)
        expectProgress(result, progress((0, 0), (distance(alongSteps: 0, 1), 10), (distance(alongSteps: 0, 1, 2), 20)))
    }

    @Test("Pause Entirely After End Date Has No Effect")
    func progressIgnoresPauseAfterEnd() {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(20, step: 2)]
        let result = Calculation.calculateProgress(from: route, pauses: [pause(40, 50)], startDate: start, endDate: date(30))
        expectProgress(result, progress((0, 0), (distance(alongSteps: 0, 1), 10), (distance(alongSteps: 0, 1, 2), 20)))
    }

    @Test("Pause Ending Before It Starts Is Ignored")
    func progressIgnoresInvertedPause() {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(20, step: 2), sample(30, step: 3)]
        let result = Calculation.calculateProgress(from: route, pauses: [pause(25, 15)], startDate: start, endDate: nil)
        expectProgress(result, progress(
            (0, 0),
            (distance(alongSteps: 0, 1), 10),
            (distance(alongSteps: 0, 1, 2), 20),
            (distance(alongSteps: 0, 1, 2, 3), 30)
        ))
    }

    @Test("Sample At Pause Start Is Active And Sample At Pause End Is Active")
    func progressAtPauseBoundaries() {
        let route = [
            sample(0, step: 0),
            sample(10, step: 1),
            sample(20, step: 2),
            sample(30, step: 4),
            sample(40, step: 5),
            sample(50, step: 7),
        ]
        let pauses = [pause(20, 40)]
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start, endDate: nil)
        let beforePause = distance(alongSteps: 0, 1, 2)
        expectProgress(result, progress(
            (0, 0),
            (distance(fromStep: 0, toStep: 1), 10),
            (beforePause, 20),
            (beforePause, 20),
            (beforePause, 20),
            (beforePause + distance(fromStep: 5, toStep: 7), 30)
        ))
        #expect(isClose(Calculation.calculateDistance(from: route, and: pauses), result.last?.distance ?? -1))
    }

    @Test("Pauses Without Duration Do Not Interrupt Any Step")
    func progressWithZeroLengthPauses() {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(20, step: 2), sample(30, step: 3)]
        let pauses = [pause(10, 10), pause(25, 25)]
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start, endDate: nil)
        expectProgress(result, progress(
            (0, 0),
            (distance(fromStep: 0, toStep: 1), 10),
            (distance(alongSteps: 0, 1, 2), 20),
            (distance(alongSteps: 0, 1, 2, 3), 30)
        ))
        #expect(isClose(Calculation.calculateDistance(from: route, and: pauses), result.last?.distance ?? -1))
    }

    @Test("Final Progress Distance Matches Total Distance For Overlapping And Nested Pauses")
    func progressMatchesDistanceCalculationWithOverlappingPauses() {
        let route = (0...24).map { sample(TimeInterval($0) * 5, step: Double($0) * 1.5 + Double($0 % 3)) }
        let pauses = [
            pause(70, 80),
            pause(10, 30),
            pause(25, 45, userInitiated: false),
            pause(60, 90, userInitiated: false),
            pause(95, 100),
            pause(100, 105, userInitiated: false),
        ]
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start, endDate: nil)
        let total = Calculation.calculateDistance(from: route, and: pauses)
        #expect(result.count == route.count)
        #expect(isClose(total, result.last?.distance ?? -1), "\(String(describing: total)) is not \(String(describing: result.last))")
    }

    @Test("Final Progress Distance Matches Total Distance Of Samples Within Workout Bounds")
    func progressMatchesDistanceCalculationWithinBounds() {
        let route = (-4...28).map { sample(TimeInterval($0) * 5, step: Double($0) * 1.5 + Double(($0 + 4) % 3)) }
        let pauses = [pause(-10, 5), pause(10, 30), pause(25, 45, userInitiated: false), pause(90, 130)]
        let endDate = date(100)
        let result = Calculation.calculateProgress(from: route, pauses: pauses, startDate: start, endDate: endDate)
        let inBoundsRoute = route.filter { $0.timestamp >= start && $0.timestamp < endDate }
        let total = Calculation.calculateDistance(from: inBoundsRoute, and: pauses)
        #expect(result.count == inBoundsRoute.count)
        #expect(isClose(result.first?.distance, 0))
        #expect(isClose(total, result.last?.distance ?? -1), "\(String(describing: total)) is not \(String(describing: result.last))")
    }
}
