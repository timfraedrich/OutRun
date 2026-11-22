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

    @Test("Step From The Location Ending A Pause Counts Towards The Distance")
    func distanceCountsStepFromPauseEnd() {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(20, step: 2), sample(40, step: 5), sample(50, step: 7)]
        let result = Calculation.calculateDistance(from: route, and: [pause(20, 40)])
        #expect(isClose(result, distance(alongSteps: 0, 1, 2) + distance(fromStep: 5, toStep: 7)), "\(String(describing: result))")
    }

    @Test("Only The Step Across A Pause Is Excluded From The Distance", arguments: [(15.0, 25.0), (10, 30)])
    func distanceExcludesStepAcrossPause(pauseStart: TimeInterval, pauseEnd: TimeInterval) {
        let route = [sample(0, step: 0), sample(10, step: 1), sample(30, step: 4), sample(40, step: 5)]
        let result = Calculation.calculateDistance(from: route, and: [pause(pauseStart, pauseEnd)])
        let expected = distance(fromStep: 0, toStep: 1) + distance(fromStep: 4, toStep: 5)
        #expect(isClose(result, expected), "\(String(describing: result)) is not \(expected)")
    }

    @Test("Sample At The End Of One Pause But Inside An Overlapping Pause Is Paused")
    func distanceWithSampleAtEndOfOverlappedPause() {
        let route = [sample(0, step: 0), sample(20, step: 1), sample(30, step: 2), sample(45, step: 3), sample(50, step: 4)]
        let result = Calculation.calculateDistance(from: route, and: [pause(25, 45), pause(10, 30)])
        #expect(isClose(result, distance(fromStep: 3, toStep: 4)), "\(String(describing: result))")
    }
}
