import Foundation

/// Ein vollständiges Server-Sent-Event: Name aus `event:` (falls vorhanden) und Text aus `data:`.
struct SSEEvent: Sendable, Equatable {
    var event: String?
    var data: String
}

/// Zerlegt einen Byte-Strom inkrementell in Server-Sent-Events.
///
/// - Zeilen enden mit `\n` oder `\r\n`; Byte-Stücke dürfen überall getrennt sein,
///   auch mitten in einer UTF-8-Folge (erst ganze Zeilen werden dekodiert).
/// - Standardmodus: Ein Ereignis endet an einer Leerzeile; mehrere `data:`-Zeilen
///   werden mit `\n` verbunden.
/// - `dispatchEachDataLine`: Jede `data:`-Zeile ist sofort ein eigenes Ereignis
///   (für Dienste, die je Ereignis genau eine `data:`-Zeile senden).
/// - Kommentare (`:`), `id:`, `retry:` und unbekannte Felder werden ignoriert.
struct SSEParser: Sendable {
    private let dispatchEachDataLine: Bool
    private var lineBuffer: [UInt8] = []
    private var eventName: String?
    private var dataLines: [String] = []
    private var isFirstLine = true

    init(dispatchEachDataLine: Bool = false) {
        self.dispatchEachDataLine = dispatchEachDataLine
    }

    /// Verarbeitet ein Stück des Körpers und liefert die darin abgeschlossenen Ereignisse.
    mutating func feed(_ chunk: Data) -> [SSEEvent] {
        var events: [SSEEvent] = []
        var start = chunk.startIndex
        while let newline = chunk[start...].firstIndex(of: 0x0A) {
            lineBuffer.append(contentsOf: chunk[start..<newline])
            processLine(into: &events)
            start = chunk.index(after: newline)
        }
        lineBuffer.append(contentsOf: chunk[start...])
        return events
    }

    /// Am Ende des Körpers: eine letzte Zeile ohne Zeilenende und ein Ereignis ohne
    /// abschliessende Leerzeile werden noch ausgeliefert.
    mutating func finish() -> [SSEEvent] {
        var events: [SSEEvent] = []
        if !lineBuffer.isEmpty {
            processLine(into: &events)
        }
        dispatch(into: &events)
        return events
    }

    private mutating func processLine(into events: inout [SSEEvent]) {
        if lineBuffer.last == 0x0D {
            lineBuffer.removeLast()
        }
        var line = String(decoding: lineBuffer, as: UTF8.self)
        lineBuffer.removeAll(keepingCapacity: true)
        if isFirstLine {
            isFirstLine = false
            if line.hasPrefix("\u{FEFF}") {
                line.removeFirst()
            }
        }

        if line.isEmpty {
            dispatch(into: &events)
            return
        }
        if line.hasPrefix(":") {
            return
        }

        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") {
                value = value.dropFirst()
            }
        } else {
            field = line[...]
            value = ""
        }

        switch field {
        case "event":
            eventName = String(value)
        case "data":
            if dispatchEachDataLine {
                events.append(SSEEvent(event: eventName, data: String(value)))
            } else {
                dataLines.append(String(value))
            }
        default:
            break
        }
    }

    private mutating func dispatch(into events: inout [SSEEvent]) {
        if !dataLines.isEmpty {
            events.append(SSEEvent(event: eventName, data: dataLines.joined(separator: "\n")))
        }
        dataLines.removeAll()
        eventName = nil
    }
}
