import Foundation

/// Fehlerantwort eines Werkzeugs (C12). Texte nennen nie Inhalte, Titel oder Kennungen.
struct ToolFailure: Error, Sendable {
    enum Code: String, Sendable {
        case notAllowed = "not_allowed"
        case invalidInput = "invalid_input"
        case unknownID = "unknown_id"
        case unavailable
    }

    var code: Code
    var message: String

    static let notAllowed = ToolFailure(code: .notAllowed, message: "Diese Aktion ist nicht freigegeben.")
    static let invalidInput = ToolFailure(code: .invalidInput, message: "Die Eingabe entspricht nicht dem Schema.")
    static let unknownID = ToolFailure(code: .unknownID, message: "Unbekannte oder nicht freigegebene Kennung.")
    static let unavailable = ToolFailure(code: .unavailable, message: "maat kann die Anfrage gerade nicht ausführen.")

    static func invalid(_ message: String) -> ToolFailure {
        ToolFailure(code: .invalidInput, message: message)
    }

    static func denied(_ message: String) -> ToolFailure {
        ToolFailure(code: .notAllowed, message: message)
    }

    var outcome: ToolOutcome {
        ToolOutcome(
            content: .object([
                "error": .object([
                    "code": .string(code.rawValue),
                    "message": .string(message),
                ]),
            ]),
            isError: true,
            sourceTags: []
        )
    }
}

/// Handles für Einträge und Quellen (L23): kurz, nicht sprechend, stabil für die Lebensdauer des
/// Gateways. Ein Eintrags-Handle kennt die Identitäten des Eintrags (Datensatz-ID, lokale
/// Kennung mit Vorkommen); nach aussen erscheint nur das Handle. Gehört allein dem Gateway-Actor.
final class HandleTable {
    private var nextEntry = 1
    private var nextSource = 1
    private var entryByAlias: [String: String] = [:]
    private var aliasesByEntry: [String: Set<String>] = [:]
    private var sourceByCalendar: [String: String] = [:]
    private var calendarBySource: [String: String] = [:]

    /// Handle eines Eintrags; bekannte Identitäten behalten ihr Handle, neue werden ergänzt.
    func entryHandle(aliases: Set<String>) -> String {
        let ordered = aliases.sorted()
        let handle: String
        if let existing = ordered.lazy.compactMap({ self.entryByAlias[$0] }).first {
            handle = existing
        } else {
            handle = "h" + String(nextEntry)
            nextEntry += 1
        }
        for alias in ordered where entryByAlias[alias] == nil {
            entryByAlias[alias] = handle
            aliasesByEntry[handle, default: []].insert(alias)
        }
        return handle
    }

    func entryHandle(for item: PlanItem) -> String {
        entryHandle(aliases: EntryMatch.aliases(of: item))
    }

    func aliases(forEntry handle: String) -> Set<String>? {
        aliasesByEntry[handle]
    }

    func sourceHandle(_ calendarID: String) -> String {
        if let existing = sourceByCalendar[calendarID] {
            return existing
        }
        let handle = "s" + String(nextSource)
        nextSource += 1
        sourceByCalendar[calendarID] = handle
        calendarBySource[handle] = calendarID
        return handle
    }

    func calendarID(forSource handle: String) -> String? {
        calendarBySource[handle]
    }
}

/// Bereits gegen das Schema geprüfte Eingabe.
struct ToolInput {
    let values: [String: JSONValue]

    func has(_ key: String) -> Bool {
        values[key] != nil
    }

    func isNull(_ key: String) -> Bool {
        if case .null? = values[key] { return true }
        return false
    }

    func string(_ key: String) -> String? {
        if case .string(let text)? = values[key] { return text }
        return nil
    }

    func integer(_ key: String) -> Int? {
        if case .number(let number)? = values[key] { return ToolCatalog.integer(number) }
        return nil
    }

    func bool(_ key: String) -> Bool? {
        if case .bool(let value)? = values[key] { return value }
        return nil
    }

    func array(_ key: String) -> [JSONValue]? {
        if case .array(let items)? = values[key] { return items }
        return nil
    }

    func object(_ key: String) -> ToolInput? {
        if case .object(let object)? = values[key] { return ToolInput(values: object) }
        return nil
    }

    func requiredString(_ key: String) throws -> String {
        guard let text = string(key) else { throw ToolFailure.invalidInput }
        return text
    }

    /// Tag `YYYY-MM-DD`; fehlt das Feld: `nil`; ungültig: `invalid_input`.
    func day(_ key: String) throws -> DayKey? {
        guard let text = string(key) else { return nil }
        guard let day = DayKey(iso: text) else {
            throw ToolFailure.invalid("Ungültiger Tag in «\(key)»; erwartet YYYY-MM-DD.")
        }
        return day
    }

    /// ISO-Zeit mit Zeitzone; fehlt das Feld: `nil`; ungültig: `invalid_input`.
    func time(_ key: String) throws -> Date? {
        guard let text = string(key) else { return nil }
        guard let date = ToolFormat.parseTime(text) else {
            throw ToolFailure.invalid("Ungültige Zeit in «\(key)»; erwartet ISO 8601 mit Zeitzone.")
        }
        return date
    }

    /// Titel ohne Rand-Leerraum; leer: `invalid_input`.
    func title(_ key: String) throws -> String? {
        guard let text = string(key) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ToolFailure.invalid("Der Titel darf nicht leer sein.")
        }
        guard trimmed.count <= ToolCatalog.maxTitleLength else {
            throw ToolFailure.invalid("Der Titel darf höchstens 500 Zeichen lang sein.")
        }
        return trimmed
    }

    func priority(_ key: String) throws -> Int? {
        guard has(key) else { return nil }
        guard let value = integer(key), (0...9).contains(value) else {
            throw ToolFailure.invalid("Die Priorität muss zwischen 0 und 9 liegen.")
        }
        return value
    }
}
