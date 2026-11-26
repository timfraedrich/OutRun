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

extension WorkoutRecorderEvent {

    var isPausedStateChange: Bool {
        switch self {
        case .paused, .resumed: true
        case .splitCompleted: false
        }
    }

    /// The distance at the end of a completed split and its duration.
    var split: (distance: Double, duration: TimeInterval)? {
        guard case let .splitCompleted(distance, duration) = self else { return nil }
        return (distance, duration)
    }
}

extension Sequence<WorkoutRecorderEvent> {

    /// The `paused` and `resumed` events, leaving out the completed splits.
    var pausedStateChanges: [WorkoutRecorderEvent] {
        filter(\.isPausedStateChange)
    }
}
