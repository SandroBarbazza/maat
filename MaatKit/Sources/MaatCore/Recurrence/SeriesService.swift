import Foundation

/// Führt wiederkehrende Aufgaben nach (L15).
///
/// Ein Lauf: offene Erinnerungen einmal lesen (scheitert das, ändert sich nichts und das Ergebnis ist
/// `false`), fehlende Serien anlegen (Umfang 2.1), dann jede Serie einzeln in fester Reihenfolge
/// (nach Serien-ID) pflegen. Das Ergebnis ergibt sich aus dem tatsächlich Geschriebenen. Fehler beim
/// Schreiben in Apple verlassen `maintain` nie; ein Fehler des Speichers hält die übrigen Serien
/// nicht auf und wird am Ende als `MaatError.persistence` geworfen. Läufe derselben Instanz laufen
/// nacheinander.
public actor SeriesService: SeriesMaintaining {
    private let apple: any AppleDataPort
    private let store: any MaatStore
    private let clock: any MaatClock
    private let ids: any IDGenerating
    private let gate = AsyncSerialGate()

    public init(apple: any AppleDataPort, store: any MaatStore, clock: any MaatClock, ids: any IDGenerating) {
        self.apple = apple
        self.store = store
        self.clock = clock
        self.ids = ids
    }

    public func maintain() async throws -> Bool {
        try await gate.run { try await self.performMaintain() }
    }

    // MARK: Lauf

    private func performMaintain() async throws -> Bool {
        let reader = ReadOnlyAppleData(apple)
        let storeAccess = SeriesStoreAccess(store: store)

        let open: [AppleReminder]
        do {
            open = try await reader.reminders(ReminderQuery(includeIncomplete: true))
        } catch {
            return false
        }

        var changed = false
        var storeFailure: MaatError?

        do {
            if try await createMissingSeries(open: open, store: storeAccess) {
                changed = true
            }
        } catch {
            storeFailure = SeriesStoreAccess.failure(error).error
        }

        let allSeries: [RecurringSeries]
        do {
            allSeries = try await storeAccess.all(RecurringSeries.self)
        } catch {
            throw SeriesStoreAccess.failure(error).error
        }

        let registry = ItemRegistry(apple: reader, store: store, clock: clock, ids: ids)
        let resolver = SeriesCurrentResolver(reader: reader, registry: registry, store: storeAccess)
        let calendarFollower = CalendarSeriesFollower(
            reader: reader,
            resolver: resolver,
            store: storeAccess,
            clock: clock,
            ids: ids
        )
        let followUps = FollowUpSequence(
            resolver: resolver,
            creator: FollowUpReminderCreator(apple),
            store: storeAccess,
            clock: clock,
            ids: ids
        )

        for series in allSeries.sorted(by: { $0.id.description < $1.id.description }) {
            do {
                let seriesChanged: Bool
                switch series.recurrence {
                case .calendar(let rule):
                    seriesChanged = try await calendarFollower.maintain(series, rule: rule, open: open)
                case .afterCompletion(let interval):
                    seriesChanged = try await followUps.maintain(series, interval: interval, open: open)
                }
                if seriesChanged {
                    changed = true
                }
            } catch let failure as SeriesStoreFailure {
                storeFailure = storeFailure ?? failure.error
            } catch {
                // Lesefehler des Apple-Bestands: diese Serie ruht in diesem Lauf.
                continue
            }
        }

        if let storeFailure {
            throw storeFailure
        }
        return changed
    }

    /// Umfang 2.1: Eine offene Erinnerung mit Datensatz und nativer Regel, aber ohne Serie, erhält eine
    /// `RecurringSeries` (`.calendar(regel)`); der Datensatz erhält deren `seriesID`. Je Serie ein `apply`.
    private func createMissingSeries(open: [AppleReminder], store: SeriesStoreAccess) async throws -> Bool {
        var openByLocalID: [String: AppleReminder] = [:]
        for reminder in open where !reminder.isCompleted && openByLocalID[reminder.key.localID] == nil {
            openByLocalID[reminder.key.localID] = reminder
        }
        let existingSeries = try await store.all(RecurringSeries.self)
        let seriesIDs = Set(existingSeries.map(\.id))
        let currentItems = Set(existingSeries.compactMap(\.currentItemID))
        let records = try await store.all(ItemRecord.self)

        var changed = false
        var failure: SeriesStoreFailure?
        for record in records where record.ref.entity == .reminder && record.state == .linked {
            if let seriesID = record.seriesID, seriesIDs.contains(seriesID) { continue }
            guard !currentItems.contains(record.id),
                  let reminder = openByLocalID[record.ref.localID],
                  let rule = reminder.recurrence
            else { continue }
            let series = RecurringSeries(
                id: ids.next(),
                recurrence: .calendar(rule),
                currentItemID: record.id,
                currentDue: reminder.due
            )
            var updated = record
            updated.seriesID = series.id
            do {
                try await store.apply([.upsert(updated), .upsert(series)])
                changed = true
            } catch {
                failure = failure ?? SeriesStoreAccess.failure(error)
            }
        }
        if let failure {
            throw failure
        }
        return changed
    }
}
