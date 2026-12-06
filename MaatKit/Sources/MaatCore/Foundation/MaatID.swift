import Foundation

/// Beständige fachliche Identität eines maat-Datensatzes (UUID).
public struct MaatID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let raw: UUID

    public init(_ raw: UUID = UUID()) {
        self.raw = raw
    }

    /// Die UUID-Zeichenkette.
    public var description: String {
        raw.uuidString
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let uuid = UUID(uuidString: text) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Ungültige MaatID: \(text)"
            )
        }
        self.raw = uuid
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw.uuidString)
    }
}

public protocol IDGenerating: Sendable {
    func next() -> MaatID
}

/// Erzeugt zufällige IDs (UUID Version 4).
public struct RandomIDGenerator: IDGenerating {
    public init() {}

    public func next() -> MaatID {
        MaatID()
    }
}
