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

import Foundation
@testable import OutRunCore
import Testing

@Suite("Sample Sectioning Tests")
struct SampleSectioningTests {

    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func date(_ offset: TimeInterval) -> Date {
        start.addingTimeInterval(offset)
    }

    private func pause(_ startOffset: TimeInterval, _ endOffset: TimeInterval) -> RawWorkoutPause {
        RawWorkoutPause(startDate: date(startOffset), endDate: date(endOffset), userInitiated: true)
    }

    private func expectSections(
        of sampleOffsets: [TimeInterval],
        with pauses: [RawWorkoutPause],
        _ expected: [(active: Bool, offsets: [TimeInterval])],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let sections = Calculation.calculateSectionedSamples(from: sampleOffsets.map(date), timestampKeyPath: \.self, pauses: pauses)
        #expect(sections.map(\.category) == expected.map(\.active), sourceLocation: sourceLocation)
        #expect(sections.map { $0.elements.map(start.distance(to:)) } == expected.map(\.offsets), sourceLocation: sourceLocation)
    }

    @Test("Samples at the start and end of a pause are active and samples strictly inside it are paused")
    func samplesAtPauseBoundaries() {
        expectSections(of: [0, 10, 15, 20, 30], with: [pause(10, 20)], [
            (true, [0, 10]),
            (false, [15]),
            (true, [20, 30]),
        ])
    }

    @Test("Samples at the start and end of a pause without samples inside it are in separate active sections")
    func samplesAtPauseBoundariesWithoutSamplesInside() {
        expectSections(of: [0, 10, 20, 30], with: [pause(10, 20)], [
            (true, [0, 10]),
            (true, [20, 30]),
        ])
    }

    @Test("Samples at the end of a pause and the start of the next one share an active section")
    func samplesBetweenPauses() {
        expectSections(of: [0, 20, 30, 50], with: [pause(10, 20), pause(30, 40)], [
            (true, [0]),
            (true, [20, 30]),
            (true, [50]),
        ])
    }

    @Test("A sample at the shared date of back to back pauses is paused and joins their paused sections")
    func sampleBetweenBackToBackPauses() {
        expectSections(of: [0, 15, 20, 25, 30, 40], with: [pause(10, 20), pause(20, 30)], [
            (true, [0]),
            (false, [15, 20, 25]),
            (true, [30, 40]),
        ])
    }

    @Test("A sample at the end of a pause but inside an overlapping pause is paused")
    func sampleInsideOverlappingPauses() {
        expectSections(of: [0, 20, 25, 30], with: [pause(10, 25), pause(20, 30)], [
            (true, [0]),
            (false, [20, 25]),
            (true, [30]),
        ])
    }

    @Test("A pause without duration at the timestamp of a sample does not split its section")
    func zeroLengthPauseAtSample() {
        expectSections(of: [0, 10, 20], with: [pause(10, 10)], [
            (true, [0, 10, 20]),
        ])
    }

    @Test("A pause without duration between two samples does not split their section")
    func zeroLengthPauseBetweenSamples() {
        expectSections(of: [0, 10, 20], with: [pause(15, 15)], [
            (true, [0, 10, 20]),
        ])
    }
}
