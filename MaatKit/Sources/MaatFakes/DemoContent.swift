import Foundation
import MaatCore

/// Synthetischer Bestand für Demo-Modus und Sichtprüfung (WP_0002, Punkt 4).
///
/// Alles liegt relativ zum heutigen Tag der Uhr und entsteht nur aus der Uhr, ihrem Kalender und dem
/// ID-Generator: Bei gleicher Uhr und gleichem Generator ist der Bestand identisch (Kennungen,
/// Datensätze, Journal). Apple-Einträge entstehen über die `external…`-Methoden (wie in den
/// Apple-Apps angelegt), die maat-Daten in einem einzigen `apply`.
/// Alle Titel sind erfunden und allgemein.
struct DemoContent {
    let clock: any MaatClock
    let ids: any IDGenerating
    let apple: InMemoryAppleData
    let store: InMemoryMaatStore

    // Kalender und Listen.
    static let hochschule = AppleCalendar(
        id: "demo-kalender-hochschule", sourceID: "demo-quelle-icloud", sourceTitle: "iCloud",
        entity: .event, title: "Hochschule", colorHex: "#2F6FDE", allowsModifications: true
    )
    static let stundenplan = AppleCalendar(
        id: "demo-kalender-stundenplan", sourceID: "demo-quelle-abos", sourceTitle: "Abonnements",
        entity: .event, title: "Stundenplan", colorHex: "#7A7A80", allowsModifications: false
    )
    static let studium = AppleCalendar(
        id: "demo-liste-studium", sourceID: "demo-quelle-icloud", sourceTitle: "iCloud",
        entity: .reminder, title: "Studium", colorHex: "#E0703A", allowsModifications: true
    )
    static let privat = AppleCalendar(
        id: "demo-liste-privat", sourceID: "demo-quelle-icloud", sourceTitle: "iCloud",
        entity: .reminder, title: "Privat", colorHex: "#3FA35B", allowsModifications: true
    )
    static let nebenjob = AppleCalendar(
        id: "demo-liste-nebenjob", sourceID: "demo-quelle-mac", sourceTitle: "Auf meinem Mac",
        entity: .reminder, title: "Nebenjob", colorHex: "#9B59B6", allowsModifications: true
    )

