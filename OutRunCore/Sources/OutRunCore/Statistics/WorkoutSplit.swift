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

public struct WorkoutSplit: Equatable, Sendable {

    public var number: Int
    public var distance: Double
    public var activeDuration: TimeInterval
    public var isComplete: Bool

    public init(number: Int, distance: Double, activeDuration: TimeInterval, isComplete: Bool) {
        self.number = number
        self.distance = distance
        self.activeDuration = activeDuration
        self.isComplete = isComplete
    }
}
