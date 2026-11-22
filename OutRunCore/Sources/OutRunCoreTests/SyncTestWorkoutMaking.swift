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

protocol SyncTestWorkoutMaking {}

extension SyncTestWorkoutMaking {

    func makeWorkout(
        name: String? = nil,
        comment: String? = nil,
        source: WorkoutSource = .native
    ) -> RawWorkout {
        let now = Date.now
        return RawWorkout(
            id: .init(),
            type: .running,
            distance: 1000,
            startDate: now.addingTimeInterval(-3600),
            endDate: now,
            energy: nil,
            repetitions: nil,
            isRace: false,
            name: name,
            comment: comment,
            creationDate: now,
            lastEditDate: now,
            source: source
        )
    }
}
