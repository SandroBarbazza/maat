import Foundation
import Testing
import MaatCore
import MaatFakes

/// v1/WP_0006 — `SlotFinder` (rein): Raster, Tagesfenster, Suchbereich, Nähe, Übergangszeit, Reihenfolge.
/// Erwartungswerte von Hand aus L17 und WP_0006 «Umfang» 1 berechnet (Einstellungen `.standard`:
/// 07:00–22:00, Übergangszeit 10, Raster 5, Suche 7 Tage; Strafe 30 Minuten).
@Suite("WP_0006 SlotFinder")
struct WP0006SlotFinderTests {
    private typealias T = WP0006Time

    private static func busy(_ title: String, _ start: Date, _ end: Date) -> BusyInterval {
        BusyInterval(interval: DateInterval(start: start, end: end), title: title, isFixed: true)
    }

    private static func slots(
        minutes: Int,
        near reference: Date,
        earliest: Date,
        busy: [BusyInterval] = [],
        limit: Int
    ) -> [SlotCandidate] {
        SlotFinder.slots(
            duration: T.minutes(minutes),
            near: reference,
            earliest: earliest,
            busy: busy,
            settings: .standard,
            calendar: T.calendar,
            limit: limit
        )
    }

    // MARK: Reihenfolge und limit

    @Test("Ohne Belegung: nach score, dann Beginn; limit begrenzt")
    func orderingAndLimit() {
        let reference = T.dec(8, 10)
        let three = Self.slots(minutes: 30, near: reference, earliest: T.dec(8, 7), limit: 3)
        #expect(three.map(\.interval.start) == [T.dec(8, 10), T.dec(8, 9, 55), T.dec(8, 10, 5)])
        #expect(three.map(\.interval.duration) == [1_800, 1_800, 1_800])
        #expect(three.map(\.distanceMinutes) == [0, 5, 5])
        #expect(three.map(\.score) == [0, 5, 5])
        #expect(three.allSatisfy { $0.tightNeighbor == nil })

        let one = Self.slots(minutes: 30, near: reference, earliest: T.dec(8, 7), limit: 1)
        #expect(one.map(\.interval.start) == [T.dec(8, 10)])

        let none = Self.slots(minutes: 30, near: reference, earliest: T.dec(8, 7), limit: 0)
        #expect(none.isEmpty)
    }

    @Test("Kein Kandidat beginnt vor earliest")
    func earliestCutsOff() {
        let result = Self.slots(minutes: 30, near: T.dec(8, 10), earliest: T.dec(8, 10), limit: 3)
        #expect(result.map(\.interval.start) == [T.dec(8, 10), T.dec(8, 10, 5), T.dec(8, 10, 10)])
        #expect(result.map(\.score) == [0, 5, 10])

        let many = Self.slots(minutes: 30, near: T.dec(8, 10), earliest: T.dec(8, 10), limit: 400)
        #expect(!many.isEmpty)
        #expect(many.allSatisfy { $0.interval.start >= T.dec(8, 10) })
    }

    // MARK: Berührung und Raster

    @Test("Berührung ist keine Überschneidung; überschneidende Kandidaten fehlen")
    func touchingIsAllowed() throws {
        let lecture = Self.busy("Vorlesung", T.dec(8, 10), T.dec(8, 11))
        let result = Self.slots(minutes: 30, near: T.dec(8, 11), earliest: T.dec(8, 7), busy: [lecture], limit: 500)

        let after = try #require(result.first { $0.interval.start == T.dec(8, 11) })
        #expect(after.distanceMinutes == 0)
        #expect(after.tightNeighbor == "Vorlesung")
        #expect(after.gapMinutes == 0)
        #expect(after.score == 30)

        let before = try #require(result.first { $0.interval.end == T.dec(8, 10) })
        #expect(before.interval.start == T.dec(8, 9, 30))
        #expect(before.distanceMinutes == 90)
        #expect(before.tightNeighbor == "Vorlesung")
        #expect(before.gapMinutes == 0)
        #expect(before.score == 120)

        #expect(!result.contains { WP0006World.overlaps($0.interval, lecture.interval) })
    }

