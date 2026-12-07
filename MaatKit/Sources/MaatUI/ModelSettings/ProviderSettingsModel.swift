import Foundation
import MaatCore
import Observation

/// Anbieter und Modellwahl. Ein Schlüssel lebt im Modell nur in `secretInput`, bis `save`
/// ihn an den Dienst übergibt; danach hält keine Eigenschaft ihn mehr. Ein gespeicherter
/// Schlüssel wird nie angezeigt. Meldungen nennen nie Schlüssel oder Fehlerinhalte.
@MainActor @Observable public final class ProviderSettingsModel {
    public static let anthropicDefaultURL = "https://api.anthropic.com"
    public static let preferredModelID = "claude-opus-5-5"

    public private(set) var configs: [ProviderConfig]
    public private(set) var selection: ModelSelection?
    public private(set) var models: [MaatID: [ModelInfo]]
    public private(set) var testResult: [MaatID: String]
    public private(set) var errorMessage: String?
    /// Eingabefeld für den Schlüssel; nach jedem Sicherungsversuch geleert.
    public var secretInput: String
    public private(set) var isWorking: Bool

    @ObservationIgnored private let environment: AppEnvironment

    public init(environment: AppEnvironment) {
        self.environment = environment
        self.configs = []
        self.selection = nil
        self.models = [:]
        self.testResult = [:]
        self.errorMessage = nil
        self.secretInput = ""
        self.isWorking = false
    }

    public func load() async {
        errorMessage = nil
        await refresh()
    }

    /// Prüft die Adresse und sichert den Anbieter. Ein leerer Schlüssel wird als `nil`
    /// übergeben (ein bestehender bleibt dann gespeichert). true: gesichert.
    public func save(kind: ProviderKind, name: String, baseURL: String, existing: MaatID?) async -> Bool {
        let typedSecret = secretInput
        secretInput = ""
        errorMessage = nil
        guard !isWorking else {
            return false
        }

        let url: URL
        switch ProviderAddress.check(baseURL) {
        case .valid(let checked):
            url = checked
        case .invalid(let message):
            errorMessage = message
            return false
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = trimmedName.isEmpty ? Self.kindName(kind) : trimmedName
        var config = ProviderConfig(id: existing ?? MaatID(), kind: kind, name: displayName, baseURL: url)
        if let existing {
            if configs.first(where: { $0.id == existing }) == nil {
                await refresh()
            }
            if let stored = configs.first(where: { $0.id == existing }) {
                config = stored
                config.kind = kind
                config.name = displayName
                config.baseURL = url
            }
        }

        isWorking = true
        defer { isWorking = false }
        do {
            let trimmedSecret = typedSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            try await environment.providers.save(config, secret: trimmedSecret.isEmpty ? nil : trimmedSecret)
        } catch {
            errorMessage = MaatText.failure("Der Anbieter konnte nicht gesichert werden.", error)
            await refresh()
            return false
        }
        testResult[config.id] = nil
        await refresh()
        return true
    }

    public func remove(_ id: MaatID) async {
        guard !isWorking else {
            return
        }
        isWorking = true
        defer { isWorking = false }
        errorMessage = nil
        do {
            try await environment.providers.remove(id)
            models[id] = nil
            testResult[id] = nil
        } catch {
            errorMessage = MaatText.failure("Der Anbieter konnte nicht entfernt werden.", error)
        }
        await refresh()
    }

    /// Verbindungstest über die Modellliste; das Ergebnis steht als Text in `testResult`.
    public func test(_ id: MaatID) async {
        errorMessage = nil
        testResult[id] = "Verbindung wird geprüft …"
        do {
            let list = try await environment.providers.models(for: id)
            models[id] = list
            let count = list.count
            testResult[id] = count == 1
                ? "Verbindung in Ordnung: 1 Modell verfügbar."
                : "Verbindung in Ordnung: \(count) Modelle verfügbar."
        } catch {
            testResult[id] = Self.testFailure(error)
        }
    }

    /// Wählt das Modell für den Chat; `nil` trennt das Modell.
    public func select(_ selection: ModelSelection?) async {
        errorMessage = nil
        do {
            try await environment.providers.select(selection)
        } catch {
            errorMessage = MaatText.failure("Die Modellwahl konnte nicht gesichert werden.", error)
        }
        await refresh()
    }

    /// Vorauswahl für die Modellwahl eines Anbieters: das gewählte Modell, sonst
    /// `claude-opus-5-5`, falls die Liste es nennt, sonst das erste Modell.
    public func suggestedModelID(for providerID: MaatID) -> String? {
        if let selection, selection.providerID == providerID {
            return selection.modelID
        }
        let list = models[providerID] ?? []
        if list.contains(where: { $0.id == Self.preferredModelID }) {
            return Self.preferredModelID
        }
        return list.first?.id
    }

    public static func kindName(_ kind: ProviderKind) -> String {
        switch kind {
        case .anthropic:
            return "Anthropic"
        case .openAICompatible:
            return "OpenAI-kompatibel"
        }
    }

    public static func defaultURL(for kind: ProviderKind) -> String {
        switch kind {
        case .anthropic:
            return anthropicDefaultURL
        case .openAICompatible:
            return ""
        }
    }

    // MARK: Intern

    private func refresh() async {
        do {
            configs = try await environment.providers.configs()
        } catch {
            if errorMessage == nil {
                errorMessage = MaatText.failure("Die Anbieter konnten nicht gelesen werden.", error)
            }
        }
        do {
            selection = try await environment.providers.selection()
        } catch {
            if errorMessage == nil {
                errorMessage = MaatText.failure("Die Modellwahl konnte nicht gelesen werden.", error)
            }
        }
    }

    private static func testFailure(_ error: any Error) -> String {
        guard let error = error as? ModelProviderError else {
            return "Verbindung gescheitert. " + MaatText.reason(for: error)
        }
        switch error {
        case .unauthorized:
            return "Zugang abgelehnt. Bitte den Schlüssel prüfen."
        case .unreachable:
            return "Nicht erreichbar. Bitte Adresse und Netzwerk prüfen."
        case .notConfigured:
            return "Für diesen Anbieter fehlt noch ein Schlüssel oder eine Adresse."
        default:
            return "Verbindung gescheitert. " + ModelText.reason(for: error)
        }
    }
}
