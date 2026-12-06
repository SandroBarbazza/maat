import Foundation

/// Feldweise Änderung: `.keep` lässt das Feld unverändert, `.set` setzt den Wert
/// (bei optionalem Typ auch `nil`).
public enum FieldChange<Value: Sendable & Equatable & Codable>: Sendable, Equatable, Codable {
    case keep
    case set(Value)

    private enum CodingKeys: String, CodingKey {
        case change
        case value
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let change = try container.decode(String.self, forKey: .change)
        switch change {
        case "keep":
            self = .keep
        case "set":
            self = .set(try container.decode(Value.self, forKey: .value))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .change,
                in: container,
                debugDescription: "Unbekannte Änderungsart: \(change)"
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .keep:
            try container.encode("keep", forKey: .change)
        case .set(let value):
            try container.encode("set", forKey: .change)
            try container.encode(value, forKey: .value)
        }
    }
}
