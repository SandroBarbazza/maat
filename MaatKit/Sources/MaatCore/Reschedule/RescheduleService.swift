import Foundation

/// Umplanung über den aktuellen Planungsstand.
///
/// `plan` rechnet nur und schreibt nichts. `apply` schreibt ausschliesslich die ausgewählten Vorschläge:
/// je Vorschlag wird der Termin frisch gelesen; weicht sein Intervall von `old` ab, gilt er als veraltet
/// und bleibt unverändert. Geschrieben werden nur Beginn und Ende, nur dieses Vorkommen.
public actor RescheduleService: Rescheduling {
    private let reading: any PlanningReading
    private let apple: any AppleDataPort
    private let settings: PlanningSettings
    private let clock: any MaatClock
    private let ids: any IDGenerating

    public init(
        reading: any PlanningReading,
        apple: any AppleDataPort,
        settings: PlanningSettings,
        clock: any MaatClock,
        ids: any IDGenerating
    ) {
        self.reading = reading
        self.apple = apple
        self.settings = settings
        self.clock = clock
        self.ids = ids
    }

    public func plan(_ request: MoveRequest) async throws -> ReschedulePlan {
        let snapshot = await reading.snapshot()
        return RescheduleEngine.plan(
            request,
            in: snapshot,
            settings: settings,
            calendar: clock.calendar,
            ids: ids
        )
    }

    public func apply(_ plan: ReschedulePlan, selected: Set<MaatID>) async throws -> ApplyResult {
        var applied: [MaatID] = []
        var failed: [MaatID: MaatError] = [:]
        var handled = Set<MaatID>()
        var currentSnapshot: PlanningSnapshot?

        for change in plan.changes where selected.contains(change.id) {
            guard handled.insert(change.id).inserted else {
                continue
            }

            let key: AppleItemKey
            switch change.item {
            case .apple(let appleKey):
                key = appleKey
            case .record(let recordID):
                let snapshot: PlanningSnapshot
                if let currentSnapshot {
                    snapshot = currentSnapshot
                } else {
                    snapshot = await reading.snapshot()
                    currentSnapshot = snapshot
                }
                guard let resolved = Self.eventKey(for: recordID, in: snapshot) else {
                    failed[change.id] = .notFound("Termin des Vorschlags nicht gefunden")
                    continue
                }
                key = resolved
            }

            let current: AppleEvent?
            do {
                current = try await apple.event(for: key)
            } catch {
                failed[change.id] = Self.maatError(error, fallback: .unavailable("Termin konnte nicht gelesen werden"))
                continue
            }
            guard let current else {
                failed[change.id] = .notFound("Termin des Vorschlags nicht gefunden")
                continue
            }
            guard Self.sameTime(current.start, change.old.start), Self.sameTime(current.end, change.old.end) else {
                failed[change.id] = .stale("Termin wurde seit dem Plan verändert")
                continue
            }

            var patch = EventPatch()
            patch.start = .set(change.new.start)
            patch.end = .set(change.new.end)
            do {
                _ = try await apple.updateEvent(key, patch: patch, span: .thisOccurrence)
                applied.append(change.id)
            } catch {
                failed[change.id] = Self.maatError(error, fallback: .saveFailed("Termin konnte nicht gespeichert werden"))
            }
        }

        return ApplyResult(applied: applied, failed: failed)
    }

    /// Apple-Schlüssel eines maat-Eintrags im aktuellen Planungsstand.
    private static func eventKey(for recordID: MaatID, in snapshot: PlanningSnapshot) -> AppleItemKey? {
        let item = snapshot.items.first { $0.id == .record(recordID) }
            ?? snapshot.items.first { $0.record?.id == recordID }
        guard let item else {
            return nil
        }
        if let event = item.event {
            return event.key
        }
        if let record = item.record, record.ref.entity == .event {
            return record.ref
        }
        return nil
    }

    /// Gleicher Zeitpunkt (unter einer Millisekunde Abweichung).
    private static func sameTime(_ lhs: Date, _ rhs: Date) -> Bool {
        abs(lhs.timeIntervalSince(rhs)) < 0.001
    }

    private static func maatError(_ error: any Error, fallback: MaatError) -> MaatError {
        (error as? MaatError) ?? fallback
    }
}
