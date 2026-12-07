import Foundation
import Testing
import MaatCore
import MaatFakes

// Hilfen der Tests von v1/WP_0009 (Timer, Sitzungen und Zeitbuchung).
// Nur synthetische Daten, nur In-Memory-Ports, Zeit nur über `TestClock`.

/// Feste Zeitpunkte in Europe/Zurich; Vorgabetag ist Dienstag, 8. Dezember 2026 (MEZ, ohne Zeitumstellung).
enum WP0009Time {
    static let calendar = TestClock.zurich

    static func at(_ hour: Int, _ minute: Int = 0, _ second: Int = 0, day: Int = 8) -> Date {
        let components = DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second)
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    static func minutes(_ value: Int) -> TimeInterval {
        TimeInterval(value * 60)
    }
}

/// Feste, gut unterscheidbare IDs. Innerhalb einer Gruppe unterscheiden sie sich nur im letzten Byte,
/// damit jeder übliche Vergleich (Bytes oder Zeichenkette) dieselbe Reihenfolge ergibt.
enum WP0009IDs {
    static func make(_ group: UInt8, _ number: UInt8) -> MaatID {
        MaatID(UUID(uuid: (
            0x99, group, 0x00, 0x00, 0x00, 0x00, 0x40, 0x00,
            0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, number
        )))
    }

    static func session(_ number: UInt8) -> MaatID { make(0x5E, number) }
    static func task(_ number: UInt8) -> MaatID { make(0x7A, number) }
    static func block(_ number: UInt8) -> MaatID { make(0xB1, number) }
    static func event(_ number: UInt8) -> MaatID { make(0xE0, number) }
}

/// Bausteine für reine `TimeLedger`-Eingaben.
enum WP0009Events {
    static let device = "wp9-geraet"

    static func make(
        _ number: UInt8,
        _ session: MaatID,
        _ kind: SessionEventKind,
        _ task: MaatID?,
        _ at: Date,
        device: String = WP0009Events.device
    ) -> SessionEvent {
        SessionEvent(id: WP0009IDs.event(number), sessionID: session, kind: kind, taskItemID: task, at: at, deviceID: device)
    }

    /// Segmente ohne Segmente der Länge null, sortiert nach Beginn, Sitzung, Ende und Aufgabe.
    /// Die Reihenfolge der Ausgabe und Segmente der Länge null lässt WP_0009 offen.
    static func normalized(_ segments: [WorkSegment]) -> [WorkSegment] {
        segments
            .filter { $0.end > $0.start }
            .sorted { lhs, rhs in
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                if lhs.sessionID != rhs.sessionID { return lhs.sessionID.raw.uuidString < rhs.sessionID.raw.uuidString }
                if lhs.end != rhs.end { return lhs.end < rhs.end }
                return (lhs.taskItemID?.raw.uuidString ?? "") < (rhs.taskItemID?.raw.uuidString ?? "")
            }
    }

    static func segment(_ session: MaatID, _ task: MaatID?, _ start: Date, _ end: Date) -> WorkSegment {
        WorkSegment(sessionID: session, taskItemID: task, start: start, end: end)
    }
}

/// Deterministischer Zufall für Umordnungen (SplitMix64).
struct WP0009SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum WP0009Order {
    /// Umgekehrt, rotiert und mehrfach gemischt; die Ausgangsreihenfolge ist nicht enthalten.
    static func permutations<T>(_ values: [T]) -> [[T]] {
        var result: [[T]] = [Array(values.reversed())]
        if values.count > 2 {
            result.append(Array(values[2...] + values[..<2]))
        }
        for seed in UInt64(1)...UInt64(6) {
            var generator = WP0009SeededGenerator(seed: seed * 7919)
            result.append(values.shuffled(using: &generator))
        }
        return result
    }
}

/// Erwartet `MaatError.invalidInput`.
func wp0009ExpectInvalidInput(
    _ label: String,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ operation: () async throws -> Void
) async {
    do {
        try await operation()
        Issue.record("\(label): kein Fehler, erwartet invalidInput", sourceLocation: sourceLocation)
    } catch let error as MaatError {
        if case .invalidInput = error {
            return
        }
        Issue.record("\(label): \(error), erwartet invalidInput", sourceLocation: sourceLocation)
    } catch {
        Issue.record("\(label): \(error), erwartet invalidInput", sourceLocation: sourceLocation)
    }
}