    @Test("Raster fünf Minuten: Kandidaten nur auf dem Raster, Lücke nach 10:58 erst ab 11:00")
    func gridOfFiveMinutes() throws {
        let lecture = Self.busy("Vorlesung", T.dec(8, 10), T.dec(8, 10, 58))
        let result = Self.slots(minutes: 30, near: T.dec(8, 10, 30), earliest: T.dec(8, 7), busy: [lecture], limit: 200)

        let best = try #require(result.first)
        #expect(best.interval.start == T.dec(8, 11, 10))
        #expect(best.distanceMinutes == 40)
        #expect(best.tightNeighbor == nil)
        #expect(best.score == 40)

        let tight = try #require(result.first { $0.interval.start == T.dec(8, 11) })
        #expect(tight.tightNeighbor == "Vorlesung")
        #expect(tight.gapMinutes == 2)
        #expect(tight.score == 60)

        #expect(!result.contains { $0.interval.start == T.dec(8, 10, 58) })
        #expect(result.allSatisfy { T.localMinuteOfDay($0.interval.start) % 5 == 0 && T.localSecond($0.interval.start) == 0 })
    }

    // MARK: Nähe und Übergangszeit (P8)

    @Test("P8 Nähe: bei vergleichbarer Übergangszeit gewinnt das nähere Fenster")
    func proximityWins() {
        let lecture = Self.busy("Vorlesung", T.dec(8, 9), T.dec(8, 11, 30))
        let result = Self.slots(minutes: 60, near: T.dec(8, 10), earliest: T.dec(8, 7), busy: [lecture], limit: 6)
        // 11:40 (100), 11:45 (105), 11:50 (110), 11:55 (115), 11:30 knapp (90 + 30), 12:00 (120);
        // davor erst 07:50 (130).
        #expect(result.map(\.interval.start) == [
            T.dec(8, 11, 40), T.dec(8, 11, 45), T.dec(8, 11, 50), T.dec(8, 11, 55), T.dec(8, 11, 30), T.dec(8, 12),
        ])
        #expect(result.map(\.score) == [100, 105, 110, 115, 120, 120])
        #expect(result.map(\.distanceMinutes) == [100, 105, 110, 115, 90, 120])
        #expect(result.map(\.tightNeighbor) == [nil, nil, nil, nil, "Vorlesung", nil])
    }

    @Test("P8 Übergangszeit: das anstossende Fenster verliert gegen zehn Minuten Luft")
    func tightTransitionLoses() throws {
        let lecture = Self.busy("Vorlesung", T.dec(8, 10), T.dec(8, 11, 30))
        let result = Self.slots(minutes: 60, near: T.dec(8, 11, 30), earliest: T.dec(8, 7), busy: [lecture], limit: 5)
        #expect(result.map(\.interval.start) == [
            T.dec(8, 11, 40), T.dec(8, 11, 45), T.dec(8, 11, 50), T.dec(8, 11, 55), T.dec(8, 11, 30),
        ])
        #expect(result.map(\.score) == [10, 15, 20, 25, 30])
        let touching = try #require(result.last)
        #expect(touching.distanceMinutes == 0)
        #expect(touching.tightNeighbor == "Vorlesung")
        #expect(touching.gapMinutes == 0)
    }

    @Test("Nur knappe Fenster: das beste trägt Nachbar und Abstand")
    func onlyTightWindows() {
        let busy = [
            Self.busy("Vorlesung", T.dec(1, 0), T.dec(8, 11)),
            Self.busy("Seminar", T.dec(8, 12, 15), T.dec(20, 0)),
        ]
        let result = Self.slots(minutes: 60, near: T.dec(8, 10), earliest: T.dec(7, 6), busy: busy, limit: 10)
        #expect(result.map(\.interval.start) == [T.dec(8, 11), T.dec(8, 11, 5), T.dec(8, 11, 10), T.dec(8, 11, 15)])
        #expect(result.map(\.distanceMinutes) == [60, 65, 70, 75])
        #expect(result.map(\.tightNeighbor) == ["Vorlesung", "Vorlesung", "Seminar", "Seminar"])
        #expect(result.map(\.gapMinutes) == [0, 5, 5, 0])
        #expect(result.map(\.score) == [90, 95, 100, 105])
    }

    @Test("score = Abstand plus 30 bei knappem Nachbarn; sortiert nach score, dann Beginn")
    func scoreFormulaAndSorting() {
        let busy = [
            Self.busy("Vorlesung", T.dec(8, 9), T.dec(8, 11, 30)),
            Self.busy("Seminar", T.dec(8, 13), T.dec(8, 14, 2)),
        ]
        let reference = T.dec(8, 12)
        let result = Self.slots(minutes: 45, near: reference, earliest: T.dec(7, 6), busy: busy, limit: 300)
        #expect(result.count == 300)
        for candidate in result {
            let distance = Int((abs(candidate.interval.start.timeIntervalSince(reference)) / 60).rounded())
            #expect(candidate.distanceMinutes == distance)
            #expect(candidate.score == distance + (candidate.tightNeighbor == nil ? 0 : 30))
            #expect(candidate.interval.duration == T.minutes(45))
            #expect(!busy.contains { WP0006World.overlaps($0.interval, candidate.interval) })
        }
        for (lhs, rhs) in zip(result, result.dropFirst()) {
            let ordered = lhs.score < rhs.score || (lhs.score == rhs.score && lhs.interval.start < rhs.interval.start)
            #expect(ordered)
        }
    }

    // MARK: Tagesfenster

    @Test("Tagesfenster: Kandidaten liegen ganz zwischen 07:00 und 22:00")
    func dayWindow() {
        let late = Self.slots(minutes: 60, near: T.dec(8, 21, 45), earliest: T.dec(7, 6), limit: 1)
        #expect(late.map(\.interval.start) == [T.dec(8, 21)])
        #expect(late.map(\.distanceMinutes) == [45])

        let early = Self.slots(minutes: 60, near: T.dec(8, 5), earliest: T.dec(7, 6), limit: 1)
        #expect(early.map(\.interval.start) == [T.dec(8, 7)])
        #expect(early.map(\.distanceMinutes) == [120])

        // Mindestens die Tage 7. bis 14. Dezember liegen im Suchbereich: je Tag 181 Kandidaten (07:00 bis 21:00).
        let all = Self.slots(minutes: 60, near: T.dec(8, 12), earliest: T.dec(7, 6), limit: 5_000)
        #expect(all.count >= 8 * 181)
        #expect(all.allSatisfy {
            T.sameLocalDay($0.interval.start, $0.interval.end)
                && T.localMinuteOfDay($0.interval.start) >= 7 * 60
                && T.localMinuteOfDay($0.interval.end) <= 22 * 60
        })
    }

    @Test("Tag mit Umstellung auf Sommerzeit: Tagesfenster nach Wanduhr 07:00–22:00")
    func daylightSavingDay() throws {
        // Fixture-Prüfung: 07:00 und 22:00 Wanduhr am 28.03.2027.
        #expect(T.localMinuteOfDay(T.dstDaySeven) == 7 * 60)
        #expect(T.localMinuteOfDay(T.dstDayTwentyTwo) == 22 * 60)
        #expect(T.dstDaySeven.timeIntervalSince(T.dstDayMidnight) == 6 * 3_600)

        let first = Self.slots(minutes: 30, near: T.dstDaySeven, earliest: T.dstDayMidnight, limit: 1)
        #expect(first.map(\.interval.start) == [T.dstDaySeven])
        #expect(first.map(\.distanceMinutes) == [0])

        let sameDay = Self.slots(minutes: 30, near: T.dstDaySeven, earliest: T.dstDayMidnight, limit: 400)
            .filter { T.sameLocalDay($0.interval.start, T.dstDaySeven) }
        #expect(sameDay.allSatisfy {
            $0.interval.start >= T.dstDaySeven && $0.interval.end <= T.dstDayTwentyTwo
        })
        #expect(sameDay.contains { $0.interval.start == T.dstDayTwentyTwo.addingTimeInterval(-1_800) })
        #expect(sameDay.count == 175)
    }

    // MARK: Suchbereich

    @Test("searchDays: Fenster am sechsten Tag danach wird gefunden")
    func searchFindsWithinRange() throws {
        let exam = Self.busy("Klausurphase", T.dec(1, 0), T.dec(13, 22))
        let result = Self.slots(minutes: 60, near: T.dec(8, 14), earliest: T.dec(7, 6), busy: [exam], limit: 1)
        let best = try #require(result.first)
        #expect(best.interval.start == T.dec(14, 7))
        #expect(best.distanceMinutes == 6 * 1_440 - 7 * 60)
        #expect(best.tightNeighbor == nil)
    }

    @Test("searchDays: nichts frei innerhalb von sieben Tagen → keine Kandidaten")
    func searchIsBounded() {
        let exam = Self.busy("Klausurphase", T.dec(1, 0), T.dec(15, 22))
        let result = Self.slots(minutes: 60, near: T.dec(8, 14), earliest: T.dec(7, 6), busy: [exam], limit: 10)
        #expect(result.isEmpty)
    }

    @Test("searchDays gilt auch vor dem Bezugstag, soweit earliest es zulässt")
    func searchBeforeReference() throws {
        let exam = Self.busy("Klausurphase", T.dec(7, 0), T.dec(15, 22))
        let result = Self.slots(minutes: 30, near: T.dec(8, 14), earliest: T.dec(4, 0), busy: [exam], limit: 1)
        let best = try #require(result.first)
        #expect(best.interval.start == T.dec(6, 21, 30))
        #expect(best.distanceMinutes == 2_430)
        #expect(best.tightNeighbor == nil)
    }
}
