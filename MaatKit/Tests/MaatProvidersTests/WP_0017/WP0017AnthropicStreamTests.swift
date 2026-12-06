import Foundation
import Testing
import MaatCore
import MaatProviders

/// WP_0017, Zu testendes Verhalten 5–7: Ereignisstrom der Anthropic Messages API.
@Suite("WP_0017 Anthropic: Strom", .timeLimit(.minutes(1)))
struct WP0017AnthropicStreamTests {
    private typealias F = WP0017Fixture
    private typealias S = WP0017SSE

    private func run(_ sse: String, cut: WP0017Cut = .whole) async throws -> WP0017Collected {
        let transport = WP0017Transport(.sse(sse, cut: cut))
        let provider = try F.anthropic(transport)
        return try #require(await WP0017Stream.collect(provider.stream(F.request())))
    }

    // Antwort mit Denkblock, Text in zwei Stücken (mit Mehrbyte-Zeichen), Werkzeugaufruf mit verteiltem JSON,
    // unbekanntem Blocktyp und `ping` dazwischen.
    private static let unknownBlock = #"{"type":"wp0017_neuer_block","inhalt":{"x":1,"liste":["a","b"]}}"#
    private static let fullResponse: String =
        S.messageStart
        + S.blockStart(0, #"{"type":"thinking","thinking":""}"#)
        + S.thinkingDelta(0, "WP0017 überlege")
        + S.signatureDelta(0, "wp0017-signatur")
        + S.blockStop(0)
        + S.ping
        + S.textBlockStart(1)
        + S.textDelta(1, "Grüezi ")
        + S.textDelta(1, "mitenand ✓")
        + S.blockStop(1)
        + S.toolBlockStart(2, id: "toolu_wp0017_a", name: "maat_agenda")
        + S.jsonDelta(2, #"{"von": "2026-"#)
        + S.ping
        + S.jsonDelta(2, #"12-07", "tage""#)
        + S.jsonDelta(2, #": 3}"#)
        + S.blockStop(2)
        + S.blockStart(3, unknownBlock)
        + S.blockStop(3)
        + S.messageDelta("tool_use")
        + S.messageStop

    @Test("5: Text in mehreren Stücken, Werkzeugaufruf mit verteiltem JSON, completed am Ende")
    func textAndToolCall() async throws {
        let collected = try await run(Self.fullResponse)
        #expect(collected.error == nil)
        let events = collected.normalized
        try #require(events.count == 4)
        #expect(events[0] == .text("Grüezi "))
        #expect(events[1] == .text("mitenand ✓"))
        #expect(events[2] == .tool(F.callA))
        guard case .completed(let stop, _, let present) = events[3] else {
            Issue.record("letztes Ereignis ist nicht completed")
            return
        }
        #expect(stop == .toolUse)
        #expect(present)
    }

    @Test("5: Zwei Werkzeugaufrufe in einer Antwort")
    func twoToolCalls() async throws {
        let sse = S.messageStart
            + S.textBlockStart(0) + S.textDelta(0, "WP0017 Zwei Abfragen.") + S.blockStop(0)
            + S.toolBlockStart(1, id: F.callA.id, name: F.callA.name)
            + S.jsonDelta(1, #"{"von":"2026-12-07","#) + S.jsonDelta(1, #""tage":3}"#) + S.blockStop(1)
            + S.toolBlockStart(2, id: F.callB.id, name: F.callB.name)
            + S.jsonDelta(2, "{}") + S.blockStop(2)
            + S.messageDelta("tool_use") + S.messageStop
        let collected = try await run(sse)
        #expect(collected.error == nil)
        let events = collected.normalized
        try #require(events.count == 4)
        #expect(events[0] == .text("WP0017 Zwei Abfragen."))
        #expect(events[1] == .tool(F.callA))
        #expect(events[2] == .tool(F.callB))
        #expect(events[3].isCompleted)
    }

    @Test("5: Beliebig gestückelte Bytes ergeben dieselben Ereignisse", arguments: WP0017Cut.allCases)
    func chunking(_ cut: WP0017Cut) async throws {
        let reference = try await run(Self.fullResponse, cut: .whole)
        let collected = try await run(Self.fullResponse, cut: cut)
        #expect(collected.error == nil)
        #expect(collected.normalized == reference.normalized)
        #expect(collected.normalized.count == 4)
    }

    @Test("6: stop_reason wird abgebildet", arguments: [
        ("end_turn", StopReason.endTurn),
        ("tool_use", StopReason.toolUse),
        ("max_tokens", StopReason.maxTokens),
        ("refusal", StopReason.refusal),
    ])
    func stopReason(_ raw: String, _ expected: StopReason) async throws {
        let collected = try await run(S.anthropicText(["WP0017"], stopReason: raw))
        #expect(collected.error == nil)
        guard case .completed(let stop, let opaque)? = collected.events.last else {
            Issue.record("letztes Ereignis ist nicht completed")
            return
        }
        #expect(stop == expected)
        #expect(opaque != nil)
    }

    @Test("6: Unbekannter stop_reason → other")
    func unknownStopReason() async throws {
        let collected = try await run(S.anthropicText(["WP0017"], stopReason: "wp0017_unbekannt"))
        #expect(collected.error == nil)
        guard case .completed(let stop, _)? = collected.events.last else {
            Issue.record("letztes Ereignis ist nicht completed")
            return
        }
        guard case .other = stop else {
            Issue.record("erwartet .other, erhalten \(stop)")
            return
        }
    }

    @Test("6: Genau ein completed, und zwar als letztes Ereignis")
    func completedOnceAtEnd() async throws {
        let collected = try await run(Self.fullResponse)
        let completed = collected.events.filter { if case .completed = $0 { true } else { false } }
        #expect(completed.count == 1)
        #expect(collected.normalized.last?.isCompleted == true)
    }

    @Test("6: opaque enthält alle Blöcke in Originalform und Reihenfolge, mit Denkblock samt Signatur und unbekanntem Typ")
    func opaqueBlocks() async throws {
        let collected = try await run(Self.fullResponse)
        guard case .completed(_, let opaque)? = collected.events.last else {
            Issue.record("letztes Ereignis ist nicht completed")
            return
        }
        let blocks = try #require(WP0017JSON.parse(opaque).array, "opaque ist keine JSON-Liste von Blöcken")
        try #require(blocks.count == 4)

        #expect(blocks[0]["type"].string == "thinking")
        #expect(blocks[0]["thinking"].string == "WP0017 überlege")
        #expect(blocks[0]["signature"].string == "wp0017-signatur")

        #expect(blocks[1]["type"].string == "text")
        #expect(blocks[1]["text"].string == "Grüezi mitenand ✓")

        #expect(blocks[2]["type"].string == "tool_use")
        #expect(blocks[2]["id"].string == F.callA.id)
        #expect(blocks[2]["name"].string == F.callA.name)
        #expect(blocks[2]["input"].value == F.callA.arguments)

        #expect(blocks[3].value == WP0017JSON.parse(Self.unknownBlock).value, "unbekannter Block unverändert")
    }

    @Test("7: Nicht lesbares Werkzeug-JSON → toolCall mit arguments .null, kein Abbruch")
    func unreadableToolJSON() async throws {
        let sse = S.messageStart
            + S.toolBlockStart(0, id: "toolu_wp0017_kaputt", name: "maat_agenda")
            + S.jsonDelta(0, #"{"von": "#) + S.jsonDelta(0, "2026-12")
            + S.blockStop(0)
            + S.textBlockStart(1) + S.textDelta(1, "WP0017 weiter") + S.blockStop(1)
            + S.messageDelta("tool_use") + S.messageStop
        let collected = try await run(sse)
        #expect(collected.error == nil)
        let events = collected.normalized
        try #require(events.count == 3)
        #expect(events[0] == .tool(ToolCall(id: "toolu_wp0017_kaputt", name: "maat_agenda", arguments: .null)))
        #expect(events[1] == .text("WP0017 weiter"))
        #expect(events[2].isCompleted)
    }

    @Test("ping wird ignoriert")
    func pingIgnored() async throws {
        let sse = S.messageStart + S.ping + S.textBlockStart(0) + S.ping + S.textDelta(0, "WP0017")
            + S.ping + S.blockStop(0) + S.messageDelta("end_turn") + S.ping + S.messageStop
        let collected = try await run(sse)
        #expect(collected.error == nil)
        let events = collected.normalized
        try #require(events.count == 2)
        #expect(events[0] == .text("WP0017"))
        #expect(events[1].isCompleted)
    }
}
