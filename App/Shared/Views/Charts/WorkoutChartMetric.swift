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

import SwiftUI

enum WorkoutChartMetric: CaseIterable, Hashable {
    
    case speed, altitude, heartRate
#if DEBUG
    case uncertainty
#endif

    var localized: String {
        switch self {
        case .altitude: .init(localized: "altitude")
        case .speed: .init(localized: "speed")
        case .heartRate: .init(localized: "heart_rate")
#if DEBUG
        case .uncertainty: "Uncertainty"
#endif
        }
    }
}
