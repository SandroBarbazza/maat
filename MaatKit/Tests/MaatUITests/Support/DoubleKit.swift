import Foundation
import Synchronization

// Gemeinsamer Baukasten der UI-Test-Doubles (WP_0007, danach unverändert).
//
// Jedes Double zeichnet seine Aufrufe als `Call` auf, liefert vorgegebene Antworten und wirft
// auf Wunsch je Methode einen Fehler. Ströme sind über `ControllableStream` bzw.
// `ControllableThrowingStream` vom Test steuerbar. Mit `CallGate` lässt sich ein Aufruf
// anhalten, um Zwischenzustände («lädt», «speichert») zu prüfen. Nichts hier bricht ab.

/// Fehler, den Doubles auf Wunsch werfen. Gleichheit über die Bezeichnung.
struct DoubleError: Error, Equatable, Sendable, CustomStringConvertible {
    var label: String

    init(_ label: String = "Testfehler") {
        self.label = label
    }

    var description: String { label }
}

/// Ein aufgezeichneter Aufruf; `method` benennt die Methode unabhängig von den Argumenten.
protocol DoubleCall: Sendable {
    associatedtype Method: Hashable & Sendable
    var method: Method { get }
}

/// Aufzeichnung, Fehlervorgaben, Haltepunkte und Rückruf eines Doubles. Threadsicher.
final class DoubleCore<Call: DoubleCall>: Sendable {
    typealias Method = Call.Method

    private struct State {
        var calls: [Call] = []
        var failures: [Method: any Error] = [:]
        var gates: [Method: CallGate] = [:]
        var onCall: (@Sendable (Call) -> Void)?
    }

    private let state = Mutex(State())

    init() {}

    /// Alle Aufrufe in Reihenfolge.
    var calls: [Call] {
        state.withLock { $0.calls }
    }

    func resetCalls() {
        state.withLock { $0.calls.removeAll() }
    }

    func fail(_ method: Method, with error: any Error) {
        state.withLock { $0.failures[method] = error }
    }

    func succeed(_ method: Method) {
        state.withLock { _ = $0.failures.removeValue(forKey: method) }
    }

    func hold(_ method: Method, at gate: CallGate) {
        state.withLock { $0.gates[method] = gate }
    }

    func release(_ method: Method) {
        state.withLock { _ = $0.gates.removeValue(forKey: method) }
    }

    func setOnCall(_ hook: (@Sendable (Call) -> Void)?) {
        state.withLock { $0.onCall = hook }
    }

    /// Zeichnet synchron auf, ruft den Rückruf und liefert den vorgegebenen Fehler (ohne Haltepunkt).
    func enterSync(_ call: Call) -> (any Error)? {
        let (hook, failure) = state.withLock { state -> ((@Sendable (Call) -> Void)?, (any Error)?) in
            state.calls.append(call)
            return (state.onCall, state.failures[call.method])
        }
        hook?(call)
        return failure
    }

    /// Zeichnet auf, ruft den Rückruf und wartet am Haltepunkt der Methode, falls gesetzt.
    func pass(_ call: Call) async {
        let (hook, gate) = state.withLock { state -> ((@Sendable (Call) -> Void)?, CallGate?) in
            state.calls.append(call)
            return (state.onCall, state.gates[call.method])
        }
        hook?(call)
        if let gate {
            await gate.pass()
        }
    }

    /// Wie `pass`, wirft danach den vorgegebenen Fehler der Methode.
    func enter(_ call: Call) async throws {
        await pass(call)
        if let failure = state.withLock({ $0.failures[call.method] }) {
            throw failure
        }
    }
}

/// Gemeinsame Bedienung aller Doubles.
protocol RecordingDouble: AnyObject, Sendable {
    associatedtype Call: DoubleCall
    var core: DoubleCore<Call> { get }
}

extension RecordingDouble {
    /// Alle Aufrufe in Reihenfolge.
    var calls: [Call] { core.calls }

    /// Die Methoden aller Aufrufe in Reihenfolge.
    var calledMethods: [Call.Method] { core.calls.map(\.method) }

    /// Anzahl der Aufrufe einer Methode.
    func count(_ method: Call.Method) -> Int {
        core.calls.filter { $0.method == method }.count
    }

