import CoreFoundation
import Foundation
import Testing
import MaatCore

@Suite("WP_0001 C1 MaatID und Generatoren")
struct WP0001MaatIDTests {
    @Test("Zwei neue IDs sind verschieden")
    func newIDsDiffer() {
        #expect(MaatID() != MaatID())
        let generator = RandomIDGenerator()
        #expect(generator.next() != generator.next())
    }

    @Test("Initialisierer übernimmt die UUID")
    func keepsRawUUID() {
        let uuid = UUID()
        #expect(MaatID(uuid).raw == uuid)
        #expect(MaatID(uuid) == MaatID(uuid))
    }

    @Test("Codable-Rundlauf erhält den Wert")
    func codableRoundTrip() throws {
        let id = MaatID()
        #expect(try WP0001Probe.roundTrip(id) == id)
        let list = [MaatID(), MaatID()]
        #expect(try WP0001Probe.roundTrip(list) == list)
    }

    @Test("description ist die UUID-Zeichenkette")
    func descriptionIsUUIDString() {
        let uuid = UUID()
        #expect(MaatID(uuid).description == uuid.uuidString)
    }
}

@Suite("WP_0001 C1 SystemClock")
struct WP0001SystemClockTests {
    @Test("Kalender: gregorianisch, Wochenbeginn Montag, aktuelle Zeitzone")
    func calendarProperties() {
        let calendar = SystemClock().calendar
        #expect(calendar.identifier == .gregorian)
        #expect(calendar.firstWeekday == 2)
        #expect(calendar.timeZone.identifier == TimeZone.current.identifier)
    }
}

@Suite("WP_0001 C1 DayKey")
struct WP0001DayKeyTests {
    @Test("Felder aus dem memberweisen Initialisierer")
    func memberwise() {
        let key = DayKey(year: 2026, month: 3, day: 5)
        #expect(key.year == 2026)
        #expect(key.month == 3)
        #expect(key.day == 5)
    }

    @Test("Aus Datum und Kalender (Europe/Zurich)")
    func fromDateAndCalendar() throws {
        let calendar = try WP0001Fixture.zurichCalendar()
        // 2026-12-07 08:00 Zürich
        #expect(DayKey(WP0001Fixture.base, calendar: calendar) == DayKey(year: 2026, month: 12, day: 7))
        // 2026-03-05 23:30 UTC ist in Zürich bereits der 6. März (00:30 MEZ)
        let lateUTC = Date(timeIntervalSince1970: 1_772_753_400)
        #expect(DayKey(lateUTC, calendar: calendar) == DayKey(year: 2026, month: 3, day: 6))
        // 2026-03-06 00:00 MEZ = 2026-03-05 23:00 UTC gehört zum 6. März, eine Sekunde davor zum 5. März
        let midnight = Date(timeIntervalSince1970: 1_772_751_600)
        #expect(DayKey(midnight, calendar: calendar) == DayKey(year: 2026, month: 3, day: 6))
        #expect(DayKey(midnight.addingTimeInterval(-1), calendar: calendar) == DayKey(year: 2026, month: 3, day: 5))
    }

    @Test("iso hat die Form YYYY-MM-DD und liest sich zurück")
    func isoForm() {
        let key = DayKey(year: 2026, month: 3, day: 5)
        #expect(key.iso == "2026-03-05")
        #expect(DayKey(iso: key.iso) == key)
        #expect(DayKey(year: 2026, month: 12, day: 31).iso == "2026-12-31")
        #expect(DayKey(iso: "2026-12-07") == DayKey(year: 2026, month: 12, day: 7))
        for key in [DayKey(year: 2024, month: 2, day: 29), DayKey(year: 2026, month: 10, day: 25), DayKey(year: 2027, month: 1, day: 1)] {
            #expect(DayKey(iso: key.iso) == key)
        }
    }

    @Test("Ungültige Zeichenkette ergibt nil", arguments: [
        "", "abc", "2026/03/05", "20260305", "2026-03", "2026-03-05-01", "2026-13-01", "2026-00-10", "2026-01-32", "2026-01-00", "YYYY-MM-DD",
    ])
    func invalidISO(_ text: String) {
        #expect(DayKey(iso: text) == nil)
    }

    @Test("Vergleich ordnet chronologisch")
    func chronologicalOrder() {
        let a = DayKey(year: 2025, month: 12, day: 31)
        let b = DayKey(year: 2026, month: 1, day: 1)
        let c = DayKey(year: 2026, month: 1, day: 31)
        let d = DayKey(year: 2026, month: 2, day: 1)
        let e = DayKey(year: 2026, month: 2, day: 10)
        #expect(a < b)
        #expect(b < c)
        #expect(c < d)
        #expect(d < e)
        #expect(!(d < d))
        #expect(!(e < a))
        #expect([e, c, a, d, b].sorted() == [a, b, c, d, e])
    }

    @Test("Codable-Rundlauf")
    func codableRoundTrip() throws {
        let key = DayKey(year: 2026, month: 12, day: 7)
        #expect(try WP0001Probe.roundTrip(key) == key)
    }

