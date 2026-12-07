import Foundation

/// Werkzeugkatalog für Chat und MCP (C12, L23). Der Katalog enthält kein Werkzeug zum Bestätigen,
/// Abbrechen oder Löschen; schreibende Werkzeuge erzeugen nur Vorschläge.
enum ToolName: String, CaseIterable, Sendable {
    case getContext = "maat_get_context"
    case listSources = "maat_list_sources"
    case listDeadlines = "maat_list_deadlines"
    case findFreeSlots = "maat_find_free_slots"
    case listAgenda = "maat_list_agenda"
    case listTasks = "maat_list_tasks"
    case listAreas = "maat_list_areas"
    case getTimeReport = "maat_get_time_report"
    case proposeCreateTask = "maat_propose_create_task"
    case proposeCreateEvent = "maat_propose_create_event"
    case proposeUpdateTask = "maat_propose_update_task"
    case proposeUpdateEvent = "maat_propose_update_event"
    case proposeMoveBlocks = "maat_propose_move_blocks"
    case getProposalStatus = "maat_get_proposal_status"
}

/// Typ eines Eingabefelds. Daraus entstehen das JSON-Schema und die Prüfung; beide stimmen damit
/// überein.
indirect enum ToolFieldType: Sendable {
    case string
    case nullableString
    case integer
    case boolean
    case enumeration([String])
    case stringArray
    case integerArray
    case object([ToolField])
    case objectArray([ToolField])
}

struct ToolField: Sendable {
    var name: String
    var type: ToolFieldType
    var isRequired: Bool
    var description: String

    init(_ name: String, _ type: ToolFieldType, required: Bool = false, _ description: String) {
        self.name = name
        self.type = type
        self.isRequired = required
        self.description = description
    }
}

struct ToolDefinition: Sendable {
    var name: ToolName
    var description: String
    var fields: [ToolField]
    var isWrite: Bool
    /// Mindestens eine dieser Freigaben; leer = immer verfügbar.
    var requires: Set<ModelAction>

    /// Gelistet und aufrufbar, wenn mindestens eine benötigte Freigabe gesetzt ist.
    func isAvailable(under policy: ModelAccessPolicy) -> Bool {
        requires.isEmpty || !requires.isDisjoint(with: policy.allowedActions)
    }

    var spec: ToolSpec {
        ToolSpec(
            name: name.rawValue,
            description: description,
            inputSchema: ToolCatalog.schema(fields),
            isWrite: isWrite,
            requires: requires
        )
    }
}

enum ToolCatalog {
    static let proposeActions: Set<ModelAction> = [.proposeCreate, .proposeUpdate, .proposeComplete, .proposeMove]