    func seed() async throws {
        let calendar = clock.calendar
        let now = clock.now()
        let today = calendar.startOfDay(for: now)
        let deviceID = await store.deviceID()

        func day(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: today)
                ?? today.addingTimeInterval(TimeInterval(offset) * 86_400)
        }
        func time(_ offset: Int, _ hour: Int, _ minute: Int) -> Date {
            let start = day(offset)
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start)
                ?? start.addingTimeInterval(TimeInterval(hour * 3_600 + minute * 60))
        }
        func dateOnly(_ offset: Int) -> DueDate {
            DueDate(date: day(offset), hasTime: false)
        }

        // Andere Tage der laufenden Woche (Wochenbeginn des Kalenders): erst kommende, dann vergangene.
        let position = (calendar.component(.weekday, from: today) - calendar.firstWeekday + 7) % 7
        let weekOffsets = (1...6).filter { position + $0 <= 6 } + (1...6).map { -$0 }.filter { position + $0 >= 0 }
        let weekDay1 = weekOffsets[0]
        let weekDay2 = weekOffsets[1]
        let weekDay3 = weekOffsets[2]

        // MARK: Apple-Bestand

        for item in [Self.hochschule, Self.stundenplan, Self.studium, Self.privat, Self.nebenjob] {
            await apple.addCalendar(item)
        }
        await apple.setDefaultCalendar(Self.hochschule.id, for: .event)
        await apple.setDefaultCalendar(Self.studium.id, for: .reminder)

        func event(
            _ calendar: AppleCalendar, _ title: String, _ start: Date, _ end: Date,
            allDay: Bool = false, location: String? = nil, recurrence: RecurrenceRule? = nil
        ) async -> MaatCore.AppleEvent {
            await apple.externalCreateEvent(EventDraft(
                calendarID: calendar.id, title: title, start: start, end: end, isAllDay: allDay,
                location: location, recurrence: recurrence
            ))
        }
        func reminder(
            _ list: AppleCalendar, _ title: String, due: DueDate? = nil, priority: Int = 0,
            recurrence: RecurrenceRule? = nil
        ) async -> AppleReminder {
            await apple.externalCreateReminder(ReminderDraft(
                calendarID: list.id, title: title, due: due, priority: priority, recurrence: recurrence
            ))
        }
        func complete(_ reminder: AppleReminder, at date: Date) async {
            var patch = ReminderPatch()
            patch.isCompleted = .set(true)
            patch.completionDate = .set(date)
            await apple.externalUpdateReminder(reminder.key, patch)
        }

        // Termine heute: Serientermin, Arbeitsblock, zwei sich überschneidende Termine.
        _ = await event(
            Self.stundenplan, "Vorlesung Statistik", time(0, 8, 15), time(0, 10, 0), location: "Hörsaal 2",
            recurrence: RecurrenceRule(frequency: .weekly, interval: 1, occurrenceCount: 14)
        )
        let block = await event(Self.hochschule, "Arbeitsblock Übung 3", time(0, 13, 0), time(0, 15, 0))
        _ = await event(Self.hochschule, "Lerngruppe", time(0, 16, 0), time(0, 17, 30), location: "Bibliothek")
        _ = await event(Self.stundenplan, "Sprechstunde", time(0, 17, 0), time(0, 17, 45))
        // Termine in dieser Woche: ganztägig, Seminar, Kalendertermin als Frist.
        _ = await event(Self.hochschule, "Exkursion", day(weekDay1), day(weekDay1 + 1), allDay: true)
        _ = await event(Self.stundenplan, "Seminar Methoden", time(weekDay2, 10, 15), time(weekDay2, 12, 0))
        let projectDeadline = await event(
            Self.hochschule, "Abgabe Projektbericht", time(weekDay3, 12, 0), time(weekDay3, 12, 30)
        )

        // Aufgaben.
        _ = await reminder(Self.studium, "Übung 3 abgeben", due: DueDate(date: time(0, 18, 0), hasTime: true), priority: 1)
        let checklist1 = await reminder(Self.studium, "Übung 3: Aufgabe 1")
        let checklist2 = await reminder(Self.studium, "Übung 3: Aufgabe 2")
        let checklist3 = await reminder(Self.studium, "Übung 3: Aufgabe 3")
        _ = await reminder(Self.privat, "Bibliotheksbuch zurückgeben", due: dateOnly(-2))
        let earmarked = await reminder(Self.studium, "Zusammenfassung Kapitel 4")
        let registration = await reminder(Self.studium, "Prüfungsanmeldung", due: dateOnly(-1))
        let registrationDone = time(-1, 18, 0)
        await complete(registration, at: registrationDone)
        let talk = await reminder(Self.studium, "Seminarvortrag vorbereiten", due: dateOnly(6))
        let reading = await reminder(Self.studium, "Literatur sichten")
        let readingDone = time(-1, 15, 8)
        await complete(reading, at: readingDone)
        let slides = await reminder(Self.studium, "Folien gestalten", due: dateOnly(4))
        let feedback = await reminder(Self.studium, "Rückmeldung einholen")
        let revision = await reminder(Self.studium, "Projektbericht überarbeiten")
        let seriesDeadline = await reminder(Self.studium, "Frist Übungsserie", due: dateOnly(4))
        let partA = await reminder(Self.studium, "Übungsserie: Teil A")
        let partB = await reminder(Self.studium, "Übungsserie: Teil B", due: dateOnly(3))
        let weeklyRule = RecurrenceRule(frequency: .weekly, interval: 1)
        let weeklyReview = await reminder(Self.privat, "Wochenrückblick schreiben", due: dateOnly(1), recurrence: weeklyRule)
        let plants = await reminder(Self.privat, "Pflanzen giessen", due: dateOnly(1))
        let analysis = await reminder(Self.nebenjob, "Datenauswertung vorbereiten", due: dateOnly(3))
        _ = await reminder(Self.nebenjob, "Stundenrapport einreichen", due: dateOnly(5))

        // MARK: maat-Daten

        var changes: [RecordChange] = []

        let areaStudium = Area(
            id: ids.next(), name: "Studium",
            targetListID: Self.studium.id, targetCalendarID: Self.hochschule.id, sortIndex: 0
        )
        let areaPrivat = Area(id: ids.next(), name: "Privat", sortIndex: 1)
        let areaNebenjob = Area(id: ids.next(), name: "Nebenjob", sortIndex: 2)
        changes += [.upsert(areaStudium), .upsert(areaPrivat), .upsert(areaNebenjob)]

        changes += [
            .upsert(AreaSource(id: ids.next(), areaID: areaStudium.id, calendarID: Self.hochschule.id, entity: .event)),
            .upsert(AreaSource(id: ids.next(), areaID: areaStudium.id, calendarID: Self.stundenplan.id, entity: .event)),
            .upsert(AreaSource(id: ids.next(), areaID: areaStudium.id, calendarID: Self.studium.id, entity: .reminder)),
            .upsert(AreaSource(id: ids.next(), areaID: areaPrivat.id, calendarID: Self.privat.id, entity: .reminder)),
            .upsert(AreaSource(id: ids.next(), areaID: areaNebenjob.id, calendarID: Self.nebenjob.id, entity: .reminder)),
        ]

        changes.append(.upsert(CalendarSetting(id: ids.next(), calendarID: Self.hochschule.id, isFixed: true)))

        func record(
            _ event: MaatCore.AppleEvent, workBlock: Bool = false, deadline: Bool = false
        ) -> ItemRecord {
            ItemRecord(
                id: ids.next(),
                ref: event.key,
                state: .linked,
                lastKnown: ItemFingerprint(title: event.title, calendarID: event.key.calendarID, date: event.start, isCompleted: false),
                isWorkBlock: workBlock,
                isDeadline: deadline,
                createdAt: now
            )
        }
        func record(
            _ reminder: AppleReminder, completedAt: Date? = nil, deadline: Bool = false,
            parentID: MaatID? = nil, seriesID: MaatID? = nil, startedAt: Date? = nil
        ) -> ItemRecord {
            ItemRecord(
                id: ids.next(),
                ref: reminder.key,
                state: .linked,
                lastKnown: ItemFingerprint(
                    title: reminder.title, calendarID: reminder.key.calendarID, date: reminder.due?.date,
                    isCompleted: completedAt != nil, completionDate: completedAt
                ),
                isWorkBlock: false,
                isDeadline: deadline,
                parentID: parentID,
                seriesID: seriesID,
                startedAt: startedAt,
                createdAt: now
            )
        }

        // Arbeitsblock mit Checkliste aus drei Aufgaben.
        let blockItem = record(block, workBlock: true)
        let task1Item = record(checklist1)
        let task2Item = record(checklist2)
        let task3Item = record(checklist3)
        changes += [.upsert(blockItem), .upsert(task1Item), .upsert(task2Item), .upsert(task3Item)]
        for (index, task) in [task1Item, task2Item, task3Item].enumerated() {
            changes.append(.upsert(BlockTask(id: ids.next(), blockItemID: blockItem.id, taskItemID: task.id, sortIndex: index)))
        }

        // Vorgemerkt für heute, mit Schätzung.
        let earmarkedItem = record(earmarked)
        changes.append(.upsert(earmarkedItem))
        changes.append(.upsert(Earmark(id: ids.next(), itemID: earmarkedItem.id, day: DayKey(today, calendar: calendar))))

        // Aufgabe mit zwei Unteraufgaben, eine davon erledigt.
        let talkItem = record(talk, startedAt: readingDone)
        let readingItem = record(reading, completedAt: readingDone, parentID: talkItem.id, startedAt: time(-1, 14, 0))
        let slidesItem = record(slides, parentID: talkItem.id, startedAt: time(-1, 15, 10))
        changes += [.upsert(talkItem), .upsert(readingItem), .upsert(slidesItem)]

        // Schätzungen.
        changes += [
            .upsert(Estimate(id: ids.next(), itemID: task1Item.id, totalMinutes: 30)),
            .upsert(Estimate(id: ids.next(), itemID: earmarkedItem.id, totalMinutes: 60)),
            .upsert(Estimate(id: ids.next(), itemID: talkItem.id, totalMinutes: 240)),
        ]

        // Offene Voraussetzung; die blockierte Aufgabe verweist auf einen Kalendertermin als Frist.
        let feedbackItem = record(feedback)
        let revisionItem = record(revision)
        let projectDeadlineItem = record(projectDeadline, deadline: true)
        changes += [.upsert(feedbackItem), .upsert(revisionItem), .upsert(projectDeadlineItem)]
        changes.append(.upsert(Dependency(id: ids.next(), blockedItemID: revisionItem.id, prerequisiteItemID: feedbackItem.id)))
        changes.append(.upsert(DeadlineLink(id: ids.next(), deadlineItemID: projectDeadlineItem.id, taskItemID: revisionItem.id)))

        // Gemeinsame Frist (eigene Erinnerung) mit zwei Aufgaben.
        let seriesDeadlineItem = record(seriesDeadline, deadline: true)
        let partAItem = record(partA)
        let partBItem = record(partB)
        changes += [.upsert(seriesDeadlineItem), .upsert(partAItem), .upsert(partBItem)]
        changes += [
            .upsert(DeadlineLink(id: ids.next(), deadlineItemID: seriesDeadlineItem.id, taskItemID: partAItem.id)),
            .upsert(DeadlineLink(id: ids.next(), deadlineItemID: seriesDeadlineItem.id, taskItemID: partBItem.id)),
        ]

        // Wiederkehrende Aufgaben: «nach Kalender» (native Regel) und «ab Erledigung» (ohne native Regel).
        let calendarSeriesID = ids.next()
        let completionSeriesID = ids.next()
        let weeklyReviewItem = record(weeklyReview, seriesID: calendarSeriesID)
        let plantsItem = record(plants, seriesID: completionSeriesID)
        changes += [.upsert(weeklyReviewItem), .upsert(plantsItem)]
        changes += [
            .upsert(RecurringSeries(
                id: calendarSeriesID, recurrence: .calendar(weeklyRule),
                currentItemID: weeklyReviewItem.id, currentDue: weeklyReview.due
            )),
            .upsert(RecurringSeries(
                id: completionSeriesID, recurrence: .afterCompletion(RecurrenceInterval(value: 3, unit: .daily)),
                currentItemID: plantsItem.id, currentDue: plants.due
            )),
        ]

        // Eine Aufgabe in zwei Bereichen: Quelle «Nebenjob» und Einzelzuordnung zu «Studium».
        let analysisItem = record(analysis)
        changes.append(.upsert(analysisItem))
        changes.append(.upsert(AreaAssignment(id: ids.next(), areaID: areaStudium.id, itemID: analysisItem.id)))

        // Abgeschlossene Sitzung von gestern mit zwei Aufgaben und einer Pause.
        let session = WorkSession(id: ids.next(), createdAt: time(-1, 14, 0))
        changes.append(.upsert(session))
        let sessionEvents: [(SessionEventKind, MaatID?, Date)] = [
            (.start, readingItem.id, time(-1, 14, 0)),
            (.pause, nil, time(-1, 14, 40)),
            (.resume, nil, time(-1, 14, 45)),
            (.switchTask, slidesItem.id, time(-1, 15, 10)),
            (.stop, nil, time(-1, 15, 40)),
        ]
        for (kind, task, at) in sessionEvents {
            changes.append(.upsert(SessionEvent(
                id: ids.next(), sessionID: session.id, kind: kind, taskItemID: task, at: at, deviceID: deviceID
            )))
        }

        // Ausstehender Vorschlag aus einem MCP-Client: eine neue Aufgabe.
        let proposal = Proposal(
            id: ids.next(),
            origin: .mcp(clientName: "Demo-Client"),
            createdAt: now.addingTimeInterval(-15 * 60),
            status: .pending,
            actions: [
                ProposedAction(
                    id: ids.next(),
                    payload: .createTask(TaskDraft(
                        title: "Lernplan für die Prüfungswoche erstellen",
                        listID: Self.studium.id,
                        due: dateOnly(2),
                        priority: 0,
                        areaID: areaStudium.id,
                        isDeadline: false
                    ))
                ),
            ]
        )
        changes.append(.upsert(proposal))

        // Gespeichertes Gespräch.
        let selection = ModelSelection(providerID: ids.next(), modelID: "demo-modell")
        let conversation = Conversation(id: ids.next(), title: "Wochenplanung", createdAt: time(-1, 9, 0), selection: selection)
        changes.append(.upsert(conversation))
        changes += [
            .upsert(ChatMessage(
                id: ids.next(), conversationID: conversation.id, index: 0, role: .user,
                parts: [.text("Welche Fristen stehen diese Woche an?")]
            )),
            .upsert(ChatMessage(
                id: ids.next(), conversationID: conversation.id, index: 1, role: .assistant,
                parts: [.text("Diese Woche stehen die Frist der Übungsserie und die Abgabe des Projektberichts an.")],
                origin: selection
            )),
        ]

        try await store.apply(changes)
    }
}