/// In-Memory-Welt mit echter `PlanningEngine`, echtem `RescheduleService` und dem `TimerService`.
struct WP0009World {
    static let source = "wp9-lokal"
    static let workCalendar = AppleCalendar(
        id: "wp9-arbeit", sourceID: source, sourceTitle: "Lokal", entity: .event,
        title: "Arbeit", allowsModifications: true
    )
    /// Fixer Kalender (per `CalendarSetting`), beschreibbar.
    static let lectureCalendar = AppleCalendar(
        id: "wp9-vorlesungen", sourceID: source, sourceTitle: "Lokal", entity: .event,
        title: "Vorlesungen", allowsModifications: true
    )
    static let uniList = AppleCalendar(
        id: "wp9-uni", sourceID: source, sourceTitle: "Lokal", entity: .reminder,
        title: "Uni", allowsModifications: true
    )
    static let privateList = AppleCalendar(
        id: "wp9-privat", sourceID: source, sourceTitle: "Lokal", entity: .reminder,
        title: "Privat", allowsModifications: true
    )

    let clock: TestClock
    let ids: SequentialIDGenerator
    let apple: InMemoryAppleData
    let store: InMemoryMaatStore
    let engine: PlanningEngine
    let registry: ItemRegistry
    let rescheduling: RescheduleService
    let timer: TimerService

    static func make(now: Date = WP0009Time.at(8, 0)) async throws -> WP0009World {
        let clock = TestClock(now)
        let ids = SequentialIDGenerator()
        let apple = InMemoryAppleData(clock: clock)
        for calendar in [workCalendar, lectureCalendar, uniList, privateList] {
            await apple.addCalendar(calendar)
        }
        await apple.setDefaultCalendar(workCalendar.id, for: .event)
        await apple.setDefaultCalendar(uniList.id, for: .reminder)
        let store = InMemoryMaatStore(deviceID: WP0009Events.device, clock: clock)
        try await store.apply([
            .upsert(CalendarSetting(id: MaatID(), calendarID: lectureCalendar.id, isFixed: true)),
        ])
        let parts = makeServices(apple: apple, store: store, clock: clock, ids: ids)
        return WP0009World(
            clock: clock, ids: ids, apple: apple, store: store,
            engine: parts.engine, registry: parts.registry, rescheduling: parts.rescheduling, timer: parts.timer
        )
    }

    private static func makeServices(
        apple: InMemoryAppleData,
        store: InMemoryMaatStore,
        clock: TestClock,
        ids: SequentialIDGenerator
    ) -> (engine: PlanningEngine, registry: ItemRegistry, rescheduling: RescheduleService, timer: TimerService) {
        let engine = PlanningEngine(apple: apple, store: store, clock: clock, ids: ids, series: nil)
        let registry = ItemRegistry(apple: apple, store: store, clock: clock, ids: ids)
        let rescheduling = RescheduleService(reading: engine, apple: apple, settings: .standard, clock: clock, ids: ids)
        let timer = TimerService(
            store: store, registry: registry, reading: engine, rescheduling: rescheduling, clock: clock, ids: ids
        )
        return (engine, registry, rescheduling, timer)
    }

    /// Wie nach einem Neustart: neue Engine, Registry, Umplanung und neuer Timer über demselben Speicher.
    func restarted() async throws -> (engine: PlanningEngine, timer: TimerService) {
        let parts = Self.makeServices(apple: apple, store: store, clock: clock, ids: ids)
        _ = try await parts.engine.refresh()
        return (parts.engine, parts.timer)
    }

    // MARK: Bestand

    /// Erinnerung in Apple plus `ItemRecord`; liefert die maat-Identität und den Apple-Schlüssel.
    func addTask(
        _ title: String,
        list: AppleCalendar = WP0009World.uniList,
        startedAt: Date? = nil
    ) async throws -> (id: MaatID, key: AppleItemKey) {
        let reminder = await apple.externalCreateReminder(ReminderDraft(calendarID: list.id, title: title, priority: 0))
        let id = MaatID()
        let record = ItemRecord(
            id: id,
            ref: reminder.key,
            state: .linked,
            lastKnown: ItemFingerprint(title: title, calendarID: list.id, isCompleted: false),
            isWorkBlock: false,
            isDeadline: false,
            startedAt: startedAt,
            createdAt: clock.now()
        )
        try await store.apply([.upsert(record)])
        return (id, reminder.key)
    }

