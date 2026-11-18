import Foundation
import GameplayKit

struct SeededGenerator: RandomNumberGenerator {

    private let source: GKMersenneTwisterRandomSource

    init(seed: UInt64) {
        source = GKMersenneTwisterRandomSource(seed: seed)
    }

    mutating func next() -> UInt64 {
        UInt64(UInt32(truncatingIfNeeded: source.nextInt())) << 32 | UInt64(UInt32(truncatingIfNeeded: source.nextInt()))
    }
}
