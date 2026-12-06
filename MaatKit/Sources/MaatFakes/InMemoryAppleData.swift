import Foundation
import MaatCore

/// Beide Formen, wie eine native Erinnerungsserie weiterrücken kann (A3).
public enum ReminderRollMode: Sendable {
    case advancesInPlace
    case spawnsNext
}

/// In-Memory-Umsetzung von `AppleDataPort` mit dem für maat relevanten EventKit-Verhalten
/// (F3–F11) und Steuerung für Tests.
///
/// Modell:
/// - Kennungen: lokal `L1`, `L2`, …, extern `X1`, `X2`, … aus je einem Zähler für Termine und
///   Erinnerungen gemeinsam, in Anlegereihenfolge. Ein gescheiterter Schreibaufruf verbraucht keine.
/// - Terminserie: ein gespeicherter Stamm mit Regel. Vorkommen tragen die Kennungen des Stamms und
///   `occurrenceDate` = ursprünglicher Beginn. Eine abgelöste Instanz wird separat gespeichert
///   (gleiches `occurrenceDate`, `isDetached`); gelöschte Vorkommen sind Ausnahmen des Stamms.
/// - Erinnerungsserie: genau ein offener Eintrag trägt die Regel; erledigte Vorkommen tragen keine.
/// - Nicht verfügbare Kalender und ihre Einträge sind für alle Lesezugriffe unsichtbar und für
///   Portschreibzugriffe nicht auffindbar; der Bestand bleibt erhalten.
public actor InMemoryAppleData: AppleDataPort {
    typealias Event = MaatCore.AppleEvent

    /// Ein gespeicherter Termin: Einzeltermin, Serienstamm oder abgelöste Instanz.
    private struct EventItem: Sendable {
        var uid: Int
        /// Stamm und Einzeltermin: `key.occurrenceDate == nil`. Abgelöste Instanz: `occurrenceDate` gesetzt.
        var event: Event
        /// Nur bei abgelöster Instanz: der Stamm.
        var masterUID: Int?
        /// Nur beim Stamm: gelöschte Vorkommen (ursprünglicher Beginn).
        var exclusions: Set<Date> = []
    }

    private struct ReminderItem: Sendable {
        var uid: Int
        var reminder: AppleReminder
    }

    /// Herkunft eines Schreibaufrufs: Port (prüft Schreibschutz, Verfügbarkeit, zählt) oder «von aussen».
    private enum Origin {
        case port
        case external
    }

    private let clock: any MaatClock

    private var calendarList: [AppleCalendar] = []
    private var unavailableCalendars: Set<String> = []
    private var defaultCalendars: [AppleEntity: String] = [:]
    private var accessStates: [AppleEntity: AccessState] = [:]
    private var accessAfterRequest: [AppleEntity: AccessState] = [:]
    private var pendingSaveError: String?
    private var rollMode: ReminderRollMode = .spawnsNext
    private var moveRegeneratesLocalID = true

    private var eventItems: [EventItem] = []
    private var reminderItems: [ReminderItem] = []

    private var localCounter = 0
    private var externalCounter = 0
    private var uidCounter = 0
    private var successfulWrites = 0

    private var subscribers: [Int: AsyncStream<Void>.Continuation] = [:]
    private var subscriberCounter = 0

    public init(clock: any MaatClock) {
        self.clock = clock
    }

    // MARK: Steuerung

    /// Registriert einen Kalender oder eine Liste; eine vorhandene Kennung wird ersetzt.
    public func addCalendar(_ calendar: AppleCalendar) {
        if let index = calendarList.firstIndex(where: { $0.id == calendar.id }) {
            calendarList[index] = calendar
        } else {
            calendarList.append(calendar)
        }
    }

    public func setDefaultCalendar(_ id: String?, for entity: AppleEntity) {
        defaultCalendars[entity] = id
    }

    /// Vorgabe `.fullAccess`.
    public func setAccess(_ state: AccessState, for entity: AppleEntity) {
        accessStates[entity] = state
    }

    public func setAccessAfterRequest(_ state: AccessState, for entity: AppleEntity) {
        accessAfterRequest[entity] = state
    }

    /// Unzugängliche Quelle. Unbekannte Kalender: ohne Wirkung. Meldet nur einen tatsächlichen Wechsel.
    public func setCalendarAvailable(_ calendarID: String, _ available: Bool) {
        guard calendarList.contains(where: { $0.id == calendarID }) else { return }
        let changed: Bool
        if available {
            changed = unavailableCalendars.remove(calendarID) != nil
        } else {
            changed = unavailableCalendars.insert(calendarID).inserted
        }
        if changed {
            signal()
        }
    }

    /// Der nächste schreibende Portaufruf wirft `saveFailed`; `nil` hebt einen ausstehenden Fehler auf.
    public func setNextSaveError(_ message: String?) {
        pendingSaveError = message
    }

    /// Vorgabe `.spawnsNext`.
    public func setReminderRollMode(_ mode: ReminderRollMode) {
        rollMode = mode
    }

    /// Vorgabe `true` (F5).
    public func setMoveRegeneratesLocalID(_ enabled: Bool) {
        moveRegeneratesLocalID = enabled
    }

    // MARK: Änderungen «von aussen» wie in den Apple-Apps; jede löst changes() aus

    /// Ohne Kalender der Standard; ist kein Terminkalender auffindbar, wird nichts gespeichert und ein
    /// ungespeicherter Termin ohne lokale Kennung geliefert.
    @discardableResult
    public func externalCreateEvent(_ draft: EventDraft) -> MaatCore.AppleEvent {
        guard let calendar = registeredCalendar(draft.calendarID ?? defaultCalendars[.event], entity: .event) else {
            return Event(
                key: AppleItemKey(entity: .event, localID: "", calendarID: draft.calendarID ?? "", sourceID: ""),
                title: draft.title,
                start: draft.start,
                end: draft.end,
                isAllDay: draft.isAllDay,
                location: draft.location,
                notes: draft.notes,
                recurrence: draft.recurrence,
                isDetached: false,
                hasAlarms: false
            )
        }
        let index = insertEvent(draft, into: calendar)
        signal()
        return presentMaster(at: index)
    }

    /// Ohne Liste der Standard; ist keine Liste auffindbar, wird nichts gespeichert und eine
    /// ungespeicherte Erinnerung ohne lokale Kennung geliefert.
    @discardableResult
    public func externalCreateReminder(_ draft: ReminderDraft) -> AppleReminder {
        guard let calendar = registeredCalendar(draft.calendarID ?? defaultCalendars[.reminder], entity: .reminder) else {
            return AppleReminder(
                key: AppleItemKey(entity: .reminder, localID: "", calendarID: draft.calendarID ?? "", sourceID: ""),
                title: draft.title,
                due: draft.due,
                priority: draft.priority,
                isCompleted: false,
                notes: draft.notes,
                recurrence: draft.recurrence,
                hasAlarms: false
            )
        }
        let index = insertReminder(draft, into: calendar)
        signal()
        return reminderItems[index].reminder
    }

    public func externalUpdateEvent(_ key: AppleItemKey, _ patch: EventPatch, span: SeriesSpan) {
        do {
            _ = try performUpdateEvent(key, patch: patch, span: span, origin: .external)
            signal()
        } catch {
            // Unbekannter Schlüssel oder ungültige Änderung: ohne Wirkung.
        }
    }

    /// Erledigen löst wie über den Port das Weiterrücken einer Serie aus.
    public func externalUpdateReminder(_ key: AppleItemKey, _ patch: ReminderPatch) {
        do {
            _ = try performUpdateReminder(key, patch: patch, origin: .external)
            signal()
        } catch {
            // Unbekannter Schlüssel oder ungültige Änderung: ohne Wirkung.
        }
    }

    /// Löscht den ganzen gespeicherten Eintrag (bei Terminserien die ganze Serie mit abgelösten Instanzen).
    public func externalDelete(_ key: AppleItemKey) {
        switch key.entity {
        case .event:
            guard let index = masterIndex(localID: key.localID, includeUnavailable: true) else { return }
            let uid = eventItems[index].uid
            eventItems.removeAll { $0.uid == uid || $0.masterUID == uid }
        case .reminder:
            guard let index = reminderIndex(localID: key.localID, includeUnavailable: true) else { return }
            reminderItems.remove(at: index)
        }
        signal()
    }

    /// Wie nach vollständiger Synchronisierung (F3): neue lokale Kennungen in Anlegereihenfolge,
    /// externe bleiben. Unbekannte Kalender: ohne Wirkung.
    public func regenerateLocalIDs(calendarID: String) {
        guard calendarList.contains(where: { $0.id == calendarID }) else { return }
        var order: [(uid: Int, isEvent: Bool, index: Int)] = []
        for (index, item) in eventItems.enumerated()
        where item.masterUID == nil && item.event.key.calendarID == calendarID {
            order.append((item.uid, true, index))
        }
        for (index, item) in reminderItems.enumerated() where item.reminder.key.calendarID == calendarID {
            order.append((item.uid, false, index))
        }
        order.sort { $0.uid < $1.uid }
        for entry in order {
            let localID = newLocalID()
            if entry.isEvent {
                eventItems[entry.index].event.key.localID = localID
            } else {
                reminderItems[entry.index].reminder.key.localID = localID
            }
        }
        signal()
    }

    /// Gleiche externe Kennung (F4), neue lokale Kennung, anderer Kalender. Bei Terminserien wird die
    /// ganze Serie kopiert; geliefert wird der Schlüssel des ersten Vorkommens. Unbekannter Schlüssel
    /// oder Kalender: ohne Wirkung, geliefert wird der übergebene Schlüssel.
    @discardableResult
    public func duplicate(_ key: AppleItemKey, intoCalendar calendarID: String) -> AppleItemKey {
        guard let target = registeredCalendar(calendarID, entity: key.entity) else { return key }
        switch key.entity {
        case .event:
            guard let index = masterIndex(localID: key.localID, includeUnavailable: true) else { return key }
            let original = eventItems[index]
            var copy = original
            copy.uid = newUID()
            copy.event.key.localID = newLocalID()
            copy.event.key.calendarID = target.id
            copy.event.key.sourceID = target.sourceID
            let detached = eventItems.filter { $0.masterUID == original.uid }
            eventItems.append(copy)
            let copyIndex = eventItems.count - 1
            for var instance in detached {
                instance.uid = newUID()
                instance.masterUID = copy.uid
                eventItems.append(instance)
            }
            signal()
            return masterKey(at: copyIndex)
        case .reminder:
            guard let index = reminderIndex(localID: key.localID, includeUnavailable: true) else { return key }
            var copy = reminderItems[index]
            copy.uid = newUID()
            copy.reminder.key.localID = newLocalID()
            copy.reminder.key.calendarID = target.id
            copy.reminder.key.sourceID = target.sourceID
            reminderItems.append(copy)
            signal()
            return copy.reminder.key
        }
    }

    /// Schreibende Portaufrufe, ohne «von aussen».
    public func writeCount() -> Int {
        successfulWrites
    }

    /// Rohbestand ohne Serienauflösung, auch aus nicht verfügbaren Kalendern: Einzeltermine und Stämme
    /// (`occurrenceDate == nil`) sowie abgelöste Instanzen (mit `occurrenceDate`, ohne eigene Regel).
    public func storedEvents() -> [MaatCore.AppleEvent] {
        eventItems.map { item in
            guard let masterUID = item.masterUID,
                  let master = eventItems.first(where: { $0.uid == masterUID }) else {
                return item.event
            }
            var event = resolvedDetached(item, master: master)
            event.recurrence = nil
            return event
        }
    }

    /// Rohbestand, auch aus nicht verfügbaren Listen, in Anlegereihenfolge.
    public func storedReminders() -> [AppleReminder] {
        reminderItems.map(\.reminder)
    }

    // MARK: AppleDataPort – Zugriff und Kalender

    public func accessState(for entity: AppleEntity) async -> AccessState {
        accessStates[entity] ?? .fullAccess
    }

    public func requestAccess(for entity: AppleEntity) async throws -> AccessState {
        let state = accessAfterRequest[entity] ?? .fullAccess
        accessStates[entity] = state
        return state
    }

    public func calendars(for entity: AppleEntity) async throws -> [AppleCalendar] {
        try requireAccess(entity)
        return calendarList.filter { $0.entity == entity && isAvailable($0.id) }
    }

    /// Der mit `setDefaultCalendar` gesetzte Wert; `nil`, wenn der Kalender nicht verfügbar ist.
    public func defaultCalendarID(for entity: AppleEntity) async throws -> String? {
        try requireAccess(entity)
        guard let id = defaultCalendars[entity], isAvailable(id) else { return nil }
        return id
    }

    // MARK: AppleDataPort – Lesen

    /// Je Vorkommen im Zeitraum ein Eintrag; sortiert nach Beginn, dann Anlegereihenfolge.
    public func events(in interval: DateInterval, calendarIDs: Set<String>?) async throws -> [MaatCore.AppleEvent] {
        try requireAccess(.event)
        let calendar = clock.calendar
        let expansion = RecurrenceExpansion(calendar: calendar)
        var found: [(event: Event, uid: Int)] = []
        for item in eventItems where item.masterUID == nil {
            let calendarID = item.event.key.calendarID
            guard isAvailable(calendarID), calendarIDs?.contains(calendarID) ?? true else { continue }
            guard let rule = item.event.recurrence else {
                if Self.overlaps(item.event, interval) {
                    found.append((item.event, item.uid))
                }
                continue
            }
            let detached = eventItems.filter { $0.masterUID == item.uid }
            let detachedDates = Set(detached.compactMap { $0.event.key.occurrenceDate })
            var occurrences: [Event] = []
            expansion.enumerate(rule, anchor: item.event.start) { _, start in
                guard start < interval.end else { return false }
                if item.exclusions.contains(start) || detachedDates.contains(start) { return true }
                let occurrence = Self.computedOccurrence(of: item.event, at: start, calendar: calendar)
                if Self.overlaps(occurrence, interval) {
                    occurrences.append(occurrence)
                }
                return true
            }
            found.append(contentsOf: occurrences.map { ($0, item.uid) })
            for instance in detached {
                let event = resolvedDetached(instance, master: item)
                if Self.overlaps(event, interval) {
                    found.append((event, instance.uid))
                }
            }
        }
        found.sort { lhs, rhs in
            if lhs.event.start != rhs.event.start { return lhs.event.start < rhs.event.start }
            if lhs.uid != rhs.uid { return lhs.uid < rhs.uid }
            return (lhs.event.key.occurrenceDate ?? .distantPast) < (rhs.event.key.occurrenceDate ?? .distantPast)
        }
        return found.map(\.event)
    }

    /// Offene bei `includeIncomplete`; erledigte mit Erledigungsdatum ab `completedSince` (einschliesslich)
    /// und erledigte ohne Datum; `completedSince == nil`: keine erledigten. Anlegereihenfolge.
    public func reminders(_ query: ReminderQuery) async throws -> [AppleReminder] {
        try requireAccess(.reminder)
        return reminderItems.compactMap { item in
            let reminder = item.reminder
            let calendarID = reminder.key.calendarID
            guard isAvailable(calendarID), query.calendarIDs?.contains(calendarID) ?? true else { return nil }
            if !reminder.isCompleted {
                return query.includeIncomplete ? reminder : nil
            }
            guard let since = query.completedSince else { return nil }
            if let completed = reminder.completionDate {
                return completed >= since ? reminder : nil
            }
            return reminder
        }
    }

    /// Sucht nach lokaler Kennung, bei Serien das Vorkommen mit `occurrenceDate`
    /// (ohne `occurrenceDate`: das erste sichtbare Vorkommen).
    public func event(for key: AppleItemKey) async throws -> MaatCore.AppleEvent? {
        try requireAccess(.event)
        guard let index = masterIndex(localID: key.localID, includeUnavailable: false) else { return nil }
        guard eventItems[index].event.recurrence != nil else { return eventItems[index].event }
        if let occurrenceDate = key.occurrenceDate {
            return occurrenceView(masterAt: index, occurrenceDate: occurrenceDate)
        }
        return firstVisibleOccurrence(masterAt: index)
    }

    public func reminder(for key: AppleItemKey) async throws -> AppleReminder? {
        try requireAccess(.reminder)
        guard let index = reminderIndex(localID: key.localID, includeUnavailable: false) else { return nil }
        return reminderItems[index].reminder
    }

    /// Erinnerungen: alle Treffer. Termine: je Kopie (Stamm oder Einzeltermin) ein Schlüssel,
    /// bei Serien der des ersten Vorkommens (`occurrenceDate` = Serienbeginn).
    public func keys(withExternalID externalID: String, entity: AppleEntity) async throws -> [AppleItemKey] {
        try requireAccess(entity)
        switch entity {
        case .event:
            return eventItems.indices.compactMap { index in
                let item = eventItems[index]
                guard item.masterUID == nil,
                      item.event.key.externalID == externalID,
                      isAvailable(item.event.key.calendarID) else { return nil }
                return masterKey(at: index)
            }
        case .reminder:
            return reminderItems.compactMap { item in
                guard item.reminder.key.externalID == externalID,
                      isAvailable(item.reminder.key.calendarID) else { return nil }
                return item.reminder.key
            }
        }
    }

    // MARK: AppleDataPort – Schreiben

    public func createEvent(_ draft: EventDraft) async throws -> MaatCore.AppleEvent {
        try beginPortWrite(.event)
        let calendar = try creationTarget(draft.calendarID, entity: .event)
        try Self.validateTimes(start: draft.start, end: draft.end)
        try Self.validate(draft.recurrence)
        let index = insertEvent(draft, into: calendar)
        finishPortWrite()
        return presentMaster(at: index)
    }

    public func updateEvent(_ key: AppleItemKey, patch: EventPatch, span: SeriesSpan) async throws -> MaatCore.AppleEvent {
        try beginPortWrite(.event)
        let event = try performUpdateEvent(key, patch: patch, span: span, origin: .port)
        finishPortWrite()
        return event
    }

    public func deleteEvent(_ key: AppleItemKey, span: SeriesSpan) async throws {
        try beginPortWrite(.event)
        try performDeleteEvent(key, span: span)
        finishPortWrite()
    }

    public func createReminder(_ draft: ReminderDraft) async throws -> AppleReminder {
        try beginPortWrite(.reminder)
        let calendar = try creationTarget(draft.calendarID, entity: .reminder)
        try Self.validate(draft.recurrence)
        let index = insertReminder(draft, into: calendar)
        finishPortWrite()
        return reminderItems[index].reminder
    }

    /// Liefert den Eintrag, der nach dem Aufruf unter dem übergebenen Schlüssel gespeichert ist.
    public func updateReminder(_ key: AppleItemKey, patch: ReminderPatch) async throws -> AppleReminder {
        try beginPortWrite(.reminder)
        let reminder = try performUpdateReminder(key, patch: patch, origin: .port)
        finishPortWrite()
        return reminder
    }

    public func deleteReminder(_ key: AppleItemKey) async throws {
        try beginPortWrite(.reminder)
        guard let index = reminderIndex(localID: key.localID, includeUnavailable: false) else {
            throw MaatError.notFound("Erinnerung \(key.localID)")
        }
        try requireWritable(reminderItems[index].reminder.key.calendarID)
        reminderItems.remove(at: index)
        finishPortWrite()
    }

    /// Jeder Aufruf liefert einen eigenen Strom; der Abonnent ist vor der Rückgabe registriert.
    public func changes() async -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .unbounded)
        subscriberCounter += 1
        let id = subscriberCounter
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    // MARK: Schreiben – gemeinsamer Kern

    /// Reihenfolge der Prüfungen eines schreibenden Portaufrufs: Zugriff, dann ausstehender
    /// Speicherfehler (wird verbraucht), danach die Prüfungen des Aufrufs.
    private func beginPortWrite(_ entity: AppleEntity) throws {
        try requireAccess(entity)
        if let message = pendingSaveError {
            pendingSaveError = nil
            throw MaatError.saveFailed(message)
        }
    }

    private func finishPortWrite() {
        successfulWrites += 1
        signal()
    }

    private func insertEvent(_ draft: EventDraft, into calendar: AppleCalendar) -> Int {
        let event = Event(
            key: AppleItemKey(
                entity: .event,
                localID: newLocalID(),
                externalID: newExternalID(),
                calendarID: calendar.id,
                sourceID: calendar.sourceID
            ),
            title: draft.title,
            start: draft.start,
            end: draft.end,
            isAllDay: draft.isAllDay,
            location: draft.location,
            notes: draft.notes,
            recurrence: draft.recurrence,
            isDetached: false,
            hasAlarms: false,
            lastModified: clock.now()
        )
        eventItems.append(EventItem(uid: newUID(), event: event))
        return eventItems.count - 1
    }

    private func insertReminder(_ draft: ReminderDraft, into calendar: AppleCalendar) -> Int {
        let now = clock.now()
        let reminder = AppleReminder(
            key: AppleItemKey(
                entity: .reminder,
                localID: newLocalID(),
                externalID: newExternalID(),
                calendarID: calendar.id,
                sourceID: calendar.sourceID
            ),
            title: draft.title,
            due: draft.due,
            priority: draft.priority,
            isCompleted: false,
            notes: draft.notes,
            recurrence: draft.recurrence,
            hasAlarms: false,
            creationDate: now,
            lastModified: now
        )
        reminderItems.append(ReminderItem(uid: newUID(), reminder: reminder))
        return reminderItems.count - 1
    }

    /// Alle Prüfungen laufen vor der ersten Änderung und vor dem Vergeben von Kennungen.
    private func performUpdateEvent(_ key: AppleItemKey, patch: EventPatch, span: SeriesSpan, origin: Origin) throws -> Event {
        guard let masterIndex = masterIndex(localID: key.localID, includeUnavailable: origin == .external) else {
            throw MaatError.notFound("Termin \(key.localID)")
        }
        let master = eventItems[masterIndex]
        if origin == .port {
            try requireWritable(master.event.key.calendarID)
        }
        var target: AppleCalendar?
        if case .set(let calendarID) = patch.calendarID, calendarID != master.event.key.calendarID {
            target = try moveTarget(calendarID, entity: .event, origin: origin)
        }
        if case .set(let rule) = patch.recurrence {
            try Self.validate(rule)
        }
        let now = clock.now()

        // Einzeltermin: die Reichweite ist ohne Wirkung.
        guard let rule = master.event.recurrence else {
            var event = master.event
            Self.apply(patch, to: &event)
            if case .set(let newRule) = patch.recurrence {
                event.recurrence = newRule
            }
            try Self.validateTimes(start: event.start, end: event.end)
            event.lastModified = now
            if let target {
                event.key = moved(event.key, to: target)
            }
            eventItems[masterIndex].event = event
            eventItems[masterIndex].exclusions = []
            return presentMaster(at: masterIndex)
        }

        let occurrenceDate = key.occurrenceDate ?? master.event.start
        guard let current = occurrenceView(masterAt: masterIndex, occurrenceDate: occurrenceDate) else {
            throw MaatError.notFound("Vorkommen \(key.localID)")
        }

        switch span {
        case .thisOccurrence:
            if case .set = patch.recurrence {
                throw MaatError.invalidInput("Die Wiederholung gilt für die Serie, nicht für ein einzelnes Vorkommen.")
            }
            var instance = current
            Self.apply(patch, to: &instance)
            try Self.validateTimes(start: instance.start, end: instance.end)
            instance.isDetached = true
            instance.key.occurrenceDate = occurrenceDate
            instance.lastModified = now
            // Ein Kalenderwechsel betrifft die ganze Serie.
            if let target {
                let newKey = moved(master.event.key, to: target)
                eventItems[masterIndex].event.key = newKey
                eventItems[masterIndex].event.lastModified = now
            }
            if let detachedIndex = detachedIndex(masterUID: master.uid, occurrenceDate: occurrenceDate) {
                eventItems[detachedIndex].event = instance
            } else {
                eventItems.append(EventItem(uid: newUID(), event: instance, masterUID: master.uid))
            }
            return occurrenceView(masterAt: masterIndex, occurrenceDate: occurrenceDate) ?? instance

        case .thisAndFuture:
            if occurrenceDate == master.event.start {
                return try updateWholeSeries(masterAt: masterIndex, patch: patch, target: target, now: now)
            }
            let expansion = RecurrenceExpansion(calendar: clock.calendar)
            guard let index = expansion.index(of: occurrenceDate, rule: rule, anchor: master.event.start),
                  let previous = expansion.occurrence(before: occurrenceDate, rule: rule, anchor: master.event.start) else {
                throw MaatError.notFound("Vorkommen \(key.localID)")
            }
            var continuedRule = rule
            if let count = rule.occurrenceCount {
                continuedRule.occurrenceCount = max(1, count - index)
            }
            var successor = current
            Self.apply(patch, to: &successor)
            successor.recurrence = continuedRule
            if case .set(let patchedRule) = patch.recurrence {
                successor.recurrence = patchedRule
            }
            try Self.validateTimes(start: successor.start, end: successor.end)

            // Ab hier keine Fehler mehr: Stamm vor dem Vorkommen beenden, neuen Stamm anlegen.
            var endedRule = rule
            endedRule.occurrenceCount = nil
            endedRule.endDate = previous
            eventItems[masterIndex].event.recurrence = endedRule
            eventItems[masterIndex].event.lastModified = now
            eventItems[masterIndex].exclusions = master.exclusions.filter { $0 < occurrenceDate }
            eventItems.removeAll { item in
                guard item.masterUID == master.uid, let date = item.event.key.occurrenceDate else { return false }
                return date >= occurrenceDate
            }
            let calendar = target ?? registeredCalendar(master.event.key.calendarID, entity: .event)
            successor.key = AppleItemKey(
                entity: .event,
                localID: newLocalID(),
                externalID: newExternalID(),
                calendarID: calendar?.id ?? master.event.key.calendarID,
                sourceID: calendar?.sourceID ?? master.event.key.sourceID
            )
            successor.isDetached = false
            successor.lastModified = now
            eventItems.append(EventItem(uid: newUID(), event: successor))
            return presentMaster(at: eventItems.count - 1)
        }
    }

    /// «Diese und folgende» ab dem ersten Vorkommen: die Serie ändert sich an Ort und Stelle,
    /// die Kennungen bleiben (wie EventKit beim Speichern des Stamms).
    private func updateWholeSeries(masterAt masterIndex: Int, patch: EventPatch, target: AppleCalendar?, now: Date) throws -> Event {
        let master = eventItems[masterIndex]
        var event = master.event
        Self.apply(patch, to: &event)
        if case .set(let newRule) = patch.recurrence {
            event.recurrence = newRule
        }
        try Self.validateTimes(start: event.start, end: event.end)
        event.lastModified = now
        if let target {
            event.key = moved(event.key, to: target)
        }
        let timingChanged = event.start != master.event.start || event.recurrence != master.event.recurrence
        eventItems[masterIndex].event = event
        if timingChanged {
            eventItems[masterIndex].exclusions = []
            eventItems.removeAll { $0.masterUID == master.uid }
        } else if let detachedIndex = detachedIndex(masterUID: master.uid, occurrenceDate: master.event.start) {
            var instance = eventItems[detachedIndex].event
            Self.apply(patch, to: &instance)
            instance.lastModified = now
            if instance.end >= instance.start {
                eventItems[detachedIndex].event = instance
            }
        }
        return presentMaster(at: masterIndex)
    }

    private func performDeleteEvent(_ key: AppleItemKey, span: SeriesSpan) throws {
        guard let masterIndex = masterIndex(localID: key.localID, includeUnavailable: false) else {
            throw MaatError.notFound("Termin \(key.localID)")
        }
        let master = eventItems[masterIndex]
        try requireWritable(master.event.key.calendarID)
        guard let rule = master.event.recurrence else {
            eventItems.remove(at: masterIndex)
            return
        }
        let occurrenceDate = key.occurrenceDate ?? master.event.start
        guard occurrenceView(masterAt: masterIndex, occurrenceDate: occurrenceDate) != nil else {
            throw MaatError.notFound("Vorkommen \(key.localID)")
        }
        let now = clock.now()
        switch span {
        case .thisOccurrence:
            eventItems[masterIndex].exclusions.insert(occurrenceDate)
            eventItems[masterIndex].event.lastModified = now
            eventItems.removeAll { $0.masterUID == master.uid && $0.event.key.occurrenceDate == occurrenceDate }
        case .thisAndFuture:
            if occurrenceDate == master.event.start {
                eventItems.removeAll { $0.uid == master.uid || $0.masterUID == master.uid }
                return
            }
            let expansion = RecurrenceExpansion(calendar: clock.calendar)
            guard let previous = expansion.occurrence(before: occurrenceDate, rule: rule, anchor: master.event.start) else {
                throw MaatError.notFound("Vorkommen \(key.localID)")
            }
            var endedRule = rule
            endedRule.occurrenceCount = nil
            endedRule.endDate = previous
            eventItems[masterIndex].event.recurrence = endedRule
            eventItems[masterIndex].event.lastModified = now
            eventItems[masterIndex].exclusions = master.exclusions.filter { $0 < occurrenceDate }
            eventItems.removeAll { item in
                guard item.masterUID == master.uid, let date = item.event.key.occurrenceDate else { return false }
                return date >= occurrenceDate
            }
        }
    }

    /// Feldweise Änderung einer Erinnerung inklusive Weiterrücken einer nativen Serie beim Erledigen.
    private func performUpdateReminder(_ key: AppleItemKey, patch: ReminderPatch, origin: Origin) throws -> AppleReminder {
        guard let index = reminderIndex(localID: key.localID, includeUnavailable: origin == .external) else {
            throw MaatError.notFound("Erinnerung \(key.localID)")
        }
        let previous = reminderItems[index].reminder
        if origin == .port {
            try requireWritable(previous.key.calendarID)
        }
        var target: AppleCalendar?
        if case .set(let calendarID) = patch.calendarID, calendarID != previous.key.calendarID {
            target = try moveTarget(calendarID, entity: .reminder, origin: origin)
        }
        if case .set(let rule) = patch.recurrence {
            try Self.validate(rule)
        }

        let now = clock.now()
        var reminder = previous
        if case .set(let title) = patch.title { reminder.title = title }
        if case .set(let due) = patch.due { reminder.due = due }
        if case .set(let priority) = patch.priority { reminder.priority = priority }
        if case .set(let notes) = patch.notes { reminder.notes = notes }
        if case .set(let rule) = patch.recurrence { reminder.recurrence = rule }
        if case .set(let completed) = patch.isCompleted {
            if completed, !previous.isCompleted {
                reminder.isCompleted = true
                reminder.completionDate = now
            } else if !completed {
                reminder.isCompleted = false
                reminder.completionDate = nil
            }
        }
        if case .set(let completionDate) = patch.completionDate {
            reminder.completionDate = completionDate
        }
        reminder.lastModified = now
        if let target {
            reminder.key = moved(reminder.key, to: target)
        }

        let completesNow = !previous.isCompleted && reminder.isCompleted
        guard completesNow, let rule = reminder.recurrence else {
            reminderItems[index].reminder = reminder
            return reminder
        }

        // Erledigte Vorkommen tragen keine Regel; nur ein offenes Vorkommen der Serie bleibt sichtbar.
        var completed = reminder
        completed.recurrence = nil
        guard let due = reminder.due,
              let next = nextDue(rule: rule, due: due, completedAt: reminder.completionDate ?? now) else {
            reminderItems[index].reminder = completed
            return completed
        }
        switch rollMode {
        case .spawnsNext:
            reminderItems[index].reminder = completed
            var successor = reminder
            successor.key.localID = newLocalID()
            successor.key.externalID = newExternalID()
            successor.isCompleted = false
            successor.completionDate = nil
            successor.due = next.due
            successor.recurrence = next.rule
            successor.creationDate = now
            successor.lastModified = now
            reminderItems.append(ReminderItem(uid: newUID(), reminder: successor))
        case .advancesInPlace:
            var open = reminder
            open.isCompleted = false
            open.completionDate = nil
            open.due = next.due
            open.recurrence = next.rule
            reminderItems[index].reminder = open
            var copy = completed
            copy.key.localID = newLocalID()
            copy.key.externalID = newExternalID()
            copy.creationDate = now
            reminderItems.append(ReminderItem(uid: newUID(), reminder: copy))
        }
        return reminderItems[index].reminder
    }

    /// Nächste Fälligkeit: erstes Regelvorkommen (Anker = bisherige Fälligkeit), dessen Tag strikt nach
    /// dem späteren von Fälligkeitstag und Erledigungstag liegt. Ohne Uhrzeit bleibt es der Tagesbeginn,
    /// mit Uhrzeit bleibt die Uhrzeit. `nil`, wenn die Regel endet.
    private func nextDue(rule: RecurrenceRule, due: DueDate, completedAt: Date) -> (due: DueDate, rule: RecurrenceRule)? {
        let calendar = clock.calendar
        let dueDay = DayKey(due.date, calendar: calendar)
        let completionDay = DayKey(completedAt, calendar: calendar)
        let base = max(dueDay, completionDay)
        let expansion = RecurrenceExpansion(calendar: calendar)
        guard let next = expansion.firstOccurrence(afterDay: base, rule: rule, anchor: due.date) else { return nil }
        var nextRule = rule
        if let count = rule.occurrenceCount {
            nextRule.occurrenceCount = max(1, count - next.index)
        }
        let date = due.hasTime ? next.start : calendar.startOfDay(for: next.start)
        return (DueDate(date: date, hasTime: due.hasTime), nextRule)
    }

    // MARK: Prüfungen

    private func requireAccess(_ entity: AppleEntity) throws {
        guard (accessStates[entity] ?? .fullAccess) == .fullAccess else {
            throw MaatError.accessDenied(entity)
        }
    }

    private func requireWritable(_ calendarID: String) throws {
        if let calendar = calendarList.first(where: { $0.id == calendarID }), !calendar.allowsModifications {
            throw MaatError.readOnly(calendarID: calendarID)
        }
    }

    /// Ziel beim Anlegen: ohne Kalender der Standard (fehlt er: `invalidInput`); unbekannt, andere Art
    /// oder nicht verfügbar: `notFound`; schreibgeschützt: `readOnly`.
    private func creationTarget(_ calendarID: String?, entity: AppleEntity) throws -> AppleCalendar {
        guard let id = calendarID ?? defaultCalendars[entity] else {
            throw MaatError.invalidInput("Kein Standardkalender für \(entity.rawValue)")
        }
        guard let calendar = registeredCalendar(id, entity: entity), isAvailable(id) else {
            throw MaatError.notFound("Kalender \(id)")
        }
        guard calendar.allowsModifications else {
            throw MaatError.readOnly(calendarID: id)
        }
        return calendar
    }

    /// Ziel eines Kalenderwechsels. Von aussen gelten Schreibschutz und Verfügbarkeit nicht.
    private func moveTarget(_ calendarID: String, entity: AppleEntity, origin: Origin) throws -> AppleCalendar {
        guard let calendar = registeredCalendar(calendarID, entity: entity) else {
            throw MaatError.notFound("Kalender \(calendarID)")
        }
        if origin == .port {
            guard isAvailable(calendarID) else {
                throw MaatError.notFound("Kalender \(calendarID)")
            }
            guard calendar.allowsModifications else {
                throw MaatError.readOnly(calendarID: calendarID)
            }
        }
        return calendar
    }

    private static func validateTimes(start: Date, end: Date) throws {
        guard end >= start else {
            throw MaatError.invalidInput("Das Ende liegt vor dem Beginn.")
        }
    }

    private static func validate(_ rule: RecurrenceRule?) throws {
        guard let rule else { return }
        guard rule.interval >= 1 else {
            throw MaatError.invalidInput("Das Intervall muss mindestens 1 sein.")
        }
        if let weekdays = rule.weekdays, weekdays.isEmpty || weekdays.contains(where: { !(1...7).contains($0) }) {
            throw MaatError.invalidInput("Wochentage müssen zwischen 1 und 7 liegen.")
        }
        if let count = rule.occurrenceCount, count < 1 {
            throw MaatError.invalidInput("Die Anzahl muss mindestens 1 sein.")
        }
    }

    // MARK: Suche und Darstellung

    private func isAvailable(_ calendarID: String) -> Bool {
        !unavailableCalendars.contains(calendarID)
    }

    private func registeredCalendar(_ id: String?, entity: AppleEntity) -> AppleCalendar? {
        guard let id else { return nil }
        return calendarList.first { $0.id == id && $0.entity == entity }
    }

    private func masterIndex(localID: String, includeUnavailable: Bool) -> Int? {
        eventItems.firstIndex { item in
            item.masterUID == nil
                && item.event.key.localID == localID
                && (includeUnavailable || isAvailable(item.event.key.calendarID))
        }
    }

    private func detachedIndex(masterUID: Int, occurrenceDate: Date) -> Int? {
        eventItems.firstIndex { $0.masterUID == masterUID && $0.event.key.occurrenceDate == occurrenceDate }
    }

    private func reminderIndex(localID: String, includeUnavailable: Bool) -> Int? {
        reminderItems.firstIndex { item in
            item.reminder.key.localID == localID
                && (includeUnavailable || isAvailable(item.reminder.key.calendarID))
        }
    }

    /// Das Vorkommen einer Serie mit diesem ursprünglichen Beginn: abgelöste Instanz oder berechnetes
    /// Vorkommen; `nil`, wenn es keines ist oder gelöscht wurde.
    private func occurrenceView(masterAt index: Int, occurrenceDate: Date) -> Event? {
        let master = eventItems[index]
        guard let rule = master.event.recurrence else { return nil }
        if let detachedIndex = detachedIndex(masterUID: master.uid, occurrenceDate: occurrenceDate) {
            return resolvedDetached(eventItems[detachedIndex], master: master)
        }
        guard !master.exclusions.contains(occurrenceDate) else { return nil }
        let expansion = RecurrenceExpansion(calendar: clock.calendar)
        guard expansion.index(of: occurrenceDate, rule: rule, anchor: master.event.start) != nil else { return nil }
        return Self.computedOccurrence(of: master.event, at: occurrenceDate, calendar: clock.calendar)
    }

    private func firstVisibleOccurrence(masterAt index: Int) -> Event? {
        let master = eventItems[index]
        guard let rule = master.event.recurrence else { return master.event }
        let detachedDates = Set(
            eventItems.filter { $0.masterUID == master.uid }.compactMap { $0.event.key.occurrenceDate }
        )
        var first: Date?
        RecurrenceExpansion(calendar: clock.calendar).enumerate(rule, anchor: master.event.start) { _, start in
            if detachedDates.contains(start) || !master.exclusions.contains(start) {
                first = start
                return false
            }
            return true
        }
        guard let first else { return nil }
        return occurrenceView(masterAt: index, occurrenceDate: first)
    }

    /// Einzeltermin wie gespeichert; Serie als erstes Vorkommen (`occurrenceDate` = Serienbeginn).
    private func presentMaster(at index: Int) -> Event {
        let item = eventItems[index]
        guard item.event.recurrence != nil else { return item.event }
        return occurrenceView(masterAt: index, occurrenceDate: item.event.start)
            ?? Self.computedOccurrence(of: item.event, at: item.event.start, calendar: clock.calendar)
    }

    private func masterKey(at index: Int) -> AppleItemKey {
        var key = eventItems[index].event.key
        if eventItems[index].event.recurrence != nil {
            key.occurrenceDate = eventItems[index].event.start
        }
        return key
    }

    /// Abgelöste Instanz mit den aktuellen Kennungen und der Regel des Stamms.
    private func resolvedDetached(_ item: EventItem, master: EventItem) -> Event {
        var event = item.event
        event.key.entity = .event
        event.key.localID = master.event.key.localID
        event.key.externalID = master.event.key.externalID
        event.key.calendarID = master.event.key.calendarID
        event.key.sourceID = master.event.key.sourceID
        event.recurrence = master.event.recurrence
        event.isDetached = true
        return event
    }

    private static func computedOccurrence(of master: Event, at start: Date, calendar: Calendar) -> Event {
        var event = master
        event.key.occurrenceDate = start
        event.start = start
        event.end = occurrenceEnd(of: master, startingAt: start, calendar: calendar)
        event.isDetached = false
        return event
    }

    /// Gleiche Dauer wie der Stamm; ganztägig über Tagesgrenzen in Kalendertagen.
    private static func occurrenceEnd(of master: Event, startingAt start: Date, calendar: Calendar) -> Date {
        if master.isAllDay {
            let days = calendar.dateComponents(
                [.day],
                from: calendar.startOfDay(for: master.start),
                to: calendar.startOfDay(for: master.end)
            ).day ?? 0
            if days > 0, master.end == calendar.startOfDay(for: master.end),
               let end = calendar.date(byAdding: .day, value: days, to: start) {
                return end
            }
        }
        return start.addingTimeInterval(master.end.timeIntervalSince(master.start))
    }

    private static func overlaps(_ event: Event, _ interval: DateInterval) -> Bool {
        if event.start == event.end {
            return event.start >= interval.start && event.start < interval.end
        }
        return event.start < interval.end && event.end > interval.start
    }

    /// Setzt nur Felder mit `.set`; Kalender und Wiederholung behandelt der Aufrufer.
    private static func apply(_ patch: EventPatch, to event: inout Event) {
        if case .set(let title) = patch.title { event.title = title }
        if case .set(let start) = patch.start { event.start = start }
        if case .set(let end) = patch.end { event.end = end }
        if case .set(let isAllDay) = patch.isAllDay { event.isAllDay = isAllDay }
        if case .set(let location) = patch.location { event.location = location }
        if case .set(let notes) = patch.notes { event.notes = notes }
    }

    // MARK: Kennungen und Signal

    /// Kalenderwechsel: externe Kennung bleibt; lokale Kennung neu, solange der Schalter gilt (F5).
    private func moved(_ key: AppleItemKey, to calendar: AppleCalendar) -> AppleItemKey {
        var key = key
        key.calendarID = calendar.id
        key.sourceID = calendar.sourceID
        if moveRegeneratesLocalID {
            key.localID = newLocalID()
        }
        return key
    }

    private func newLocalID() -> String {
        localCounter += 1
        return "L\(localCounter)"
    }

    private func newExternalID() -> String {
        externalCounter += 1
        return "X\(externalCounter)"
    }

    private func newUID() -> Int {
        uidCounter += 1
        return uidCounter
    }

    private func signal() {
        for continuation in subscribers.values {
            continuation.yield(())
        }
    }

    private func removeSubscriber(_ id: Int) {
        subscribers[id] = nil
    }
}
