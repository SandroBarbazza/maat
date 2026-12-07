import Foundation

/// Lädt Apple- und maat-Daten zu einem `PlanningSnapshot` und gleicht dabei jede gespeicherte
/// Verknüpfung mit dem Apple-Bestand ab (L10, L11, L18, L36).
///
/// - Ladevorgänge laufen nacheinander; Signale während eines Ladevorgangs führen zu genau einem
///   Folgeladen. Ein Ladevorgang ohne Änderung schreibt nichts und meldet nichts.
/// - Fehlender Zugriff ist kein Fehler. Ein Fehler beim Lesen aus Apple ergibt `.loadFailed`; die
///   zuletzt bekannten Einträge dieser Art bleiben, kein Datensatz dieser Art ändert den Zustand.
/// - `refresh()` und `setWindow` werfen nur bei Fehlern des Speichers; der vorherige Stand bleibt.
public actor PlanningEngine: PlanningReading {
    private let apple: any AppleDataPort
    private let store: any MaatStore
    private let clock: any MaatClock
    private let ids: any IDGenerating
    private let series: (any SeriesMaintaining)?

    private var current: PlanningSnapshot = .empty
    private var hasLoaded = false
    /// Mit `setWindow` angefragter Zeitraum; gilt bis zum nächsten `setWindow`.
    private var requestedWindow: DateInterval?
    /// Letzter erfolgreich gelesener Bestand je Art.
    private var stockCache: [AppleEntity: KindStock] = [:]
    /// Erstes Feststellen des Fehlens mit allen Belegen je Datensatz (E15); nur im Arbeitsspeicher.
    private var firstMisses: [MaatID: Date] = [:]

    private var subscribers: [Int: AsyncStream<PlanningSnapshot>.Continuation] = [:]
    private var subscriberCounter = 0

    private var started = false
    private var listeners: [Task<Void, Never>] = []
    private var loadTail: Task<Void, Never>?
    private var signalLoadQueued = false

    public init(
        apple: any AppleDataPort,
        store: any MaatStore,
        clock: any MaatClock,
        ids: any IDGenerating,
        series: (any SeriesMaintaining)?
    ) {
        self.apple = apple
        self.store = store
        self.clock = clock
        self.ids = ids
        self.series = series
    }

    deinit {
        for listener in listeners {
            listener.cancel()
        }
        for continuation in subscribers.values {
            continuation.finish()
        }
    }

    /// Abonniert Apple- und Store-Änderungen (einmal) und lädt erstmals.
    public func start() async {
        guard !started else { return }
        started = true
        let appleChanges = await apple.changes()
        let storeChanges = await store.changes()
        listeners.append(Task { [weak self] in
            for await _ in appleChanges {
                guard let self else { return }
                await self.handleSignal()
            }
        })
        listeners.append(Task { [weak self] in
            for await _ in storeChanges {
                guard let self else { return }
                await self.handleSignal()
            }
        })
        _ = try? await enqueueLoad()
    }

    public func snapshot() async -> PlanningSnapshot {
        if !hasLoaded {
            _ = try? await enqueueLoad()
        }
        if !hasLoaded {
            var snapshot = current
            for entity in AppleEntity.allCases {
                snapshot.access[entity] = await apple.accessState(for: entity)
            }
            return snapshot
        }
        return current
    }

    public func refresh() async throws -> PlanningSnapshot {
        try await enqueueLoad()
    }

    public func setWindow(_ interval: DateInterval) async throws -> PlanningSnapshot {
        let previous = requestedWindow
        requestedWindow = interval
        do {
            return try await enqueueLoad()
        } catch {
            requestedWindow = previous
            throw error
        }
    }

    /// Eigener Strom je Aufruf; der Abonnent ist vor der Rückgabe registriert, ohne Anfangselement.
    public func updates() async -> AsyncStream<PlanningSnapshot> {
        let (stream, continuation) = AsyncStream<PlanningSnapshot>.makeStream(bufferingPolicy: .unbounded)
        subscriberCounter += 1
        let id = subscriberCounter
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    public func requestAccess(_ entity: AppleEntity) async throws -> AccessState {
        let state = try await apple.requestAccess(for: entity)
        _ = try? await enqueueLoad()
        return state
    }

    // MARK: Ablauf

    private func removeSubscriber(_ id: Int) {
        subscribers[id] = nil
    }

    /// Reiht einen Ladevorgang hinter den laufenden ein.
    private func enqueueLoad() async throws -> PlanningSnapshot {
        let previous = loadTail
        let task = Task { () async throws -> PlanningSnapshot in
            await previous?.value
            return try await self.performLoad()
        }
        loadTail = Task { _ = try? await task.value }
        return try await task.value
    }

    /// Ein Signal reiht höchstens ein noch nicht begonnenes Folgeladen ein.
    private func handleSignal() {
        guard !signalLoadQueued else { return }
        signalLoadQueued = true
        let previous = loadTail
        loadTail = Task {
            await previous?.value
            await self.runSignalLoad()
        }
    }

    private func runSignalLoad() async {
        signalLoadQueued = false
        _ = try? await performLoad()
    }

    private func publish(_ snapshot: PlanningSnapshot) -> PlanningSnapshot {
        if hasLoaded {
            var comparable = snapshot
            comparable.generatedAt = current.generatedAt
            if comparable == current {
                return current
            }
        }
        current = snapshot
        hasLoaded = true
        for id in subscribers.keys.sorted() {
            subscribers[id]?.yield(snapshot)
        }
        return snapshot
    }

    // MARK: Laden

    private func performLoad() async throws -> PlanningSnapshot {
        let now = clock.now()
        let window = loadWindow(now: now)
        var failures: [String] = []

        var maintainChanged = false
        if let series {
            do {
                maintainChanged = try await series.maintain()
            } catch {
                failures.append("Serienpflege fehlgeschlagen: \(Self.describe(error))")
            }
        }

        var records: PlanningRecords
        do {
            records = try await PlanningRecords.load(from: store)
        } catch {
            throw Self.storeError(error)
        }

        var access: [AppleEntity: AccessState] = [:]
        var defaults: [AppleEntity: String] = [:]
        var stocks: [AppleEntity: KindStock] = [:]
        var updates: [MaatID: PendingRecordUpdate] = [:]
        var newCache = stockCache
        var newMisses = firstMisses

        for entity in AppleEntity.allCases {
            let state = await apple.accessState(for: entity)
            access[entity] = state
            let kindRecords = Self.activeRecords(records.items, entity: entity)

            guard state == .fullAccess else {
                // Ohne Zugriff: unzugänglich, nur der Zustand ändert sich.
                for record in kindRecords where RecordUpdate.unavailable.applied(to: record, now: now) != nil {
                    updates[record.id] = PendingRecordUpdate(base: record.ref, update: .unavailable)
                }
                stocks[entity] = KindStock()
                newCache[entity] = nil
                for record in kindRecords {
                    newMisses[record.id] = nil
                }
                continue
            }

            // Standardziel: ohne Angabe oder bei Fehler fehlt der Eintrag; das Laden scheitert nicht.
            if let defaultID = try? await apple.defaultCalendarID(for: entity), !defaultID.isEmpty {
                defaults[entity] = defaultID
            }

            do {
                var read = try await readStock(entity, window: window, now: now)
                if maintainChanged {
                    read = try await readStock(entity, window: window, now: now)
                }
                let outcome = try await reconcile(kindRecords, entity: entity, with: read, now: now, firstMisses: firstMisses)
                for (id, update) in outcome.updates {
                    updates[id] = update
                }
                // Merkzustand: bleibt nur bei erneutem Fehlen ohne Bestätigung, sonst entfällt er.
                for record in kindRecords {
                    if outcome.provisionalMisses.contains(record.id) {
                        newMisses[record.id] = firstMisses[record.id] ?? now
                    } else {
                        newMisses[record.id] = nil
                    }
                }
                stocks[entity] = outcome.stock
                newCache[entity] = outcome.stock
            } catch {
                let what = entity == .event ? "Termine" : "Erinnerungen"
                failures.append("\(what) konnten nicht gelesen werden: \(Self.describe(error))")
                stocks[entity] = stockCache[entity] ?? KindStock()
                for record in kindRecords {
                    newMisses[record.id] = nil
                }
            }
        }

        if !updates.isEmpty {
            // Unmittelbar vor dem Schreiben frisch lesen und nur `ref`, `lastKnown` und `state`
            // übertragen; verschwundene oder inzwischen gelöschte Datensätze bleiben unberührt.
            // Trägt der frische Datensatz eine andere Referenz als die, auf der die Auflösung
            // beruht, entfällt die Änderung; er erscheint mit seinem gespeicherten Zustand, ohne
            // die Verknüpfung dieses Ladens, und das Änderungssignal löst den nächsten Abgleich aus.
            var writes: [ItemRecord] = []
            var current: [MaatID: ItemRecord] = [:]
            var gone = Set<MaatID>()
            var stale = Set<MaatID>()
            do {
                for id in updates.keys.sorted(by: { $0.description < $1.description }) {
                    guard let pending = updates[id] else { continue }
                    guard let fresh = try await store.get(ItemRecord.self, id: id) else {
                        gone.insert(id)
                        continue
                    }
                    current[id] = fresh
                    guard pending.fits(fresh) else {
                        stale.insert(id)
                        continue
                    }
                    if let merged = pending.update.applied(to: fresh, now: now) {
                        writes.append(merged)
                        current[id] = merged
                    }
                }
                if !writes.isEmpty {
                    try await store.apply(writes.map { RecordChange.upsert($0) })
                }
            } catch {
                throw Self.storeError(error)
            }
            // Übersprungene Datensätze: Verknüpfung dieses Ladens verwerfen; steht der Eintrag ihrer
            // neuen Referenz im gelesenen Bestand und sind sie verknüpft, tragen sie ihn.
            for id in stale.sorted(by: { $0.description < $1.description }) {
                for entity in AppleEntity.allCases {
                    stocks[entity]?.links[id] = nil
                    newCache[entity]?.links[id] = nil
                }
                guard let fresh = current[id], fresh.state == .linked else { continue }
                let identity = EntryIdentity(fresh.ref)
                let entity = fresh.ref.entity
                if stocks[entity]?.entries.contains(where: { $0.identity == identity }) == true {
                    stocks[entity]?.links[id] = identity
                }
            }
            for id in gone.union(stale) {
                newMisses[id] = nil
            }
            records.items = records.items.compactMap { record in
                gone.contains(record.id) ? nil : (current[record.id] ?? record)
            }
        }
        stockCache = newCache
        firstMisses = newMisses

        var snapshot = buildSnapshot(
            now: now,
            window: window,
            access: access,
            stocks: stocks,
            records: records,
            failures: failures
        )
        snapshot.defaultCalendarIDs = defaults
        return publish(snapshot)
    }

    private func buildSnapshot(
        now: Date,
        window: DateInterval,
        access: [AppleEntity: AccessState],
        stocks: [AppleEntity: KindStock],
        records: PlanningRecords,
        failures: [String]
    ) -> PlanningSnapshot {
        var calendars: [AppleCalendar] = []
        var entries: [AppleEntry] = []
        var links: [MaatID: EntryIdentity] = [:]
        var availableCalendarIDs: [AppleEntity: Set<String>] = [:]
        let linkedIDs = Set(records.items.filter { $0.state == .linked }.map(\.id))
        for entity in AppleEntity.allCases {
            guard let stock = stocks[entity] else { continue }
            calendars.append(contentsOf: stock.calendars)
            availableCalendarIDs[entity] = Set(stock.calendars.map(\.id))
            entries.append(contentsOf: stock.entries)
            for (id, identity) in stock.links where linkedIDs.contains(id) {
                links[id] = identity
            }
        }

        var issues: [PlanningIssue] = []
        for entity in AppleEntity.allCases where access[entity] != .fullAccess {
            issues.append(.accessMissing(entity))
        }
        issues.append(contentsOf: failures.map(PlanningIssue.loadFailed))
        var unavailableCalendars = Set<String>()
        var ambiguousIDs = Set<MaatID>()
        for record in records.items {
            switch record.state {
            case .unavailable where access[record.ref.entity] == .fullAccess
                && !(availableCalendarIDs[record.ref.entity]?.contains(record.ref.calendarID) ?? false):
                // Vorläufig unzugänglich (E15) bei verfügbarem Kalender: kein `.sourceUnavailable`.
                unavailableCalendars.insert(record.ref.calendarID)
            case .ambiguous:
                ambiguousIDs.insert(record.id)
            default:
                break
            }
        }
        issues.append(contentsOf: unavailableCalendars.sorted().map { PlanningIssue.sourceUnavailable(calendarID: $0) })
        issues.append(contentsOf: ambiguousIDs.sorted { $0.description < $1.description }.map(PlanningIssue.ambiguousLink))

        return SnapshotBuilder(
            now: now,
            window: window,
            access: access,
            calendars: calendars,
            entries: entries,
            links: links,
            records: records,
            issues: issues
        ).build()
    }

    /// Kalender und Einträge einer Art im geladenen Umfang.
    private func readStock(_ entity: AppleEntity, window: DateInterval, now: Date) async throws -> (calendars: [AppleCalendar], entries: [AppleEntry]) {
        let calendars = try await apple.calendars(for: entity)
        switch entity {
        case .event:
            let events = try await apple.events(in: window, calendarIDs: nil)
            return (calendars, events.map(AppleEntry.event))
        case .reminder:
            let calendar = clock.calendar
            let since = calendar.date(byAdding: .day, value: -30, to: now) ?? now.addingTimeInterval(-30 * 86_400)
            let query = ReminderQuery(calendarIDs: nil, includeIncomplete: true, completedSince: since)
            let reminders = try await apple.reminders(query)
            return (calendars, reminders.map(AppleEntry.reminder))
        }
    }

    /// Abgleich aller nicht gelöschten Datensätze einer Art. Wirft, wenn ein Portaufruf scheitert;
    /// dann ändert der Aufrufer keinen Zustand dieser Art.
    ///
    /// Zuerst der lokale Schritt für alle Datensätze; die externe Suche lässt Einträge aus, die ein
    /// anderer Datensatz lokal trägt (L10). Ein `deleted` verlangt den Kalender der Referenz auch in
    /// einer Kalenderliste, die nach der letzten Suche gelesen wird; sonst `unavailable`.
    ///
    /// E15: Ein Fehlen mit allen Belegen ergibt beim ersten Feststellen vorläufig `unavailable`
    /// (`provisionalMisses`); `deleted(at: now)` erst, wenn `firstMisses` ein Feststellen nennt,
    /// das mindestens `deletionConfirmationDelay` zurückliegt.
    private func reconcile(
        _ records: [ItemRecord],
        entity: AppleEntity,
        with read: (calendars: [AppleCalendar], entries: [AppleEntry]),
        now: Date,
        firstMisses: [MaatID: Date]
    ) async throws -> (updates: [MaatID: PendingRecordUpdate], stock: KindStock, provisionalMisses: Set<MaatID>) {
        var index: [EntryIdentity: AppleEntry] = [:]
        var entries: [AppleEntry] = []
        for entry in read.entries where index[entry.identity] == nil {
            index[entry.identity] = entry
            entries.append(entry)
        }
        let resolver = LinkResolver(
            apple: apple,
            availableCalendarIDs: Set(read.calendars.map(\.id)),
            loaded: index
        )

        // 1. Lokale Kennung für alle Datensätze.
        var localHits: [MaatID: AppleEntry] = [:]
        for record in records {
            if let hit = try await resolver.localHit(record.ref) {
                localHits[record.id] = hit
            }
        }
        let claimed = Set(localHits.values.map(\.identity))

        // 2. und 3. für Datensätze ohne lokalen Treffer.
        var resolutions: [(record: ItemRecord, resolution: LinkResolution)] = []
        for record in records {
            if let hit = localHits[record.id] {
                resolutions.append((record, .linked(hit)))
            } else {
                let resolution = try await resolver.resolveWithoutLocalHit(record.ref) { candidate in
                    claimed.contains(candidate.identity)
                }
                resolutions.append((record, resolution))
            }
        }

        // Kalender nach der letzten Suche erneut lesen; fehlt der Kalender jetzt, kein Löschbeleg.
        if resolutions.contains(where: { $0.resolution == .deleted }) {
            let availableAfter = Set(try await apple.calendars(for: entity).map(\.id))
            resolutions = resolutions.map { item in
                guard item.resolution == .deleted, !availableAfter.contains(item.record.ref.calendarID) else { return item }
                return (item.record, .unavailable)
            }
        }

        var known = Set(index.keys)
        var links: [MaatID: EntryIdentity] = [:]
        var updates: [MaatID: PendingRecordUpdate] = [:]
        var provisionalMisses = Set<MaatID>()
        for (record, resolution) in resolutions {
            let update: RecordUpdate
            switch resolution {
            case .linked(let entry):
                update = .linked(ref: LinkResolver.updatedRef(record.ref, to: entry), lastKnown: entry.fingerprint)
                links[record.id] = entry.identity
                if known.insert(entry.identity).inserted {
                    entries.append(entry)
                }
            case .ambiguous(let candidates):
                update = .ambiguous
                for candidate in candidates where known.insert(candidate.identity).inserted {
                    entries.append(candidate)
                }
            case .unavailable:
                update = .unavailable
            case .deleted:
                if let first = firstMisses[record.id], now.timeIntervalSince(first) >= Self.deletionConfirmationDelay {
                    update = .deleted(at: now)
                } else {
                    update = .unavailable
                    provisionalMisses.insert(record.id)
                }
            }
            if update.applied(to: record, now: now) != nil {
                updates[record.id] = PendingRecordUpdate(base: record.ref, update: update)
            }
        }
        return (updates, KindStock(calendars: read.calendars, entries: entries, links: links), provisionalMisses)
    }

    /// Mindestabstand zwischen erstem Feststellen und bestätigendem Laden (E15), in Sekunden.
    private static let deletionConfirmationDelay: TimeInterval = 60

    /// Standardfenster: Tagesbeginn 14 Tage vor heute bis Tagesende 42 Tage nach heute, im Kalender
    /// der Uhr; mit angefragtem Zeitraum die kleinste umfassende Spanne (L18, L36).
    private func loadWindow(now: Date) -> DateInterval {
        let calendar = clock.calendar
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -14, to: today).map { calendar.startOfDay(for: $0) }
            ?? today.addingTimeInterval(-14 * 86_400)
        let end = calendar.date(byAdding: .day, value: 43, to: today).map { calendar.startOfDay(for: $0) }
            ?? today.addingTimeInterval(43 * 86_400)
        var window = DateInterval(start: start, end: max(start, end))
        if let requested = requestedWindow {
            window = DateInterval(start: min(window.start, requested.start), end: max(window.end, requested.end))
        }
        return window
    }

    // MARK: Hilfen

    private static func activeRecords(_ records: [ItemRecord], entity: AppleEntity) -> [ItemRecord] {
        records
            .filter { record in
                if case .deleted = record.state { return false }
                return record.ref.entity == entity
            }
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.description < rhs.id.description
            }
    }

    private static func storeError(_ error: any Error) -> MaatError {
        if let error = error as? MaatError {
            return error
        }
        return .persistence(String(describing: error))
    }

    private static func describe(_ error: any Error) -> String {
        String(describing: error)
    }
}

/// Gelesener Bestand einer Art: verfügbare Kalender, Einträge (geladen oder direkt aufgelöst) und
/// die Verknüpfungen der Datensätze.
struct KindStock: Sendable {
    var calendars: [AppleCalendar] = []
    var entries: [AppleEntry] = []
    var links: [MaatID: EntryIdentity] = [:]
}