    @Test("start(in:) ist der lokale Tagesbeginn")
    func startOfDay() throws {
        let calendar = try WP0001Fixture.zurichCalendar()
        let key = DayKey(year: 2026, month: 12, day: 7)
        let start = key.start(in: calendar)
        // 2026-12-07 00:00 MEZ = 2026-12-06 23:00 UTC
        #expect(start == Date(timeIntervalSince1970: 1_796_598_000))
        #expect(DayKey(start, calendar: calendar) == key)
    }

    @Test("interval umfasst den lokalen Tag (24 Stunden)")
    func intervalRegularDay() throws {
        let calendar = try WP0001Fixture.zurichCalendar()
        let key = DayKey(year: 2026, month: 12, day: 7)
        let interval = key.interval(in: calendar)
        #expect(interval.start == key.start(in: calendar))
        #expect(interval.duration == 86_400)
        #expect(interval.end == DayKey(year: 2026, month: 12, day: 8).start(in: calendar))
        #expect(interval.contains(WP0001Fixture.base))
    }

    @Test("interval am Tag der Umstellung auf Sommerzeit hat 23 Stunden")
    func intervalSpringForward() throws {
        let calendar = try WP0001Fixture.zurichCalendar()
        let key = DayKey(year: 2026, month: 3, day: 29)
        let interval = key.interval(in: calendar)
        #expect(interval.start == Date(timeIntervalSince1970: 1_774_738_800))
        #expect(interval.end == Date(timeIntervalSince1970: 1_774_821_600))
        #expect(interval.duration == 82_800)
    }

    @Test("interval am Tag der Umstellung auf Winterzeit hat 25 Stunden")
    func intervalFallBack() throws {
        let calendar = try WP0001Fixture.zurichCalendar()
        let key = DayKey(year: 2026, month: 10, day: 25)
        let interval = key.interval(in: calendar)
        #expect(interval.start == Date(timeIntervalSince1970: 1_792_879_200))
        #expect(interval.end == Date(timeIntervalSince1970: 1_792_969_200))
        #expect(interval.duration == 90_000)
    }
}

@Suite("WP_0001 C1 FieldChange")
struct WP0001FieldChangeTests {
    @Test("keep, set(Wert) und set(nil) sind unterscheidbar")
    func distinguishable() {
        let keep = FieldChange<String?>.keep
        let setValue = FieldChange<String?>.set("WP0001")
        let setNil = FieldChange<String?>.set(nil)
        #expect(keep != setValue)
        #expect(keep != setNil)
        #expect(setValue != setNil)
        #expect(FieldChange<String>.keep != FieldChange<String>.set("a"))
        #expect(FieldChange<String>.set("a") != FieldChange<String>.set("b"))
        #expect(FieldChange<String>.set("a") == FieldChange<String>.set("a"))
    }

    @Test("Codable-Rundlauf erhält keep, set(Wert) und set(nil)")
    func codableRoundTrip() throws {
        for change in [FieldChange<String?>.keep, .set("WP0001"), .set(nil)] {
            #expect(try WP0001Probe.roundTrip(change) == change)
        }
        for change in [FieldChange<Int>.keep, .set(0), .set(42)] {
            #expect(try WP0001Probe.roundTrip(change) == change)
        }
        for change in [FieldChange<Date?>.keep, .set(WP0001Fixture.base), .set(nil)] {
            #expect(try WP0001Probe.roundTrip(change) == change)
        }
    }

    @Test("Rundlauf innerhalb eines Patch-Typs")
    func roundTripInsidePatch() throws {
        var patch = EventPatch()
        patch.notes = .set(nil)
        patch.location = .set("WP0001 Raum")
        patch.title = .set("WP0001 Titel")
        let decoded = try WP0001Probe.roundTrip(patch)
        #expect(decoded == patch)
        #expect(decoded.notes == .set(nil))
        #expect(decoded.start == .keep)
    }
}

@Suite("WP_0001 C1 JSONValue")
struct WP0001JSONValueTests {
    private struct NativeShape: Decodable {
        var flag: Bool
        var count: Double
        var text: String
        var nothing: String?
        var list: [Double]
        var nested: [String: String]
    }

    private static func isJSONBool(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    @Test("Kodiert als natives JSON")
    func encodesNative() throws {
        let value = JSONValue.object([
            "flag": .bool(true),
            "count": .number(2.5),
            "text": .string("WP0001"),
            "nothing": .null,
            "list": .array([.number(1), .number(2)]),
            "nested": .object(["k": .string("v")]),
        ])
        let data = try JSONEncoder().encode(value)

        let shape = try JSONDecoder().decode(NativeShape.self, from: data)
        #expect(shape.flag == true)
        #expect(shape.count == 2.5)
        #expect(shape.text == "WP0001")
        #expect(shape.nothing == nil)
        #expect(shape.list == [1, 2])
        #expect(shape.nested == ["k": "v"])

        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["nothing"] is NSNull)
        #expect(Self.isJSONBool(object["flag"]))
        #expect(!Self.isJSONBool(object["count"]))
        #expect((object["count"] as? NSNumber)?.doubleValue == 2.5)
        #expect(object["text"] as? String == "WP0001")
    }