    func resetCalls() { core.resetCalls() }

    /// Die Methode wirft ab jetzt `error` (nach Aufzeichnung und Haltepunkt).
    func fail(_ method: Call.Method, with error: any Error = DoubleError()) {
        core.fail(method, with: error)
    }

    /// Hebt die Fehlervorgabe der Methode auf.
    func succeed(_ method: Call.Method) { core.succeed(method) }

    /// Aufrufe der Methode warten an `gate`, bis es geöffnet wird.
    func hold(_ method: Call.Method, at gate: CallGate) { core.hold(method, at: gate) }

    /// Hebt den Haltepunkt der Methode auf (bereits wartende Aufrufe öffnet nur `gate.open()`).
    func release(_ method: Call.Method) { core.release(method) }

    /// Rückruf nach jeder Aufzeichnung, z. B. um eine Schreibwirkung im Lese-Double nachzubilden.
    func onCall(_ hook: (@Sendable (Call) -> Void)?) { core.setOnCall(hook) }
}

/// Haltepunkt für Aufrufe. Geschlossen wartet `pass()`, bis `open()` gerufen oder die Task abgebrochen wird.
final class CallGate: Sendable {
    private struct State {
        var isOpen: Bool
        var nextID = 0
        var arrivals = 0
        var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    }

    private let state: Mutex<State>

    init(open: Bool = false) {
        state = Mutex(State(isOpen: open))
    }

    /// Anzahl der Aufrufe, die den Haltepunkt erreicht haben.
    var arrivals: Int { state.withLock { $0.arrivals } }

    /// Anzahl der Aufrufe, die gerade warten.
    var waitingCount: Int { state.withLock { $0.waiters.count } }

    func open() {
        let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.isOpen = true
            let waiters = Array(state.waiters.values)
            state.waiters.removeAll()
            return waiters
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    func close() {
        state.withLock { $0.isOpen = false }
    }

    /// Wartet, bis mindestens `count` Aufrufe den Haltepunkt erreicht haben.
    func waitForArrivals(_ count: Int = 1, timeout: Duration = .seconds(10)) async -> Bool {
        await eventually(timeout: timeout) { self.arrivals >= count }
    }

    func pass() async {
        let id = state.withLock { state -> Int in
            state.arrivals += 1
            let id = state.nextID
            state.nextID += 1
            return id
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow = state.withLock { state -> Bool in
                    if state.isOpen || Task.isCancelled {
                        return true
                    }
                    state.waiters[id] = continuation
                    return false
                }
                if resumeNow {
                    continuation.resume()
                }
            }
        } onCancel: {
            let waiter = self.state.withLock { $0.waiters.removeValue(forKey: id) }
            waiter?.resume()
        }
    }
}

/// Vom Test gesteuerter Strom. Jeder Aufruf von `makeStream()` liefert einen eigenen Strom
/// (mehrere Abonnenten zulässig). Werte vor dem Abonnieren gehen verloren: zuerst abonnieren
/// lassen (`waitForSubscribers`), dann `yield`.
final class ControllableStream<Element: Sendable>: Sendable {
    private struct State {
        var nextID = 0
        var subscriptions = 0
        var isFinished = false
        var continuations: [Int: AsyncStream<Element>.Continuation] = [:]
    }

    private let state = Mutex(State())

    init() {}

    /// Anzahl der bisher erzeugten Ströme.
    var subscriptionCount: Int { state.withLock { $0.subscriptions } }

    /// Anzahl der noch offenen Ströme.
    var activeSubscribers: Int { state.withLock { $0.continuations.count } }

    func makeStream() -> AsyncStream<Element> {
        let (stream, continuation) = AsyncStream.makeStream(of: Element.self)
        let id = state.withLock { state -> Int? in
            state.subscriptions += 1
            guard !state.isFinished else { return nil }
            let id = state.nextID
            state.nextID += 1
            state.continuations[id] = continuation
            return id
        }
        if let id {
            continuation.onTermination = { [weak self] _ in
                self?.drop(id)
            }
        } else {
            continuation.finish()
        }
        return stream
    }

    /// Liefert `element` an alle offenen Ströme; Ergebnis: Anzahl der Empfänger.
    @discardableResult
    func yield(_ element: Element) -> Int {
        let continuations = state.withLock { Array($0.continuations.values) }
        for continuation in continuations {
            continuation.yield(element)
        }
        return continuations.count
    }

