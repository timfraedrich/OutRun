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

    private var mile: Double { 1609.344 }

    func changeDistanceUnit(of recording: DistanceRecording, to unit: UnitLength, pauseAutomatically: Bool = false) {
        recording.state.update(basedOn: makeUser(pauseAutomatically: pauseAutomatically, distanceUnit: unit))
    }

    /// Expects the splits announced from `eventIndex` on to be the splits of the stored data ending above `distance`.
    func expectMatchingSplits(
        _ recording: DistanceRecording,
        splitDistance: Double,
        from eventIndex: Int,
        above distance: Double,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let expectedSplits = recording.expectedSplits(splitDistance: splitDistance).filter { split in
            Double(split.number) * splitDistance > distance
        }
        expectMatchingSplits(recording.events[eventIndex...].compactMap(\.split), expectedSplits, sourceLocation: sourceLocation)
    }

    /// At 10 m per second, the change to mi at 1.5 km makes the first mile the split in progress.
    @Test("A change from km to mi announces the mile in progress from 0")
    func changeFromKilometersToMiles() throws {
        let recording = try makeRecording(distanceUnit: .kilometers)
        try walk(recording, from: 0, at: 0, count: 151)
        let eventCount = recording.events.count
        changeDistanceUnit(of: recording, to: .miles)
        try walk(recording, from: 1510, at: 151, count: 200)
        expectEvents(recording.events, [
            .splitCompleted(at: 1000, duration: 100),
            .splitCompleted(at: mile, duration: 160.9344),
            .splitCompleted(at: 2 * mile, duration: 160.9344),
        ])
        expectMatchingSplits(recording, splitDistance: mile, from: eventCount, above: 1500)
    }

    /// At 10 m per second, the change to km at 1.7 km, past the first mile, makes the second km the split in progress.
    @Test("A change from mi to km announces the km in progress from 1 km")
    func changeFromMilesToKilometers() throws {
        let recording = try makeRecording(distanceUnit: .miles)
        try walk(recording, from: 0, at: 0, count: 171)
        let eventCount = recording.events.count
        changeDistanceUnit(of: recording, to: .kilometers)
        try walk(recording, from: 1710, at: 171, count: 180)
        expectEvents(recording.events, [
            .splitCompleted(at: mile, duration: 160.9344),
            .splitCompleted(at: 2000, duration: 100),
            .splitCompleted(at: 3000, duration: 100),
        ])
        expectMatchingSplits(recording, splitDistance: 1000, from: eventCount, above: 1700)
    }

    /// At 10 m per second, the change to mi at 1.7 km, past the first mile, makes the second mile the split in progress.
    @Test("A change past a boundary of the new unit skips the split before it")
    func changePastNewBoundary() throws {
        let recording = try makeRecording(distanceUnit: .kilometers)
        try walk(recording, from: 0, at: 0, count: 171)
        let eventCount = recording.events.count
        changeDistanceUnit(of: recording, to: .miles)
        try walk(recording, from: 1710, at: 171, count: 180)
        expectEvents(recording.events, [
            .splitCompleted(at: 1000, duration: 100),
            .splitCompleted(at: 2 * mile, duration: 160.9344),
        ])
        expectMatchingSplits(recording, splitDistance: mile, from: eventCount, above: 1700)
    }

    /// At 10 m per second, the change to mi at 2.3 km and back to km at 2.6 km makes the third km the split in progress again.
    @Test("A change and its reversal keep announcing every km")
    func changeAndReversal() throws {
        let recording = try makeRecording(distanceUnit: .kilometers)
        try walk(recording, from: 0, at: 0, count: 231)
        changeDistanceUnit(of: recording, to: .miles)
        try walk(recording, from: 2310, at: 231, count: 30)
        changeDistanceUnit(of: recording, to: .kilometers)
        try walk(recording, from: 2610, at: 261, count: 190)
        expectEvents(recording.events, (1...4).map { .splitCompleted(at: Double($0) * 1000, duration: 100) })
    }

    /// The unit changes from km to mi in the middle of the locations.
    @Test(
        "Splits after a change match the stored data in a randomized recording",
        arguments: [1, 7, 42, 1_234, 98_765, 2_718_281] as [UInt64]
    )
    func randomizedUnitChange(seed: UInt64) throws {
        let recording = try makeRecording(pauseAutomatically: true, distanceUnit: .kilometers)
        recording.checksDistanceOfEveryLocation = false
        let changeOffset = try simulateRandomRecording(recording, locationsFrom: 0, tapsFrom: 0, durations: 3_000...4_500, seed: seed)
        let changeDistance = recording.state.distance
        let eventCount = recording.events.count
        changeDistanceUnit(of: recording, to: .miles, pauseAutomatically: true)
        let endOffset = try simulateRandomRecording(
            recording,
            locationsFrom: changeOffset,
            tapsFrom: changeOffset,
            startingManuallyPaused: recording.state.status == .paused(manual: true),
            durations: 5_000...7_000,
            seed: seed + 1
        )
        #expect(recording.state.distance > changeDistance + 2 * mile)
        let splitsBeforeChange = recording.expectedSplits(splitDistance: 1000).filter { Double($0.number) * 1000 <= changeDistance }
        expectMatchingSplits(recording.events[..<eventCount].compactMap(\.split), splitsBeforeChange)
        expectMatchingSplits(recording, splitDistance: mile, from: eventCount, above: changeDistance)
        try recording.end(on: date(endOffset))
        expectMatchingDistances(recording)
    }
}
