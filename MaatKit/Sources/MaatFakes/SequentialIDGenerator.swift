import Foundation
import MaatCore

/// Deterministische IDs: 00000000-0000-0000-0000-000000000001, …0002, fortlaufend.
/// Jeder Generator beginnt bei 1.
public final class SequentialIDGenerator: IDGenerating, @unchecked Sendable {
    private let lock = NSLock()
    private var counter: UInt64 = 0

    public init() {}

    public func next() -> MaatID {
        let value: UInt64 = lock.withLock {
            counter &+= 1
            return counter
        }
        func byte(_ shift: UInt64) -> UInt8 {
            UInt8(truncatingIfNeeded: value >> shift)
        }
        let uuid = UUID(uuid: (
            0, 0, 0, 0, 0, 0, 0, 0,
            byte(56), byte(48), byte(40), byte(32), byte(24), byte(16), byte(8), byte(0)
        ))
        return MaatID(uuid)
    }
}
