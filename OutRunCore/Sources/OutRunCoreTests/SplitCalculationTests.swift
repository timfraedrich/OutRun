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

    let start = Date(timeIntervalSinceReferenceDate: 0)
    private let latitudeStep = 0.001

    func date(_ offset: TimeInterval) -> Date {
        start.addingTimeInterval(offset)
    }

    func sample(_ offset: TimeInterval, step: Double) -> RawWorkoutRouteDataSample {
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

    func distance(fromStep startStep: Double, toStep endStep: Double) -> Double {
        let startLocation = CLLocation(latitude: startStep * latitudeStep, longitude: 0)
        let endLocation = CLLocation(latitude: endStep * latitudeStep, longitude: 0)
        return startLocation.distance(from: endLocation)
    }

    func distance(alongSteps steps: Double...) -> Double {
        zip(steps, steps.dropFirst()).reduce(0) { $0 + distance(fromStep: $1.0, toStep: $1.1) }
    }

    func pause(_ startOffset: TimeInterval, _ endOffset: TimeInterval, userInitiated: Bool = true) -> RawWorkoutPause {
        RawWorkoutPause(startDate: date(startOffset), endDate: date(endOffset), userInitiated: userInitiated)
    }

    func progress(_ checkpoints: (distance: Double, activeDuration: TimeInterval)...) -> [WorkoutProgress] {
        checkpoints.map { WorkoutProgress(distance: $0.distance, activeDuration: $0.activeDuration) }
    }

    func isClose(_ value: Double?, _ expected: Double, tolerance: Double = 0.001) -> Bool {
        guard let value else { return false }
        return abs(value - expected) < tolerance
    }

    let notANumberProgress = [
        WorkoutProgress(distance: 0, activeDuration: 0),
        WorkoutProgress(distance: 100, activeDuration: 20),
        WorkoutProgress(distance: .nan, activeDuration: 30),
        WorkoutProgress(distance: .nan, activeDuration: 40),
    ]

    let infiniteProgress = [
        WorkoutProgress(distance: 0, activeDuration: 0),
        WorkoutProgress(distance: 100, activeDuration: 20),
        WorkoutProgress(distance: .infinity, activeDuration: 30),
        WorkoutProgress(distance: .infinity, activeDuration: 40),
    ]

    let regularProgress = [
        WorkoutProgress(distance: 0, activeDuration: 0),
        WorkoutProgress(distance: 500, activeDuration: 150),
        WorkoutProgress(distance: 1000, activeDuration: 300),
        WorkoutProgress(distance: 1500, activeDuration: 480),
        WorkoutProgress(distance: 2000, activeDuration: 600),
        WorkoutProgress(distance: 2300, activeDuration: 700),
    ]
}
