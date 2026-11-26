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

/// A change of the paused state of the workout being recorded, worth announcing to the user. The recording is paused while a manual pause
/// runs or a confirmed automatic pause runs, so `paused` and `resumed` alternate, starting with `paused`.
public enum WorkoutRecorderEvent: Equatable, Sendable {

    /// The recording became paused, dated at the start of the pause.
    case paused(since: Date)
    /// The recording stopped being paused, dated at the end of the last pause.
    case resumed(at: Date)
}
