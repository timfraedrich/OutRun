//
// OutRun
// Copyright (C) 2025 Tim Fraedrich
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

public protocol WorkoutPauseProtocol: Equatable {
    var startDate: Date { get }
    var endDate: Date { get }
    var userInitiated: Bool { get }
    var duration: TimeInterval { get }
}

public extension WorkoutPauseProtocol {
    var duration: TimeInterval {
        startDate.distance(to: endDate)
    }

    /// Whether a sample recorded on the provided date was recorded during the pause.
    /// - returns: `true` only if the date lies inside the open interval of the pause. Dates exactly at its start or end are active, so a
    /// pause without duration contains no date.
    func contains(_ date: Date) -> Bool {
        startDate < date && date < endDate
    }

    /// Whether the pause prevents the step between two consecutive samples from counting towards the distance.
    /// - returns: `true` if the open interval of the pause overlaps the open interval between `start` and `end`. A pause only touching
    /// the step at either end does not interrupt it, and a pause without duration never does.
    func interrupts(stepFrom start: Date, to end: Date) -> Bool {
        startDate < endDate && startDate < end && endDate > start
    }
}
