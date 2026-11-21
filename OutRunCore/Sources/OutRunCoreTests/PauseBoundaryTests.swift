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

@Suite("Pause Boundary Tests")
struct PauseBoundaryTests {

    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func date(_ offset: TimeInterval) -> Date {
        start.addingTimeInterval(offset)
    }

    private func pause(_ startOffset: TimeInterval, _ endOffset: TimeInterval) -> RawWorkoutPause {
        RawWorkoutPause(startDate: date(startOffset), endDate: date(endOffset), userInitiated: true)
    }

    private func interrupts(_ pause: RawWorkoutPause, stepFrom startOffset: TimeInterval, to endOffset: TimeInterval) -> Bool {
        pause.interrupts(stepFrom: date(startOffset), to: date(endOffset))
    }

    // MARK: contains

    @Test("A date before a pause is not contained")
    func dateBeforePause() {
        #expect(!pause(10, 20).contains(date(5)))
    }

    @Test("A date exactly at the start of a pause is not contained")
    func dateAtPauseStart() {
        #expect(!pause(10, 20).contains(date(10)))
    }

    @Test("A date strictly inside a pause is contained")
    func dateInsidePause() {
        #expect(pause(10, 20).contains(date(15)))
        #expect(pause(10, 20).contains(date(10.001)))
        #expect(pause(10, 20).contains(date(19.999)))
    }

    @Test("A date exactly at the end of a pause is not contained")
    func dateAtPauseEnd() {
        #expect(!pause(10, 20).contains(date(20)))
    }

    @Test("A date after a pause is not contained")
    func dateAfterPause() {
        #expect(!pause(10, 20).contains(date(25)))
    }

    @Test("A pause without duration contains no date")
    func zeroLengthPauseContainsNothing() {
        let zeroLengthPause = pause(10, 10)
        #expect(!zeroLengthPause.contains(date(9.999)))
        #expect(!zeroLengthPause.contains(date(10)))
        #expect(!zeroLengthPause.contains(date(10.001)))
    }

    // MARK: interrupts

    @Test("A step ending exactly at the start of a pause is not interrupted")
    func stepEndingAtPauseStart() {
        #expect(!interrupts(pause(10, 20), stepFrom: 5, to: 10))
    }

    @Test("A step starting exactly at the end of a pause is not interrupted")
    func stepStartingAtPauseEnd() {
        #expect(!interrupts(pause(10, 20), stepFrom: 20, to: 25))
    }

    @Test("A step spanning a pause is interrupted")
    func stepSpanningPause() {
        #expect(interrupts(pause(10, 20), stepFrom: 5, to: 25))
        #expect(interrupts(pause(10, 20), stepFrom: 10, to: 20))
    }

    @Test("A step partially overlapping a pause is interrupted")
    func stepOverlappingPause() {
        #expect(interrupts(pause(10, 20), stepFrom: 5, to: 15))
        #expect(interrupts(pause(10, 20), stepFrom: 15, to: 25))
        #expect(interrupts(pause(10, 20), stepFrom: 10, to: 15))
        #expect(interrupts(pause(10, 20), stepFrom: 15, to: 20))
    }

    @Test("A step inside a pause is interrupted")
    func stepInsidePause() {
        #expect(interrupts(pause(10, 20), stepFrom: 12, to: 18))
    }

    @Test("A step not touching a pause is not interrupted")
    func stepApartFromPause() {
        #expect(!interrupts(pause(10, 20), stepFrom: 0, to: 5))
        #expect(!interrupts(pause(10, 20), stepFrom: 25, to: 30))
    }

    @Test("A pause without duration strictly inside a step does not interrupt it")
    func zeroLengthPauseInsideStep() {
        #expect(!interrupts(pause(15, 15), stepFrom: 10, to: 20))
    }

    @Test("A pause without duration exactly at the start or end of a step does not interrupt it")
    func zeroLengthPauseAtStepBoundary() {
        #expect(!interrupts(pause(10, 10), stepFrom: 10, to: 20))
        #expect(!interrupts(pause(20, 20), stepFrom: 10, to: 20))
    }
}
