import Foundation
import Testing
import MaatCore
import MaatProviders

/// WP_0017, Zu testendes Verhalten 14–15: Ereignisstrom OpenAI-kompatibler Chat Completions.
@Suite("WP_0017 OpenAI-kompatibel: Strom", .timeLimit(.minutes(1)))
struct WP0017OpenAIStreamTests {
    private typealias F = WP0017Fixture
    private typealias S = WP0017SSE

    private func run(_ sse: String, cut: WP0017Cut = .whole,
                     ending: WP0017Ending = .finish) async throws -> WP0017Collected {
        let transport = WP0017Transport(.sse(sse, cut: cut, ending: ending))
        let provider = try F.openAI(transport)
        return try #require(await WP0017Stream.collect(provider.stream(F.request())))
    }

    // Text in zwei Stücken, zwei Werkzeugaufrufe mit verschiedenem `index`, deren Argumentstücke sich abwechseln.
    private static let toolResponse: String =
        S.chunk(#"{"role":"assistant"}"#)
        + S.contentChunk("Grüezi ")
        + S.contentChunk("mitenand ✓")
        + S.toolStartChunk(index: 0, id: "call_wp0017_a", name: "maat_agenda")
        + S.toolArgsChunk(index: 0, #"{"von": "2026-"#)
        + S.toolStartChunk(index: 1, id: "call_wp0017_b", name: "maat_bereiche")
        + S.toolArgsChunk(index: 0, #"12-07", "tage": 3}"#)
        + S.toolArgsChunk(index: 1, "{}")
        + S.finishChunk("tool_calls")
        + S.done

    private static let expectedToolEvents: [WP0017Event] = [
        .text("Grüezi "),
        .text("mitenand ✓"),
        .tool(ToolCall(id: "call_wp0017_a", name: "maat_agenda",
                       arguments: .object(["von": .string("2026-12-07"), "tage": .number(3)]))),
        .tool(ToolCall(id: "call_wp0017_b", name: "maat_bereiche", arguments: .object([:]))),
        .completed(.toolUse, opaque: nil, opaquePresent: false),
    ]

    @Test("14: Text in Stücken")
    func text() async throws {
        let collected = try await run(S.openAIText(["WP0017 ", "Grüezi ✓"]))
        #expect(collected.error == nil)
        #expect(collected.normalized == [
            .text("WP0017 "), .text("Grüezi ✓"), .completed(.endTurn, opaque: nil, opaquePresent: false),
        ])
    }

    @Test("14: Werkzeugaufrufe nach index gesammelt, am Ende ausgegeben, vor completed")
    func toolCalls() async throws {
        let collected = try await run(Self.toolResponse)
        #expect(collected.error == nil)
        #expect(collected.normalized == Self.expectedToolEvents)
    }

    @Test("14: Beliebig gestückelte Bytes ergeben dieselben Ereignisse", arguments: WP0017Cut.allCases)
    func chunking(_ cut: WP0017Cut) async throws {
        let collected = try await run(Self.toolResponse, cut: cut)
        #expect(collected.error == nil)
        #expect(collected.normalized == Self.expectedToolEvents)
    }

    @Test("14: data: [DONE] beendet den Strom, auch wenn der Körper offen bleibt")
    func doneEndsStream() async throws {
        let collected = try await run(S.openAIText(["WP0017"]), ending: .holdOpen)
        #expect(collected.error == nil)
        #expect(collected.normalized == [.text("WP0017"), .completed(.endTurn, opaque: nil, opaquePresent: false)])
    }

    @Test("15: finish_reason wird abgebildet; opaque ist nil", arguments: [
        ("stop", StopReason.endTurn),
        ("tool_calls", StopReason.toolUse),
        ("length", StopReason.maxTokens),
        ("content_filter", StopReason.refusal),
    ])
    func finishReason(_ raw: String, _ expected: StopReason) async throws {
        let collected = try await run(S.openAIText(["WP0017"], finish: raw))
        #expect(collected.error == nil)
        let completed = collected.events.filter { if case .completed = $0 { true } else { false } }
        #expect(completed.count == 1)
        guard case .completed(let stop, let opaque)? = collected.events.last else {
            Issue.record("letztes Ereignis ist nicht completed")
            return
        }
        #expect(stop == expected)
        #expect(opaque == nil)
    }
}
