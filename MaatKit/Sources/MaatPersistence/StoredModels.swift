import Foundation
import SwiftData

// SwiftData-Schema der maat-Daten (L4). Einziger Schemabesitzer ist `MaatPersistence`.
// Gespeichert werden Art, ID und JSON-Nutzlast, damit das Schema stabil bleibt,
// wenn die Fachtypen in `MaatCore` wachsen.

/// Ein maat-Datensatz: `kind` ist `RecordKind.rawValue`, `payload` das JSON des Datensatzes.
@Model
final class StoredRecord {
    #Unique<StoredRecord>([\.kind, \.recordID])
    #Index<StoredRecord>([\.kind], [\.kind, \.recordID])

    var kind: String
    var recordID: UUID
    var payload: Data
    var updatedAt: Date
    var logicalTime: Int64

    init(kind: String, recordID: UUID, payload: Data, updatedAt: Date, logicalTime: Int64) {
        self.kind = kind
        self.recordID = recordID
        self.payload = payload
        self.updatedAt = updatedAt
        self.logicalTime = logicalTime
    }
}

/// Ein Eintrag im Änderungsjournal (L33). `payload` ist bei Löschungen `nil`.
@Model
final class StoredChange {
    @Attribute(.unique) var sequence: Int64
    var kind: String
    var recordID: UUID
    var isDelete: Bool
    var payload: Data?
    var changedAt: Date
    var deviceID: String
    var logicalTime: Int64

    init(
        sequence: Int64,
        kind: String,
        recordID: UUID,
        isDelete: Bool,
        payload: Data?,
        changedAt: Date,
        deviceID: String,
        logicalTime: Int64
    ) {
        self.sequence = sequence
        self.kind = kind
        self.recordID = recordID
        self.isDelete = isDelete
        self.payload = payload
        self.changedAt = changedAt
        self.deviceID = deviceID
        self.logicalTime = logicalTime
    }
}

/// Schlüssel-Wert-Paar für Geräte-ID, logische Uhr und nächste Folgenummer.
@Model
final class StoredMeta {
    @Attribute(.unique) var key: String
    var value: String

    init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

/// Schlüssel der `StoredMeta`-Einträge.
enum StoredMetaKey {
    static let deviceID = "deviceID"
    static let logicalClock = "logicalClock"
    static let nextSequence = "nextSequence"
}