    static let definitions: [ToolDefinition] = [
        ToolDefinition(
            name: .getContext,
            description: "Liefert aktuelle Zeit, heutiges Datum, Zeitzone und Wochenbeginn. Enthält keine Nutzerdaten.",
            fields: [],
            isWrite: false,
            requires: []
        ),
        ToolDefinition(
            name: .listSources,
            description: "Listet die freigegebenen Kalender und Erinnerungslisten mit ihrem Handle. Das Handle dient als calendar_id bzw. list_id.",
            fields: [],
            isWrite: false,
            requires: [.readEvents, .readReminders]
        ),
        ToolDefinition(
            name: .listDeadlines,
            description: "Fristen und fällige Aufgaben eines lokalen Tages aus freigegebenen Quellen.",
            fields: [
                ToolField("day", .string, required: true, "Tag im Format YYYY-MM-DD."),
            ],
            isWrite: false,
            requires: [.readReminders]
        ),
        ToolDefinition(
            name: .findFreeSlots,
            description: "Freie Zeitfenster im Zeitraum innerhalb des Tagesfensters, nur mit Beginn, Ende und Minuten.",
            fields: [
                ToolField("from", .string, required: true, "Beginn, ISO 8601 mit Zeitzone."),
                ToolField("to", .string, required: true, "Ende, ISO 8601 mit Zeitzone."),
                ToolField("min_minutes", .integer, required: true, "Mindestdauer eines Fensters in Minuten."),
            ],
            isWrite: false,
            requires: [.readFreeBusy]
        ),
        ToolDefinition(
            name: .listAgenda,
            description: "Termine und fällige Aufgaben von from bis to (Tage, einschliesslich, höchstens 31), ohne Notizen und Ort.",
            fields: [
                ToolField("from", .string, required: true, "Erster Tag, YYYY-MM-DD."),
                ToolField("to", .string, required: true, "Letzter Tag, YYYY-MM-DD."),
            ],
            isWrite: false,
            requires: [.readEvents, .readReminders]
        ),
        ToolDefinition(
            name: .listTasks,
            description: "Aufgaben aus freigegebenen Listen, optional gefiltert nach Bereich, Status und Fälligkeit vor einem Tag.",
            fields: [
                ToolField("area", .string, "ID eines Bereichs aus maat_list_areas."),
                ToolField("status", .enumeration(["open", "in_progress", "blocked", "done"]), "Kanban-Status."),
                ToolField("due_before", .string, "Nur Aufgaben mit Fälligkeit vor diesem Tag, YYYY-MM-DD."),
            ],
            isWrite: false,
            requires: [.readReminders]
        ),
        ToolDefinition(
            name: .listAreas,
            description: "Listet die Bereiche mit ID und Namen.",
            fields: [],
            isWrite: false,
            requires: [.readAreas]
        ),
        ToolDefinition(
            name: .getTimeReport,
            description: "Gebuchte Arbeitszeit im Zeitraum je Aufgabe und Bereich.",
            fields: [
                ToolField("from", .string, required: true, "Beginn, ISO 8601 mit Zeitzone."),
                ToolField("to", .string, required: true, "Ende, ISO 8601 mit Zeitzone."),
                ToolField("area", .string, "ID eines Bereichs aus maat_list_areas."),
            ],
            isWrite: false,
            requires: [.readTime]
        ),
        ToolDefinition(
            name: .proposeCreateTask,
            description: "Schlägt eine neue Aufgabe vor. Der Nutzer bestätigt sie in der maat-App; bis dahin ändert sich nichts.",
            fields: [
                ToolField("title", .string, required: true, "Titel."),
                ToolField("due", .string, "Fälligkeit: YYYY-MM-DD oder ISO 8601 mit Zeitzone."),
                ToolField("list_id", .string, "Handle einer Liste aus maat_list_sources."),
                ToolField("area", .string, "ID eines Bereichs."),
                ToolField("notes", .string, "Notizen."),
                ToolField("priority", .integer, "Priorität 0 (keine) bis 9."),
                ToolField("estimate_minutes", .integer, "Geschätzter Aufwand in Minuten."),
                ToolField("recurrence", .object([
                    ToolField("mode", .enumeration(["calendar", "after_completion"]), required: true, "Nach Kalender oder ab Erledigung."),
                    ToolField("frequency", .enumeration(["daily", "weekly", "monthly", "yearly"]), required: true, "Häufigkeit."),
                    ToolField("interval", .integer, required: true, "Intervall, mindestens 1."),
                    ToolField("weekdays", .integerArray, "Wochentage 1 (Sonntag) bis 7 (Samstag), nur bei mode calendar."),
                ]), "Wiederholung."),
            ],
            isWrite: true,
            requires: [.proposeCreate]
        ),
        ToolDefinition(
            name: .proposeCreateEvent,
            description: "Schlägt einen neuen Termin vor. Der Nutzer bestätigt ihn in der maat-App; bis dahin ändert sich nichts.",
            fields: [
                ToolField("title", .string, required: true, "Titel."),
                ToolField("start", .string, required: true, "Beginn, ISO 8601 mit Zeitzone."),
                ToolField("end", .string, required: true, "Ende, ISO 8601 mit Zeitzone."),
                ToolField("calendar_id", .string, "Handle eines Kalenders aus maat_list_sources."),
                ToolField("area", .string, "ID eines Bereichs."),
                ToolField("work_block", .boolean, "Arbeitsblock."),
                ToolField("task_ids", .stringArray, "Handles von Aufgaben für die Checkliste des Blocks."),
                ToolField("notes", .string, "Notizen."),
                ToolField("location", .string, "Ort."),
            ],
            isWrite: true,
            requires: [.proposeCreate]
        ),
        ToolDefinition(
            name: .proposeUpdateTask,
            description: "Schlägt Änderungen an einer Aufgabe vor; completed setzt den Erledigt-Status. Der Nutzer bestätigt in der maat-App.",
            fields: [
                ToolField("id", .string, required: true, "Handle der Aufgabe."),
                ToolField("title", .string, "Neuer Titel."),
                ToolField("due", .nullableString, "Neue Fälligkeit: YYYY-MM-DD, ISO 8601 mit Zeitzone oder null zum Entfernen."),
                ToolField("notes", .nullableString, "Neue Notizen oder null zum Entfernen."),
                ToolField("priority", .integer, "Priorität 0 bis 9."),
                ToolField("completed", .boolean, "Erledigt."),
            ],
            isWrite: true,
            requires: [.proposeUpdate, .proposeComplete]
        ),
        ToolDefinition(
            name: .proposeUpdateEvent,
            description: "Schlägt Änderungen an einem Termin vor. Der Nutzer bestätigt in der maat-App.",
            fields: [
                ToolField("id", .string, required: true, "Handle des Termins."),
                ToolField("title", .string, "Neuer Titel."),
                ToolField("start", .string, "Neuer Beginn, ISO 8601 mit Zeitzone."),
                ToolField("end", .string, "Neues Ende, ISO 8601 mit Zeitzone."),
                ToolField("notes", .nullableString, "Neue Notizen oder null zum Entfernen."),
                ToolField("location", .nullableString, "Neuer Ort oder null zum Entfernen."),
                ToolField("span", .enumeration(["this", "this_and_future"]), "Reichweite bei Serien."),
            ],
            isWrite: true,
            requires: [.proposeUpdate]
        ),
        ToolDefinition(
            name: .proposeMoveBlocks,
            description: "Schlägt das Verschieben von Terminen vor; maat ergänzt nötige Folgeverschiebungen. Der Nutzer wählt und bestätigt in der maat-App.",
            fields: [
                ToolField("moves", .objectArray([
                    ToolField("id", .string, required: true, "Handle des Termins."),
                    ToolField("start", .string, required: true, "Neuer Beginn, ISO 8601 mit Zeitzone."),
                    ToolField("end", .string, "Neues Ende, ISO 8601 mit Zeitzone."),
                ]), required: true, "Verschiebungen."),
            ],
            isWrite: true,
            requires: [.proposeMove]
        ),
        ToolDefinition(
            name: .getProposalStatus,
            description: "Status eines eigenen Vorschlags und Ergebnisse je Aktion.",
            fields: [
                ToolField("proposal_id", .string, required: true, "proposal_id aus der Vorschlagsantwort."),
            ],
            isWrite: false,
            requires: proposeActions
        ),
    ]

