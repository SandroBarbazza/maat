import Foundation
import Testing
import MaatCore
import MaatMCP

@Suite("WP_0019 HTTP-Zerlegung", .timeLimit(.minutes(1)))
struct WP0019HTTPWireTests {

    private func raw(_ head: String, body: Data = Data()) -> Data {
        var data = Data(head.utf8)
        data.append(body)
        return data
    }

    private func parsedRequest(_ data: Data) -> HTTPExchangeRequest? {
        if case .request(let request) = HTTPWire.parse(data) { return request }
        return nil
    }

    private func split(_ data: Data) -> (head: String, body: Data)? {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = data.range(of: separator) else { return nil }
        return (String(decoding: data[data.startIndex..<range.lowerBound], as: UTF8.self), Data(data[range.upperBound...]))
    }

    private func headerLines(_ head: String) -> [(name: String, value: String)] {
        head.components(separatedBy: "\r\n").dropFirst().compactMap { line in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let name = String(line[..<colon])
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            return (name, value)
        }
    }

    // MARK: parse

    // Verhalten 23.
    @Test("Vollständige POST-Anfrage mit Körper")
    func parsesCompleteRequest() throws {
        let body = Data(#"{"jsonrpc":"2.0","id":"1","method":"tools/list"}"#.utf8)
        let data = raw(
            "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:8787\r\nContent-Type: application/json\r\n"
                + "Authorization: Bearer wp0019-synthetic\r\nUser-Agent: WP0019Client/1.0\r\nContent-Length: \(body.count)\r\n\r\n",
            body: body
        )
        let request = try #require(parsedRequest(data))
        #expect(request.method == "POST")
        #expect(request.path == "/mcp")
        #expect(request.body == body)
        #expect(request.headers["host"] == "127.0.0.1:8787")
        #expect(request.headers["content-type"] == "application/json")
        #expect(request.headers["authorization"] == "Bearer wp0019-synthetic")
        #expect(request.headers["user-agent"] == "WP0019Client/1.0")
        #expect(request.headers["content-length"] == String(body.count))
    }

    @Test("Kopfzeilennamen werden kleingeschrieben")
    func headerNamesAreLowercased() throws {
        let body = Data("{}".utf8)
        let data = raw(
            "POST /mcp HTTP/1.1\r\nAUTHORIZATION: Bearer abc\r\nX-Mixed-Case: Wert\r\ncontent-length: 2\r\n\r\n",
            body: body
        )
        let request = try #require(parsedRequest(data))
        #expect(request.headers.keys.allSatisfy { $0 == $0.lowercased() })
        #expect(request.headers["authorization"] == "Bearer abc")
        #expect(request.headers["x-mixed-case"] == "Wert")
    }

    @Test("Der Körper bleibt byte-genau erhalten, auch mit Leerzeilen und Binärdaten")
    func bodyIsKeptVerbatim() throws {
        var body = Data("a\r\n\r\nb".utf8)
        body.append(contentsOf: [0x00, 0xFF, 0xC3, 0xA4, 0x0A])
        let data = raw("POST /mcp HTTP/1.1\r\nContent-Length: \(body.count)\r\n\r\n", body: body)
        let request = try #require(parsedRequest(data))
        #expect(request.body == body)
    }

    @Test("GET ohne Körper und ohne Content-Length ist vollständig")
    func getWithoutBody() throws {
        let request = try #require(parsedRequest(raw("GET /mcp HTTP/1.1\r\nHost: 127.0.0.1:8787\r\n\r\n")))
        #expect(request.method == "GET")
        #expect(request.path == "/mcp")
        #expect(request.body.isEmpty)
    }

    @Test("Unvollständige Daten ergeben incomplete")
    func incompleteData() {
        let samples: [Data] = [
            Data(),
            raw("POST /mcp HTTP/1.1\r\n"),
            raw("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:8787\r\nContent-Length: 10\r\n"),
            raw("POST /mcp HTTP/1.1\r\nContent-Length: 10\r\n\r\n", body: Data("123456789".utf8)),
            raw("POST /mcp HTTP/1.1\r\nContent-Length: 2\r\n\r\n"),
        ]
        for sample in samples {
            #expect(HTTPWire.parse(sample) == .incomplete)
        }
    }

    @Test("Fehlerhafte Anfragezeile ergibt invalid")
    func malformedRequestLine() {
        let samples: [Data] = [
            raw("GARBAGE\r\n\r\n"),
            raw("POST /mcp\r\nContent-Length: 0\r\n\r\n"),
        ]
        for sample in samples {
            #expect(HTTPWire.parse(sample) == .invalid)
        }
    }

    @Test("POST ohne oder mit ungültigem Content-Length ergibt invalid")
    func invalidContentLength() {
        let samples: [Data] = [
            raw("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:8787\r\n\r\n", body: Data("{}".utf8)),
            raw("POST /mcp HTTP/1.1\r\nContent-Length: abc\r\n\r\n", body: Data("{}".utf8)),
            raw("POST /mcp HTTP/1.1\r\nContent-Length: -5\r\n\r\n", body: Data("{}".utf8)),
        ]
        for sample in samples {
            #expect(HTTPWire.parse(sample) == .invalid)
        }
    }

    @Test("Zu grosse Kopfzeilen ergeben invalid, auch ohne Abschluss")
    func oversizedHeaders() {
        let filler = String(repeating: "x", count: 20 * 1024)
        let complete = raw("POST /mcp HTTP/1.1\r\nX-Filler: \(filler)\r\nContent-Length: 0\r\n\r\n")
        let unterminated = raw("POST /mcp HTTP/1.1\r\nX-Filler: \(filler)")
        #expect(HTTPWire.parse(complete) == .invalid)
        #expect(HTTPWire.parse(unterminated) == .invalid)
    }

    // MARK: serialize

    // Verhalten 24.
    @Test("serialize: Statuszeile, Content-Length, Connection: close, Körper unverändert")
    func serializesResponse() throws {
        var body = Data(#"{"jsonrpc":"2.0","id":"1","result":{}}"#.utf8)
        body.append(contentsOf: [0x0D, 0x0A, 0x0D, 0x0A, 0xC3, 0xA4])
        let data = HTTPWire.serialize(HTTPExchangeResponse(
            status: 200,
            headers: ["Content-Type": "application/json"],
            body: body
        ))
        let parts = try #require(split(data))
        #expect(parts.head.hasPrefix("HTTP/1.1 200"))
        #expect(parts.body == body)
        let headers = headerLines(parts.head)
        #expect(headers.contains { $0.name.lowercased() == "content-length" && $0.value == String(body.count) })
        #expect(headers.contains { $0.name.lowercased() == "connection" && $0.value.lowercased() == "close" })
        #expect(headers.contains { $0.name.lowercased() == "content-type" && $0.value == "application/json" })
        #expect(headers.filter { $0.name.lowercased() == "content-length" }.count == 1)
    }

    @Test("serialize: 401 ohne Körper mit WWW-Authenticate")
    func serializesUnauthorized() throws {
        let data = HTTPWire.serialize(HTTPExchangeResponse(
            status: 401,
            headers: ["WWW-Authenticate": "Bearer"],
            body: Data()
        ))
        let parts = try #require(split(data))
        #expect(parts.head.hasPrefix("HTTP/1.1 401"))
        #expect(parts.body.isEmpty)
        let headers = headerLines(parts.head)
        #expect(headers.contains { $0.name.lowercased() == "content-length" && $0.value == "0" })
        #expect(headers.contains { $0.name.lowercased() == "connection" && $0.value.lowercased() == "close" })
        #expect(headers.contains { $0.name.lowercased() == "www-authenticate" && $0.value.hasPrefix("Bearer") })
    }
}
