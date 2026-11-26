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

    let startDate = Date(timeIntervalSinceReferenceDate: 0)
    /// Roughly 11 meters in latitude.
    private let step: CLLocationDegrees = 0.0001

    func makeUser(pauseAutomatically: Bool, distanceUnit: UnitLength? = nil) -> RawUser {
        let preferences = UserPreferences(preferences: [:])
        preferences.pauseAutomatically = pauseAutomatically
        preferences.distanceUnit = distanceUnit
        return RawUser(name: "Test", preferences: preferences.preferences, creationDate: startDate)
    }

    func makeState(
        pauseAutomatically: Bool = false,
        distanceUnit: UnitLength? = nil,
        type: WorkoutType = .running,
        locationBeforeStart: CLLocation? = nil
    ) throws -> WorkoutRecorderState {
        let state = WorkoutRecorderState(
            user: makeUser(pauseAutomatically: pauseAutomatically, distanceUnit: distanceUnit),
            latestWorkoutType: type
        )
        try state.signalSuccessfulInitialization()
        if let locationBeforeStart {
            _ = try state.processLocation(locationBeforeStart, with: nil)
        }
        try state.startOrContinue(makeWorkout(type: type), on: startDate)
        return state
    }

    func makeWorkout(type: WorkoutType = .running) -> RawWorkout {
        RawWorkout(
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
    }

    func location(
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

    func date(_ offset: TimeInterval) -> Date {
        startDate.addingTimeInterval(offset)
    }

    /// Feeds one location per second at running speed, starting at the given step and offset.
    @discardableResult
    func run(
        _ state: WorkoutRecorderState,
        from steps: Int,
        at offset: TimeInterval,
        count: Int
    ) throws -> [RawWorkoutPause] {
        try (0..<count).compactMap { index in
            try state.processLocation(location(steps: Double(steps + index), at: offset + Double(index), speed: 3), with: nil).pause
        }
    }

    func makeRecording(
        pauseAutomatically: Bool = false,
        distanceUnit: UnitLength? = nil,
        type: WorkoutType = .running
    ) throws -> DistanceRecording {
        DistanceRecording(
            state: try makeState(pauseAutomatically: pauseAutomatically, distanceUnit: distanceUnit, type: type),
            startDate: startDate
        )
    }

    /// Feeds moving and standing locations with delayed delivery and manual pause taps.
    /// - parameter durations: The range of seconds the locations are randomly fed for.
    /// - returns: The offset to end the recording on.
    func simulateRandomRecording(
        _ recording: DistanceRecording,
        locationsFrom firstOffset: TimeInterval,
        tapsFrom tapOffset: TimeInterval,
        startingManuallyPaused: Bool = false,
        durations: ClosedRange<Int> = 60...300,
        seed: UInt64
    ) throws -> TimeInterval {
        var generator = SeededGenerator(seed: seed)
        let endOfLocations = firstOffset + TimeInterval(Int.random(in: durations, using: &generator))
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

    func expectMatchingProgress(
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

    func run(_ recording: DistanceRecording, from steps: Int, at offset: TimeInterval, count: Int) throws {
        for index in 0..<count {
            try recording.process(location(steps: Double(steps + index), at: offset + Double(index), speed: 3))
        }
    }

    func distance(alongSteps steps: Double...) -> CLLocationDistance {
        zip(steps, steps.dropFirst()).reduce(0) { $0 + location(steps: $1.0, at: 0).distance(from: location(steps: $1.1, at: 0)) }
    }

    func expectDistance(_ distance: Double, _ expectedDistance: Double, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(
            abs(distance - expectedDistance) <= 1e-6 * max(1, expectedDistance),
            "\(distance) m instead of \(expectedDistance) m",
            sourceLocation: sourceLocation
        )
    }

    func expectMatchingDistances(_ recording: DistanceRecording, sourceLocation: SourceLocation = #_sourceLocation) {
        let mismatches = recording.mismatches
        #expect(
            mismatches.isEmpty,
            "\(mismatches.count) mismatches: \(mismatches.prefix(5).joined(separator: "; "))",
            sourceLocation: sourceLocation
        )
    }
}
