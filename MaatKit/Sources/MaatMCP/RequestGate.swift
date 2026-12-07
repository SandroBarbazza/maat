import Foundation

/// Reine Prüfungen an der Tür des MCP-Dienstes (WP_0019): Pfad, Bearer-Token, `Origin`,
/// Herkunftsname. Kein Zustand, kein Zwischenspeicher, keine Protokollierung.
enum RequestGate {
    static let endpointPath = "/mcp"
    static let maxBodyBytes = 1024 * 1024
    static let fallbackClientName = "MCP-Client"
    static let maxClientNameLength = 40

    // MARK: Pfad

    /// Pfad ohne Abfrage- und Fragmentteil.
    static func path(of target: String) -> Substring {
        let end = target.firstIndex(where: { $0 == "?" || $0 == "#" }) ?? target.endIndex
        return target[target.startIndex..<end]
    }

    // MARK: Kopfzeilen

    /// Alle Werte der Kopfzeile `name` (Vergleich ohne Beachtung der Schreibweise).
    static func values(of name: String, in headers: [String: String]) -> [String] {
        let wanted = name.lowercased()
        return headers.compactMap { $0.key.lowercased() == wanted ? $0.value : nil }
    }

    /// Kopfzeilen für das SDK: ohne `Authorization`, damit das Token keine weitere Schicht erreicht.
    static func forwardableHeaders(_ headers: [String: String]) -> [String: String] {
        headers.filter { $0.key.lowercased() != "authorization" }
    }

    // MARK: Bearer-Token

    /// `Authorization: Bearer <Token>`. Das Schema ohne Beachtung der Schreibweise, das Token
    /// byte-genau in konstanter Zeit gegen das jetzt gespeicherte Token. Ohne gespeichertes
    /// oder mit leerem Token, ohne oder mit mehrfacher Kopfzeile: abgelehnt.
    static func isAuthorized(headers: [String: String], expectedToken: String?) -> Bool {
        guard let expectedToken, !expectedToken.isEmpty else {
            return false
        }
        let authorization = values(of: "authorization", in: headers)
        guard authorization.count == 1, let presented = bearerCredential(from: authorization[0]) else {
            return false
        }
        return constantTimeEquals(Array(presented.utf8), Array(expectedToken.utf8))
    }

    /// Wert nach `Bearer` und mindestens einem Leerzeichen; `nil` bei anderem Schema oder leerem Wert.
    static func bearerCredential(from value: String) -> Substring? {
        let scheme = "bearer"
        let bytes = Array(value.utf8)
        guard bytes.count > scheme.utf8.count + 1 else {
            return nil
        }
        let schemePart = String(decoding: bytes[0..<scheme.utf8.count], as: UTF8.self)
        guard schemePart.lowercased() == scheme, bytes[scheme.utf8.count] == UInt8(ascii: " ") else {
            return nil
        }
        let rest = value.utf8.dropFirst(scheme.utf8.count).drop(while: { $0 == UInt8(ascii: " ") })
        let credential = Substring(rest)
        return credential.isEmpty ? nil : credential
    }

    /// Vergleich über die volle Länge des gespeicherten Tokens ohne vorzeitigen Abbruch;
    /// die Laufzeit hängt nur von dessen Länge ab.
    @inline(never)
    static func constantTimeEquals(_ presented: [UInt8], _ expected: [UInt8]) -> Bool {
        var difference: UInt8 = presented.count == expected.count ? 0 : 1
        for index in 0..<expected.count {
            let other: UInt8 = index < presented.count ? presented[index] : 0
            difference |= expected[index] ^ other
        }
        return difference == 0
    }

    // MARK: Origin

    private static let allowedOriginHosts: Set<String> = ["127.0.0.1", "localhost", "[::1]"]

    /// Ohne `Origin` erlaubt; mit `Origin` nur, wenn dessen Host `127.0.0.1`, `localhost` oder
    /// `[::1]` ist. Mehrfache Kopfzeile, `null`, Pfad, Benutzerangabe: abgelehnt.
    static func isOriginAllowed(headers: [String: String]) -> Bool {
        let origins = values(of: "origin", in: headers)
        guard !origins.isEmpty else {
            return true
        }
        guard origins.count == 1, let host = originHost(origins[0]) else {
            return false
        }
        return allowedOriginHosts.contains(host)
    }

    /// Host einer serialisierten Origin `scheme://host[:port]` in Kleinschreibung, IPv6 mit
    /// Klammern; `nil`, wenn der Wert nicht genau diese Form hat.
    static func originHost(_ origin: String) -> String? {
        let lowered = origin.lowercased()
        let remainder: Substring
        if lowered.hasPrefix("http://") {
            remainder = lowered.dropFirst("http://".count)
        } else if lowered.hasPrefix("https://") {
            remainder = lowered.dropFirst("https://".count)
        } else {
            return nil
        }
        let forbidden: Set<Character> = ["/", "?", "#", "@", "\\", " ", "\t", "%"]
        guard !remainder.isEmpty, !remainder.contains(where: { forbidden.contains($0) }) else {
            return nil
        }

        let host: Substring
        let afterHost: Substring
        if remainder.hasPrefix("[") {
            guard let close = remainder.firstIndex(of: "]") else {
                return nil
            }
            host = remainder[remainder.startIndex...close]
            afterHost = remainder[remainder.index(after: close)...]
        } else {
            let colon = remainder.firstIndex(of: ":") ?? remainder.endIndex
            host = remainder[remainder.startIndex..<colon]
            afterHost = remainder[colon...]
        }
        guard !host.isEmpty else {
            return nil
        }
        if !afterHost.isEmpty {
            let port = afterHost.dropFirst()
            guard afterHost.first == ":", !port.isEmpty, port.count <= 5,
                  port.allSatisfy({ $0.isASCII && $0.isNumber })
            else {
                return nil
            }
        }
        return String(host)
    }

    // MARK: Herkunftsname

    /// Erstes Produkt-Token des `User-Agent`, nur sichtbare ASCII-Zeichen, höchstens 40
    /// Zeichen; sonst «MCP-Client».
    static func clientName(userAgent: String?) -> String {
        guard let userAgent else {
            return fallbackClientName
        }
        let trimmed = userAgent.drop(while: { $0.isWhitespace })
        let token = trimmed.prefix(while: { !$0.isWhitespace })
        let printable = token.unicodeScalars.filter { $0.value >= 0x21 && $0.value <= 0x7E }
        let name = String(String.UnicodeScalarView(printable.prefix(maxClientNameLength)))
        return name.isEmpty ? fallbackClientName : name
    }
}
