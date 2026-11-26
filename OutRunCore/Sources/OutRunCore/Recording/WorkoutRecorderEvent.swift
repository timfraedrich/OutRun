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

/// An event of the workout being recorded, worth announcing to the user: a change of its paused state or a completed split.
///
/// The recording is paused while a manual pause runs or a confirmed automatic pause runs, so within one recording `paused` and `resumed`
/// alternate. A recovered workout with a running pause starts paused, so its first event is `resumed`.
///
/// A split runs from one full multiple of the user's distance unit, or of the locale's unit if none is set, to the next, like the splits of
/// ``Calculation/calculateSplits(from:splitDistance:)`` over the route and pauses, and completes once their distance reaches its end, so
/// the splits of a continued or recovered workout follow its route even if its stored distance differs. A change of the unit makes the
/// split of the new unit containing the current distance the split in progress, so splits of the new unit passed before the change are
/// never announced. Ending a recording emits nothing.
public enum WorkoutRecorderEvent: Equatable, Sendable {

    /// The recording became paused, dated at the start of the paused state.
    case paused(since: Date)
    /// The recording stopped being paused, dated at the end of the paused state.
    case resumed(at: Date)
    /// A split was completed.
    /// - parameter at: The route distance at the end of the split, in metres.
    /// - parameter duration: The active duration of the split in seconds, interpolated at its start and end like
    /// ``Calculation/calculateActiveDuration(atDistance:in:)``.
    case splitCompleted(at: Double, duration: TimeInterval)
}
