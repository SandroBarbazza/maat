import Foundation

/// Ergebnis der Auflösung einer Referenz (L10).
enum LinkResolution: Sendable, Equatable {
    case linked(AppleEntry)
    /// Mehrere Kandidaten; Referenz und maat-Daten bleiben.
    case ambiguous([AppleEntry])
    /// Kalender der Referenz nicht unter den verfügbaren Kalendern.
    case unavailable
    /// Positiver Löschbeleg: Kalender verfügbar, Zugriff vorhanden, Lesen gelungen, weder lokale
    /// noch externe Kennung (bei Serieninstanzen: das Vorkommen) auffindbar.
    case deleted
}

/// Löst die Referenz eines `ItemRecord` gegen den Apple-Bestand auf (L10).
///
/// Voraussetzung: Vollzugriff auf die Art der Referenz und die verfügbaren Kalender dieser Art sind
/// bekannt. Jeder Fehler des Ports wird weitergereicht; der Aufrufer ändert dann keinen Zustand.
struct LinkResolver: Sendable {
    let apple: any AppleDataPort
    /// Kennungen der verfügbaren Kalender der Art der Referenz.
    let availableCalendarIDs: Set<String>
    /// Bereits gelesener Bestand nach Identität; leer, wenn nur direkt abgerufen wird.
    let loaded: [EntryIdentity: AppleEntry]

    init(apple: any AppleDataPort, availableCalendarIDs: Set<String>, loaded: [EntryIdentity: AppleEntry] = [:]) {
        self.apple = apple
        self.availableCalendarIDs = availableCalendarIDs
        self.loaded = loaded
    }

    /// Alle Schritte für eine einzelne Referenz. `isClaimed` meldet Einträge, die ein anderer aktiver
    /// Datensatz über seine lokale Kennung trägt; sie zählen bei der Suche über die externe Kennung
    /// nicht (lokaler Treffer vor externem Treffer über alle Datensätze, L10).
    func resolve(
        _ ref: AppleItemKey,
        isClaimed: (AppleEntry) async throws -> Bool
    ) async throws -> LinkResolution {
        if let hit = try await localHit(ref) {
            return .linked(hit)
        }
        return try await resolveWithoutLocalHit(ref, isClaimed: isClaimed)
    }

    /// 1. Lokale Kennung (bei Serieninstanz mit Vorkommensdatum): Bestand, sonst direkter Abruf.
    func localHit(_ ref: AppleItemKey) async throws -> AppleEntry? {
        guard let hit = try await entry(at: ref), matchesOccurrence(hit, of: ref) else { return nil }
        return hit
    }

    /// Schritte 2 und 3 für eine Referenz ohne lokalen Treffer.
    func resolveWithoutLocalHit(
        _ ref: AppleItemKey,
        isClaimed: (AppleEntry) async throws -> Bool
    ) async throws -> LinkResolution {
        // 2. Externe Kennung, nur Treffer in derselben Quelle, ohne Einträge anderer Datensätze.
        if let externalID = ref.externalID, !externalID.isEmpty {
            let keys = try await apple.keys(withExternalID: externalID, entity: ref.entity)
            var candidates: [AppleEntry] = []
            var seen = Set<EntryIdentity>()
            for hitKey in keys where hitKey.entity == ref.entity && hitKey.sourceID == ref.sourceID {
                var probe = hitKey
                if ref.entity == .event, let occurrenceDate = ref.occurrenceDate {
                    // Nur das Vorkommen der Referenz zählt, nie ein anderes Vorkommen der Serie.
                    probe.occurrenceDate = occurrenceDate
                }
                guard let candidate = try await entry(at: probe),
                      matchesOccurrence(candidate, of: ref),
                      candidate.key.sourceID == ref.sourceID,
                      seen.insert(candidate.identity).inserted
                else { continue }
                if try await isClaimed(candidate) {
                    continue
                }
                candidates.append(candidate)
            }
            if candidates.count > 1 {
                let sameCalendar = candidates.filter { $0.calendarID == ref.calendarID }
                if !sameCalendar.isEmpty {
                    candidates = sameCalendar
                }
            }
            if candidates.count > 1 {
                let sameOccurrence = candidates.filter { $0.key.occurrenceDate == ref.occurrenceDate }
                if !sameOccurrence.isEmpty {
                    candidates = sameOccurrence
                }
            }
            if candidates.count == 1, let only = candidates.first {
                return .linked(only)
            }
            if candidates.count > 1 {
                return .ambiguous(candidates.sorted { PlanOrdering.entryPrecedes($0, $1) })
            }
        }

        // 3. Kein Treffer: nur bei verfügbarem Kalender ein Löschbeleg.
        guard availableCalendarIDs.contains(ref.calendarID) else {
            return .unavailable
        }
        return .deleted
    }

    /// Die nachgeführte Referenz zu einem Treffer: aktuelle Kennungen, Kalender und Quelle; eine
    /// Serieninstanz behält ihr Vorkommensdatum, eine fehlende externe Kennung die bisherige.
    /// Ist der Treffer ein Einzeltermin (kein Vorkommensdatum, keine Regel), entfällt das
    /// Vorkommensdatum: der Datensatz folgt dann dem Einzeltermin über seine Kennungen.
    static func updatedRef(_ ref: AppleItemKey, to entry: AppleEntry) -> AppleItemKey {
        var key = entry.key
        if ref.entity == .event, let occurrenceDate = ref.occurrenceDate {
            let isSingleEvent = entry.key.occurrenceDate == nil && entry.recurrence == nil
            key.occurrenceDate = isSingleEvent ? nil : occurrenceDate
        }
        if key.externalID == nil || key.externalID?.isEmpty == true {
            key.externalID = ref.externalID
        }
        return key
    }

    private func entry(at key: AppleItemKey) async throws -> AppleEntry? {
        if let hit = loaded[EntryIdentity(key)] {
            return hit
        }
        return try await lookupEntry(key, apple: apple)
    }

    /// Art stimmt; eine Serieninstanz verlangt genau ihr Vorkommen. Ist aus der Serie ein
    /// Einzeltermin geworden, zählt er nur, wenn er am Vorkommensdatum beginnt.
    private func matchesOccurrence(_ entry: AppleEntry, of ref: AppleItemKey) -> Bool {
        guard entry.entity == ref.entity else { return false }
        guard ref.entity == .event, let occurrenceDate = ref.occurrenceDate else { return true }
        if let entryOccurrence = entry.key.occurrenceDate {
            return entryOccurrence == occurrenceDate
        }
        if case .event(let event) = entry, event.recurrence == nil {
            return event.start == occurrenceDate
        }
        return false
    }
}
