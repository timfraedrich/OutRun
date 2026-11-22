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

    @Test("Active Duration Before First Checkpoint Is Interpolated From Workout Start")
    func activeDurationBeforeFirstCheckpoint() {
        let checkpoints = progress((50, 20), (100, 40))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 0, in: checkpoints), 0))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 10, in: checkpoints), 4))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 25, in: checkpoints), 10))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 50, in: checkpoints), 20))
        #expect(isClose(Calculation.calculateActiveDuration(atDistance: 75, in: checkpoints), 30))
    }

    @Test("Active Duration At Negative Distance Is Nil")
    func activeDurationAtNegativeDistance() {
        #expect(Calculation.calculateActiveDuration(atDistance: -0.001, in: regularProgress) == nil)
        #expect(Calculation.calculateActiveDuration(atDistance: -100, in: regularProgress) == nil)
        #expect(Calculation.calculateActiveDuration(atDistance: -10, in: progress((50, 20), (100, 40))) == nil)
    }

    @Test("Active Duration Of Progress With NaN Distance Is Nil", arguments: [0.001, 50, 100, 150, 1_000_000])
    func activeDurationOfNotANumberProgress(distance: Double) {
        #expect(Calculation.calculateActiveDuration(atDistance: distance, in: notANumberProgress) == nil)
    }

    @Test("Active Duration Of Progress With Infinite Distance Is Nil", arguments: [0.001, 50, 100, 150, 1_000_000])
    func activeDurationOfInfiniteProgress(distance: Double) {
        #expect(Calculation.calculateActiveDuration(atDistance: distance, in: infiniteProgress) == nil)
    }
}
