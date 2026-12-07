import Foundation

/// Reine HTTP/1.1-Zerlegung für den lokalen MCP-Listener (WP_0019).
///
/// - `parse`: Bytes → Anfrage. Kopfzeilennamen in Kleinschreibung, Werte ohne umgebende
///   Leerzeichen, Körper byte-genau nach `Content-Length`. Kopfbereich über 16 KiB, fehlerhafte
///   Anfragezeile, `Transfer-Encoding`, fehlendes `Content-Length` bei `POST` und ungültiges
///   oder mehrfaches `Content-Length` ergeben `invalid`.
/// - `serialize`: Antwort → Bytes mit genau einer `Content-Length` und `Connection: close`.
public enum HTTPWire {
    public enum ParseResult: Sendable, Equatable {
        case incomplete
        case request(HTTPExchangeRequest)
        case invalid
    }

    /// Höchstgrösse des Kopfbereichs (Anfragezeile und Kopfzeilen) in Bytes.
    public static let maxHeaderBytes = 16 * 1024
    /// Höchstgrösse des Körpers in Bytes; der Listener schliesst darüber die Verbindung.
    public static let maxBodyBytes = 1024 * 1024

    private static let terminator = Data("\r\n\r\n".utf8)

    public static func parse(_ data: Data) -> ParseResult {
        switch parseHead(data) {
        case .incomplete:
            return .incomplete
        case .invalid:
            return .invalid
        case .head(let head):
            let available = data.endIndex - head.bodyStart
            guard available >= head.contentLength else {
                return .incomplete
            }
            let body = Data(data[head.bodyStart..<(head.bodyStart + head.contentLength)])
            return .request(HTTPExchangeRequest(
                method: head.method,
                path: head.target,
                headers: head.headers,
                body: body
            ))
        }
    }

    /// Für den Listener: Ist der Kopfbereich vollständig und kündigt er einen Körper über
    /// `maxBodyBytes` an, wird die Verbindung geschlossen, ohne den Körper abzuwarten.
    static func announcesOversizedBody(_ data: Data) -> Bool {
        if case .head(let head) = parseHead(data) {
            return head.contentLength > maxBodyBytes
        }
        return false
    }

    public static func serialize(_ response: HTTPExchangeResponse) -> Data {
        var head = "HTTP/1.1 \(response.status) \(reasonPhrase(for: response.status))\r\n"
        let excluded: Set<String> = ["content-length", "connection", "transfer-encoding"]
        let headers = response.headers
            .map { (name: sanitize($0.key), value: sanitize($0.value)) }
            .filter { !$0.name.isEmpty && !excluded.contains($0.name.lowercased()) }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
        for header in headers {
            head += "\(header.name): \(header.value)\r\n"
        }
        head += "Content-Length: \(response.body.count)\r\n"
        head += "Connection: close\r\n"
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(response.body)
        return data
    }

    // MARK: - Kopfbereich

    private struct Head {
        var method: String
        var target: String
        var headers: [String: String]
        var contentLength: Int
        var bodyStart: Data.Index
    }

    private enum HeadResult {
        case incomplete
        case invalid
        case head(Head)
    }

    private static func parseHead(_ data: Data) -> HeadResult {
        guard let end = data.range(of: terminator) else {
            return data.count > maxHeaderBytes ? .invalid : .incomplete
        }
        let headBytes = data[data.startIndex..<end.lowerBound]
        guard headBytes.count <= maxHeaderBytes,
              let text = String(data: Data(headBytes), encoding: .utf8)
        else {
            return .invalid
        }
        let lines = text.components(separatedBy: "\r\n")
        guard let requestLine = lines.first, let (method, target) = parseRequestLine(requestLine) else {
            return .invalid
        }

        var headers: [String: String] = [:]
        var contentLengthCount = 0
        for line in lines.dropFirst() {
            guard let (name, value) = parseHeaderLine(line) else {
                return .invalid
            }
            if name == "content-length" {
                contentLengthCount += 1
            }
            if let existing = headers[name] {
                headers[name] = existing + ", " + value
            } else {
                headers[name] = value
            }
        }

        guard headers["transfer-encoding"] == nil, contentLengthCount <= 1 else {
            return .invalid
        }

        let contentLength: Int
        if let declared = headers["content-length"] {
            guard let length = parseContentLength(declared) else {
                return .invalid
            }
            contentLength = length
        } else if method == "POST" {
            return .invalid
        } else {
            contentLength = 0
        }

        return .head(Head(
            method: method,
            target: target,
            headers: headers,
            contentLength: contentLength,
            bodyStart: end.upperBound
        ))
    }

    /// `METHODE SP ZIEL SP HTTP/1.x`, genau drei Teile.
    private static func parseRequestLine(_ line: String) -> (String, String)? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3 else {
            return nil
        }
        let method = String(parts[0])
        let target = String(parts[1])
        let version = String(parts[2])
        guard !method.isEmpty, method.unicodeScalars.allSatisfy(isTokenCharacter),
              !target.isEmpty, target.unicodeScalars.allSatisfy(isVisibleASCII),
              version == "HTTP/1.1" || version == "HTTP/1.0"
        else {
            return nil
        }
        return (method, target)
    }

    /// `Name: Wert`; Name als Token, in Kleinschreibung; Wert ohne umgebende SP/HTAB.
    /// Gefaltete Zeilen (beginnend mit Leerraum) sind ungültig.
    private static func parseHeaderLine(_ line: String) -> (String, String)? {
        guard let colon = line.firstIndex(of: ":") else {
            return nil
        }
        let name = String(line[line.startIndex..<colon])
        guard !name.isEmpty, name.unicodeScalars.allSatisfy(isTokenCharacter) else {
            return nil
        }
        let rawValue = line[line.index(after: colon)...]
        guard !rawValue.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" || $0 == "\0" }) else {
            return nil
        }
        let value = rawValue.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        return (name.lowercased(), value)
    }

    /// Nur Ziffern, ohne Vorzeichen, ohne Überlauf.
    private static func parseContentLength(_ value: String) -> Int? {
        guard !value.isEmpty, value.count <= 15,
              value.unicodeScalars.allSatisfy({ $0 >= "0" && $0 <= "9" })
        else {
            return nil
        }
        return Int(value)
    }

    private static func isVisibleASCII(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 0x21 && scalar.value <= 0x7E
    }

    private static func isTokenCharacter(_ scalar: Unicode.Scalar) -> Bool {
        guard isVisibleASCII(scalar) else {
            return false
        }
        return !"()<>@,;:\\\"/[]?={}".unicodeScalars.contains(scalar)
    }

    /// Entfernt Steuerzeichen (u. a. CR, LF) aus Namen und Werten der Antwort.
    private static func sanitize(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }))
    }

    private static func reasonPhrase(for status: Int) -> String {
        switch status {
        case 200: "OK"
        case 202: "Accepted"
        case 204: "No Content"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 406: "Not Acceptable"
        case 413: "Content Too Large"
        case 415: "Unsupported Media Type"
        case 421: "Misdirected Request"
        case 500: "Internal Server Error"
        case 503: "Service Unavailable"
        default: "Status"
        }
    }
}