    /// Erinnerung nur in Apple, ohne maat-Datensatz (L11).
    func addAppleOnlyTask(_ title: String) async -> AppleItemKey {
        await apple.externalCreateReminder(ReminderDraft(calendarID: Self.uniList.id, title: title, priority: 0)).key
    }

    /// Arbeitsblock im Kalender «Arbeit» mit `ItemRecord` und Checkliste.
    func addBlock(
        _ title: String,
        start: Date,
        end: Date,
        tasks: [MaatID] = []
    ) async throws -> (id: MaatID, key: AppleItemKey) {
        let event = await apple.externalCreateEvent(EventDraft(
            calendarID: Self.workCalendar.id, title: title, start: start, end: end, isAllDay: false
        ))
        let id = MaatID()
        var changes: [RecordChange] = [.upsert(ItemRecord(
            id: id,
            ref: event.key,
            state: .linked,
            lastKnown: ItemFingerprint(title: title, calendarID: Self.workCalendar.id, date: start, isCompleted: false),
            isWorkBlock: true,
            isDeadline: false,
            createdAt: clock.now()
        ))]
        for (index, task) in tasks.enumerated() {
            changes.append(.upsert(BlockTask(id: MaatID(), blockItemID: id, taskItemID: task, sortIndex: index)))
        }
        try await store.apply(changes)
        return (id, event.key)
    }

    /// Termin ohne maat-Datensatz.
    @discardableResult
    func addPlainEvent(_ title: String, calendar: AppleCalendar, start: Date, end: Date) async -> MaatCore.AppleEvent {
        await apple.externalCreateEvent(EventDraft(calendarID: calendar.id, title: title, start: start, end: end, isAllDay: false))
    }

    func addArea(_ name: String, sortIndex: Int = 0) async throws -> MaatID {
        let id = MaatID()
        try await store.apply([.upsert(Area(id: id, name: name, sortIndex: sortIndex))])
        return id
    }

    func linkSource(area: MaatID, calendar: AppleCalendar) async throws {
        try await store.apply([.upsert(AreaSource(id: MaatID(), areaID: area, calendarID: calendar.id, entity: calendar.entity))])
    }

    func assign(area: MaatID, item: MaatID) async throws {
        try await store.apply([.upsert(AreaAssignment(id: MaatID(), areaID: area, itemID: item))])
    }

    @discardableResult
    func refresh() async throws -> PlanningSnapshot {
        try await engine.refresh()
    }

    // MARK: Ablauf

    func set(_ date: Date) {
        clock.set(date)
    }

    func advance(minutes: Int, seconds: Int = 0) {
        clock.advance(TimeInterval(minutes * 60 + seconds))
    }

    func report(_ query: TimeQuery = TimeQuery()) async throws -> TimeReport {
        try await timer.report(query)
    }

    func sessionEvents() async throws -> [SessionEvent] {
        try await store.all(SessionEvent.self)
    }

    func sessions() async throws -> [WorkSession] {
        try await store.all(WorkSession.self)
    }

    func record(_ id: MaatID) async throws -> ItemRecord? {
        try await store.get(ItemRecord.self, id: id)
    }

    func insert(_ events: [SessionEvent]) async throws {
        try await store.apply(events.map { RecordChange.upsert($0) })
    }
}

/// Sammelt Meldungen eines `updates()`-Stroms.
actor WP0009Collector {
    private(set) var states: [TimerState] = []

    func add(_ state: TimerState) {
        states.append(state)
    }

    func count() -> Int {
        states.count
    }

    nonisolated func listen(to stream: AsyncStream<TimerState>) -> Task<Void, Never> {
        Task {
            for await state in stream {
                await self.add(state)
            }
        }
    }
}

/// Wartet höchstens `seconds` auf eine Bedingung (Abfrage im Abstand von 10 ms); liefert, ob sie eintrat.
func wp0009WaitUntil(seconds: Double = 5, _ condition: () async -> Bool) async -> Bool {
    let deadline = ContinuousClock.now.advanced(by: .milliseconds(Int(seconds * 1000)))
    while ContinuousClock.now < deadline {
        if await condition() {
            return true
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return await condition()
}
