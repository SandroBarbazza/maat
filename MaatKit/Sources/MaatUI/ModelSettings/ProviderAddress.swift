import Foundation

/// Prüft die Basis-URL eines Anbieters (L41): `http` oder `https`; `http` nur zu einer
/// IP-Adresse, einem `.local`-Namen oder einem Namen ohne Punkt, sonst `https`.
enum ProviderAddress {
    enum Check: Equatable {
        case valid(URL)
        case invalid(String)
    }

    static func check(_ input: String) -> Check {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return .invalid("Bitte eine Adresse angeben, z. B. https://api.anthropic.com.")
        }
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return .invalid("Die Adresse muss mit http:// oder https:// beginnen.")
        }
        guard let rawHost = components.host, !rawHost.isEmpty else {
            return .invalid("Die Adresse nennt keinen Rechner.")
        }
        guard components.user == nil, components.password == nil else {
            return .invalid("Zugangsdaten gehören nicht in die Adresse. Den Schlüssel bitte im Feld «Schlüssel» eintragen.")
        }
        guard let url = components.url else {
            return .invalid("Die Adresse ist ungültig.")
        }
        if scheme == "http", !allowsPlainHTTP(host: rawHost) {
            return .invalid(
                "Unverschlüsseltes http ist nur zu einer IP-Adresse, einem .local-Namen oder einem Namen ohne Punkt zulässig. Bitte https verwenden oder die IP-Adresse des Rechners angeben."
            )
        }
        return .valid(url)
    }

    static func allowsPlainHTTP(host rawHost: String) -> Bool {
        var host = rawHost.lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host.contains(":") {
            return isIPv6(host)
        }
        if isIPv4(host) {
            return true
        }
        if host.hasSuffix(".") {
            host.removeLast()
        }
        guard !host.isEmpty else {
            return false
        }
        if !host.contains(".") {
            return true
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.last == "local" && !labels.contains(where: \.isEmpty)
    }

    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else {
            return false
        }
        return parts.allSatisfy { part in
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber),
                  let value = Int(part) else {
                return false
            }
            return value <= 255
        }
    }

    private static func isIPv6(_ host: String) -> Bool {
        let address = host.split(separator: "%", maxSplits: 1).first.map(String.init) ?? host
        guard address.contains(":") else {
            return false
        }
        let allowed = Set("0123456789abcdef:.")
        return address.allSatisfy { allowed.contains($0) }
    }
}