    /// Exakte Namensgleichheit; keine Varianten.
    static func definition(named name: String) -> ToolDefinition? {
        definitions.first { $0.name.rawValue == name }
    }

    // MARK: Schema

    static func schema(_ fields: [ToolField]) -> JSONValue {
        var properties: [String: JSONValue] = [:]
        for field in fields {
            var property = fieldSchema(field.type)
            if case .object(var object) = property {
                object["description"] = .string(field.description)
                property = .object(object)
            }
            properties[field.name] = property
        }
        var schema: [String: JSONValue] = [
            "type": .string("object"),
            "properties": .object(properties),
            "additionalProperties": .bool(false),
        ]
        let required = fields.filter(\.isRequired).map { JSONValue.string($0.name) }
        if !required.isEmpty {
            schema["required"] = .array(required)
        }
        return .object(schema)
    }

    private static func fieldSchema(_ type: ToolFieldType) -> JSONValue {
        switch type {
        case .string:
            return .object(["type": .string("string")])
        case .nullableString:
            return .object(["type": .array([.string("string"), .string("null")])])
        case .integer:
            return .object(["type": .string("integer")])
        case .boolean:
            return .object(["type": .string("boolean")])
        case .enumeration(let values):
            return .object(["type": .string("string"), "enum": .array(values.map(JSONValue.string))])
        case .stringArray:
            return .object(["type": .string("array"), "items": .object(["type": .string("string")])])
        case .integerArray:
            return .object(["type": .string("array"), "items": .object(["type": .string("integer")])])
        case .object(let fields):
            return schema(fields)
        case .objectArray(let fields):
            return .object(["type": .string("array"), "items": schema(fields)])
        }
    }

    // MARK: Prüfung

    /// Prüft ein Eingabeobjekt gegen die Felder: nur bekannte Felder, Pflichtfelder vorhanden,
    /// Typen passend, verschachtelte Objekte ebenso. `nil` bei Abweichung.
    static func validate(_ object: [String: JSONValue], against fields: [ToolField]) -> [String: JSONValue]? {
        var known: [String: ToolField] = [:]
        for field in fields {
            known[field.name] = field
        }
        for (key, value) in object {
            guard let field = known[key], matches(value, field.type) else {
                return nil
            }
        }
        for field in fields where field.isRequired && object[field.name] == nil {
            return nil
        }
        return object
    }

    /// Obergrenzen der Eingabe: Zeichenketten, Titel (in `ToolInput.title`) und Listen.
    static let maxStringLength = 10_000
    static let maxTitleLength = 500
    static let maxArrayCount = 200

    private static func matches(_ value: JSONValue, _ type: ToolFieldType) -> Bool {
        if case .string(let text) = value, text.count > maxStringLength {
            return false
        }
        if case .array(let items) = value, items.count > maxArrayCount {
            return false
        }
        switch (type, value) {
        case (.string, .string):
            return true
        case (.nullableString, .string), (.nullableString, .null):
            return true
        case (.integer, .number(let number)):
            return integer(number) != nil
        case (.boolean, .bool):
            return true
        case (.enumeration(let values), .string(let text)):
            return values.contains(text)
        case (.stringArray, .array(let items)):
            return items.allSatisfy { item in
                if case .string(let text) = item { return text.count <= maxStringLength }
                return false
            }
        case (.integerArray, .array(let items)):
            return items.allSatisfy { item in
                if case .number(let number) = item { return integer(number) != nil }
                return false
            }
        case (.object(let fields), .object(let object)):
            return validate(object, against: fields) != nil
        case (.objectArray(let fields), .array(let items)):
            return items.allSatisfy { item in
                if case .object(let object) = item { return validate(object, against: fields) != nil }
                return false
            }
        default:
            return false
        }
    }

    /// Ganze Zahl in sicherem Bereich, sonst `nil`.
    static func integer(_ number: Double) -> Int? {
        guard number.isFinite, number.rounded() == number, abs(number) <= 1_000_000_000 else {
            return nil
        }
        return Int(number)
    }
}
