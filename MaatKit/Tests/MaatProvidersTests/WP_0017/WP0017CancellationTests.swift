import Foundation
import Testing
import MaatCore
import MaatProviders

/// WP_0017, Zu testendes Verhalten 8 (abgebrochener Task) für beide Anbieter: Abbruch → `cancelled`, und der
/// Abbruch erreicht den Transport. Synchronisation über Signale mit Frist, nicht über feste Pausen.
@Suite("WP_0017 Anbieter: Abbruch", .timeLimit(.minutes(1)))
struct WP0017CancellationTests {
    private typealias F = WP0017Fixture
    private typealias S = WP0017SSE

    enum Kind: String, CaseIterable, Sendable { case anthropic, openAICompatible }

    private func provider(_ kind: Kind, _ transport: WP0017Transport) throws -> any ModelProvider {
        switch kind {
        case .anthropic: return try F.anthropic(transport)
        case .openAICompatible: return try F.openAI(transport)
        }
    }

    /// Erstes Ereignis eines Textstroms, danach bleibt der Körper offen.
    private func openingEvents(_ kind: Kind) -> String {
        switch kind {
        case .anthropic: return S.messageStart + S.textBlockStart(0) + S.textDelta(0, "WP0017 erstes")
        case .openAICompatible: return S.chunk(#"{"role":"assistant"}"#) + S.contentChunk("WP0017 erstes")
        }
    }

    @Test("listModels in abgebrochenem Task → cancelled; der Abbruch erreicht den Transport", arguments: Kind.allCases)
    func listModelsCancelled(_ kind: Kind) async throws {
        let transport = WP0017Transport(.hanging)
        let provider = try provider(kind, transport)
        let outcome = WP0017Signal<Result<[ModelInfo], any Error>>()
        let task = Task {
            do { outcome.send(.success(try await provider.listModels())) } catch { outcome.send(.failure(error)) }
        }
        try #require(await transport.sendStarted.next() != nil, "Transport wurde nicht aufgerufen")
        task.cancel()
        let result = try #require(await outcome.next(), "listModels kehrt nach dem Abbruch nicht zurück")
        guard case .failure(let error) = result else {
            Issue.record("listModels liefert nach dem Abbruch einen Wert")
            return
        }
        #expect(error as? ModelProviderError == .cancelled)
        #expect(await transport.sendCancelled.next() != nil)
    }

    @Test("Strom: Abbruch des lesenden Tasks beendet den Strom und den Antwortkörper", arguments: Kind.allCases)
    func streamConsumerCancelledDuringBody(_ kind: Kind) async throws {
        let transport = WP0017Transport(.sse(openingEvents(kind), ending: .holdOpen))
        let stream = try provider(kind, transport).stream(F.request())
        let received = WP0017Signal<ModelEvent>()
        let done = WP0017Signal<WP0017Collected>()
        let reader = Task {
            var events: [ModelEvent] = []
            do {
                for try await event in stream {
                    events.append(event)
                    received.send(event)
                }
                done.send(WP0017Collected(events: events, error: nil))
            } catch {
                done.send(WP0017Collected(events: events, error: error))
            }
        }
        let first = try #require(await received.next(), "erstes Ereignis kommt nicht, solange der Körper offen ist")
        #expect(first == .textDelta("WP0017 erstes"))
        reader.cancel()

        let collected = try #require(await done.next(), "Strom endet nach dem Abbruch nicht")
        #expect(collected.events == [.textDelta("WP0017 erstes")])
        if let error = collected.error {
            #expect(error as? ModelProviderError == .cancelled)
        }
        #expect(await transport.bodyTerminated.next() != nil, "Antwortkörper wird nach dem Abbruch weiter gelesen")
    }

    @Test("Strom: Abbruch während des Verbindungsaufbaus erreicht den Transport", arguments: Kind.allCases)
    func streamConsumerCancelledDuringSend(_ kind: Kind) async throws {
        let transport = WP0017Transport(.hanging)
        let stream = try provider(kind, transport).stream(F.request())
        let done = WP0017Signal<WP0017Collected>()
        let reader = Task {
            var events: [ModelEvent] = []
            do {
                for try await event in stream { events.append(event) }
                done.send(WP0017Collected(events: events, error: nil))
            } catch {
                done.send(WP0017Collected(events: events, error: error))
            }
        }
        try #require(await transport.sendStarted.next() != nil, "Transport wurde nicht aufgerufen")
        reader.cancel()
        let collected = try #require(await done.next(), "Strom endet nach dem Abbruch nicht")
        #expect(collected.events.isEmpty)
        if let error = collected.error {
            #expect(error as? ModelProviderError == .cancelled)
        }
        #expect(await transport.sendCancelled.next() != nil, "Abbruch erreicht den Transport nicht")
    }

    @Test("Strom: CancellationError des Transports → cancelled", arguments: Kind.allCases)
    func transportCancellationError(_ kind: Kind) async throws {
        let stream = try provider(kind, WP0017Transport(.failing(CancellationError()))).stream(F.request())
        let collected = try #require(await WP0017Stream.collect(stream))
        #expect(collected.providerError == .cancelled)
    }

    @Test("Strom: CancellationError aus dem Antwortkörper → cancelled, bisherige Ereignisse bleiben",
          arguments: Kind.allCases)
    func bodyCancellationError(_ kind: Kind) async throws {
        let reply = WP0017Reply.sse(openingEvents(kind), ending: .fail(CancellationError()))
        let collected = try #require(await WP0017Stream.collect(try provider(kind, WP0017Transport(reply)).stream(F.request())))
        #expect(collected.events == [.textDelta("WP0017 erstes")])
        #expect(collected.providerError == .cancelled)
    }

    @Test("listModels: CancellationError des Transports → cancelled", arguments: Kind.allCases)
    func listModelsCancellationError(_ kind: Kind) async throws {
        let provider = try provider(kind, WP0017Transport(.failing(CancellationError())))
        let error = await WP0017Stream.failure { try await provider.listModels() }
        #expect(error as? ModelProviderError == .cancelled)
    }
}
