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

public extension RandomAccessCollection {
    
    subscript(safeIndex index: Index?) -> Element? {
        guard let index, indices.contains(index) else { return nil }
        return self[index]
    }

    /// Finds the index of the element where the predicate is false and true for all elements up to it. This method assumes that the
    /// RandomAccessCollection is sorted and an element for which the predicate is false exists. The behavior is undefined if there is no
    /// such element.
    func binarySearch(predicate: (Element) -> Bool) -> Index {
        var low = startIndex, high = endIndex
        while low != high {
            let mid = index(low, offsetBy: distance(from: low, to: high) / 2)
            if predicate(self[mid]) {
                low = index(after: mid)
            } else {
                high = mid
            }
        }
        return low
    }
}