    /// Beendet alle offenen Ströme; spätere Ströme enden sofort.
    func finish() {
        let continuations = state.withLock { state -> [AsyncStream<Element>.Continuation] in
            state.isFinished = true
            let continuations = Array(state.continuations.values)
            state.continuations.removeAll()
            return continuations
        }
        for continuation in continuations {
            continuation.finish()
        }
    }

    /// Wartet, bis mindestens `count` Ströme offen sind.
    func waitForSubscribers(_ count: Int = 1, timeout: Duration = .seconds(10)) async -> Bool {
        await eventually(timeout: timeout) { self.activeSubscribers >= count }
    }

    private func drop(_ id: Int) {
        state.withLock { _ = $0.continuations.removeValue(forKey: id) }
    }
}

/// Wie `ControllableStream`, zusätzlich mit Abschluss durch Fehler.
final class ControllableThrowingStream<Element: Sendable>: Sendable {
    private struct State {
        var nextID = 0
        var subscriptions = 0
        var ending: (any Error)??
        var continuations: [Int: AsyncThrowingStream<Element, any Error>.Continuation] = [:]
    }

    private let state = Mutex(State())

    init() {}

    var subscriptionCount: Int { state.withLock { $0.subscriptions } }

    var activeSubscribers: Int { state.withLock { $0.continuations.count } }

    func makeStream() -> AsyncThrowingStream<Element, any Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: Element.self, throwing: (any Error).self)
        let (id, ending) = state.withLock { state -> (Int?, (any Error)??) in
            state.subscriptions += 1
            if let ending = state.ending {
                return (nil, .some(ending))
            }
            let id = state.nextID
            state.nextID += 1
            state.continuations[id] = continuation
            return (id, nil)
        }
        if let id {
            continuation.onTermination = { [weak self] _ in
                self?.drop(id)
            }
        } else if let ending {
            continuation.finish(throwing: ending)
        }
        return stream
    }

    @discardableResult
    func yield(_ element: Element) -> Int {
        let continuations = state.withLock { Array($0.continuations.values) }
        for continuation in continuations {
            continuation.yield(element)
        }
        return continuations.count
    }

    /// Beendet alle offenen Ströme regulär; spätere Ströme enden sofort.
    func finish() {
        end(with: nil)
    }

    /// Beendet alle offenen Ströme mit `error`; spätere Ströme enden sofort mit `error`.
    func fail(_ error: any Error) {
        end(with: error)
    }

    func waitForSubscribers(_ count: Int = 1, timeout: Duration = .seconds(10)) async -> Bool {
        await eventually(timeout: timeout) { self.activeSubscribers >= count }
    }

    private func end(with error: (any Error)?) {
        let continuations = state.withLock { state -> [AsyncThrowingStream<Element, any Error>.Continuation] in
            state.ending = .some(error)
            let continuations = Array(state.continuations.values)
            state.continuations.removeAll()
            return continuations
        }
        for continuation in continuations {
            continuation.finish(throwing: error)
        }
    }

    private func drop(_ id: Int) {
        state.withLock { _ = $0.continuations.removeValue(forKey: id) }
    }
}

/// Wartet, bis `condition` zutrifft, höchstens `timeout`. Prüft in der Isolation des Aufrufers
/// (z. B. `@MainActor`) und gibt dazwischen die Ausführung ab. Ergebnis: ob die Bedingung erfüllt ist.
func eventually(
    timeout: Duration = .seconds(10),
    isolation: isolated (any Actor)? = #isolation,
    _ condition: () async -> Bool
) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while true {
        if await condition() {
            return true
        }
        if clock.now >= deadline {
            return false
        }
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(2))
    }
}

/// Gibt laufenden Tasks Gelegenheit zu arbeiten, bevor ein Test prüft, dass etwas *nicht*
/// geschehen ist. Ersetzt keine positive Synchronisation.
func settle(isolation: isolated (any Actor)? = #isolation) async {
    for _ in 0..<20 {
        await Task.yield()
    }
    try? await Task.sleep(for: .milliseconds(50))
    for _ in 0..<20 {
        await Task.yield()
    }
}
