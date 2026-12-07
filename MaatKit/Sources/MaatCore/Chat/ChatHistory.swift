import Foundation

/// Bringt einen gespeicherten Verlauf in eine Form, die jeder Anbieter annimmt (rein):
/// - beginnt mit `user`; danach wechseln die Seiten ab, `tool` zählt wie `user`;
/// - auf eine Assistentennachricht mit Werkzeugaufrufen folgt direkt die eine Werkzeugnachricht mit
///   den Ergebnissen genau dieser Aufrufe; Aufrufe ohne Ergebnis und Ergebnisse ohne Aufruf
///   entfallen (dann auch `opaque`, das die Aufrufe enthalten könnte);
/// - eine unterbrochene Werkzeugrunde (Werkzeugnachricht, auf die eine Nutzernachricht folgt)
///   entfällt bis zur vorangehenden Nutzernachricht; aufeinanderfolgende Nutzernachrichten werden
///   zusammengeführt, ebenso aufeinanderfolgende Assistentennachrichten (ohne `opaque`).
enum ChatHistory {
    static func normalized(_ messages: [ChatMessage]) -> [ChatMessage] {
        var current = messages
        // Jeder Durchgang ohne Fixpunkt entfernt Teile oder `opaque`; die Schranke genügt.
        for _ in 0...(2 * messages.count + 2) {
            let next = alternate(paired(current))
            if next == current {
                return next
            }
            current = next
        }
        return current
    }

    /// Paart Aufrufe und Ergebnisse; entfernt leere Teile und leere Nachrichten.
    private static func paired(_ messages: [ChatMessage]) -> [ChatMessage] {
        var result: [ChatMessage] = []
        for (index, original) in messages.enumerated() {
            var message = original
            switch message.role {
            case .assistant:
                let calls = callIDs(message)
                if !calls.isEmpty {
                    var answered = Set<String>()
                    if index + 1 < messages.count, messages[index + 1].role == .tool {
                        answered = resultIDs(messages[index + 1]).intersection(calls)
                    }
                    if answered != calls {
                        message.parts = message.parts.filter { part in
                            if case .toolCall(let call) = part { return answered.contains(call.id) }
                            return true
                        }
                        message.opaque = nil
                    }
                }
                message.parts = message.parts.filter { part in
                    switch part {
                    case .toolResult: return false
                    case .text(let text): return !text.isEmpty
                    case .toolCall: return true
                    }
                }
            case .tool:
                var calls = Set<String>()
                if index > 0, messages[index - 1].role == .assistant {
                    calls = callIDs(messages[index - 1])
                }
                message.parts = message.parts.filter { part in
                    if case .toolResult(let callID, _, _, _) = part { return calls.contains(callID) }
                    return false
                }
                message.opaque = nil
            case .user:
                message.parts = message.parts.filter { part in
                    if case .text(let text) = part { return !text.isEmpty }
                    return false
                }
            }
            if !message.parts.isEmpty {
                result.append(message)
            }
        }
        return result
    }

    /// Stellt den Seitenwechsel her.
    private static func alternate(_ messages: [ChatMessage]) -> [ChatMessage] {
        var result: [ChatMessage] = []
        for message in messages {
            switch message.role {
            case .user:
                if result.last?.role == .tool {
                    // Unterbrochene Runde: bis zur letzten Nutzernachricht verwerfen.
                    while let last = result.last, last.role != .user {
                        result.removeLast()
                    }
                }
                if var last = result.last, last.role == .user {
                    last.parts.append(contentsOf: message.parts)
                    result[result.count - 1] = last
                } else {
                    result.append(message)
                }
            case .assistant:
                guard var last = result.last else { continue }
                if last.role == .assistant {
                    last.parts.append(contentsOf: message.parts)
                    last.opaque = nil
                    result[result.count - 1] = last
                } else {
                    result.append(message)
                }
            case .tool:
                guard let last = result.last, last.role == .assistant, !callIDs(last).isEmpty else { continue }
                result.append(message)
            }
        }
        return result
    }

    static func callIDs(_ message: ChatMessage) -> Set<String> {
        var ids = Set<String>()
        for part in message.parts {
            if case .toolCall(let call) = part { ids.insert(call.id) }
        }
        return ids
    }

    private static func resultIDs(_ message: ChatMessage) -> Set<String> {
        var ids = Set<String>()
        for part in message.parts {
            if case .toolResult(let callID, _, _, _) = part { ids.insert(callID) }
        }
        return ids
    }
}
