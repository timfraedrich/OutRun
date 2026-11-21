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
@preconcurrency import SwiftData

enum ModelSchemaV2_1_0: VersionedSchema {

    static let versionIdentifier = Schema.Version(2, 1, 0)
    static let models: [any PersistentModel.Type] = [
        User.self,
        Workout.self,
        WorkoutRouteDataSample.self,
        WorkoutHeartRateDataSample.self,
        WorkoutPause.self,
        WorkoutEvent.self,
        SyncServiceMapping.self,
        SyncServiceState.self,
    ]
}