    @Test("Liste mit allen Fällen kodiert nativ")
    func encodesNativeArray() throws {
        let value = JSONValue.array([
            .number(1), .string("a"), .bool(false), .null, .object(["k": .array([])]),
        ])
        let data = try JSONEncoder().encode(value)
        let array = try #require(try JSONSerialization.jsonObject(with: data) as? [Any])
        #expect(array.count == 5)
        #expect((array[0] as? NSNumber)?.doubleValue == 1)
        #expect(!Self.isJSONBool(array[0]))
        #expect(array[1] as? String == "a")
        #expect(Self.isJSONBool(array[2]))
        #expect((array[2] as? NSNumber)?.boolValue == false)
        #expect(array[3] is NSNull)
        let nested = try #require(array[4] as? [String: Any])
        #expect((nested["k"] as? [Any])?.isEmpty == true)
    }

    @Test("Dekodiert natives JSON")
    func decodesNative() throws {
        let text = #"{"a":1,"b":[true,null,"s",-3.25],"c":{"d":{"e":[]}},"f":false,"g":"x","h":null}"#
        let decoded = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        let expected = JSONValue.object([
            "a": .number(1),
            "b": .array([.bool(true), .null, .string("s"), .number(-3.25)]),
            "c": .object(["d": .object(["e": .array([])])]),
            "f": .bool(false),
            "g": .string("x"),
            "h": .null,
        ])
        #expect(decoded == expected)
    }

    @Test("Rundlauf verschachtelter Werte")
    func roundTrip() throws {
        let values: [JSONValue] = [
            .object([:]),
            .array([]),
            .array([.null, .bool(true), .bool(false), .number(0), .number(-1.5), .number(1e6), .string(""), .string("äöü \"zitat\"")]),
            .object([
                "liste": .array([.object(["tief": .array([.array([.string("x")])])])]),
                "leer": .null,
                "zahl": .number(42),
                "wahr": .bool(true),
            ]),
        ]
        for value in values {
            #expect(try WP0001Probe.roundTrip(value) == value)
        }
    }
}

@Suite("WP_0001 C1 und C11 Fehlertypen")
struct WP0001ErrorEqualityTests {
    private static let maatErrors: [MaatError] = [
        .notImplemented("x"), .accessDenied(.event), .readOnly(calendarID: "x"), .notFound("x"), .ambiguous("x"),
        .saveFailed("x"), .invalidInput("x"), .policyDenied("x"), .stale("x"), .persistence("x"), .unavailable("x"),
    ]

    private static let providerErrors: [ModelProviderError] = [
        .notConfigured, .unauthorized, .unreachable("x"), .rateLimited, .badRequest("x"), .server(500),
        .invalidResponse("x"), .cancelled,
    ]

    @Test("MaatError: gleich je Fall und Nutzlast, verschieden zwischen Fällen")
    func maatErrorEquality() {
        for (i, lhs) in Self.maatErrors.enumerated() {
            for (j, rhs) in Self.maatErrors.enumerated() {
                #expect((lhs == rhs) == (i == j), "\(lhs) gegen \(rhs)")
            }
        }
    }

    @Test("MaatError: Nutzlast entscheidet")
    func maatErrorPayload() {
        #expect(MaatError.notImplemented("a") == .notImplemented("a"))
        #expect(MaatError.notImplemented("a") != .notImplemented("b"))
        #expect(MaatError.accessDenied(.event) != .accessDenied(.reminder))
        #expect(MaatError.readOnly(calendarID: "a") != .readOnly(calendarID: "b"))
        #expect(MaatError.notFound("a") != .notFound("b"))
        #expect(MaatError.ambiguous("a") != .ambiguous("b"))
        #expect(MaatError.saveFailed("a") != .saveFailed("b"))
        #expect(MaatError.invalidInput("a") != .invalidInput("b"))
        #expect(MaatError.policyDenied("a") != .policyDenied("b"))
        #expect(MaatError.stale("a") != .stale("b"))
        #expect(MaatError.persistence("a") != .persistence("b"))
        #expect(MaatError.unavailable("a") != .unavailable("b"))
    }

    @Test("ModelProviderError: gleich je Fall und Nutzlast, verschieden zwischen Fällen")
    func providerErrorEquality() {
        for (i, lhs) in Self.providerErrors.enumerated() {
            for (j, rhs) in Self.providerErrors.enumerated() {
                #expect((lhs == rhs) == (i == j), "\(lhs) gegen \(rhs)")
            }
        }
        #expect(ModelProviderError.server(500) != .server(503))
        #expect(ModelProviderError.unreachable("a") != .unreachable("b"))
        #expect(ModelProviderError.badRequest("a") != .badRequest("b"))
        #expect(ModelProviderError.invalidResponse("a") != .invalidResponse("b"))
        #expect(ModelProviderError.server(500) == .server(500))
    }
}
