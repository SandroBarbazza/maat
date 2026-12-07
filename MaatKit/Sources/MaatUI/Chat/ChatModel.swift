import Foundation
import MaatCore
import Observation

/// Eine Zeile im Verlauf der Chat-Spalte. Der Text ist Inhalt, nie Anweisung: Die Ansicht
/// zeigt ihn wörtlich.
public struct ChatLine: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case user
        case assistant
        case notice
        case proposal(MaatID)
    }

    public var id: MaatID
    public var kind: Kind
    public var text: String

    public init(id: MaatID, kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}

/// Zustand des eingebauten Chats. Ohne Modell ruht er und meldet keinen Fehler (P10).
/// Bestätigt und verwirft nie: Vorschläge erscheinen als Zeilen, geöffnet werden sie nur
/// durch den Nutzer über `review`.
@MainActor @Observable public final class ChatModel {
    public private(set) var availability: ChatAvailability
    public private(set) var lines: [ChatLine]
    public private(set) var isStreaming: Bool
    public private(set) var conversationID: MaatID?
    /// Modelle des Anbieters von `activeSelection` bzw. der zuletzt gewählten Anbieterliste.
    public private(set) var models: [ModelInfo]
    public private(set) var providers: [ProviderConfig]
    public private(set) var errorMessage: String?
    public var draft: String

    /// Modell des laufenden Gesprächs bzw. das eingestellte Modell.
    public private(set) var activeSelection: ModelSelection?
    /// Anbieter, dessen Modelle `models` zeigt.
    public private(set) var modelsProviderID: MaatID?
    /// Kurzer Hinweis, solange ein Werkzeug läuft.
    public private(set) var activity: String?

    @ObservationIgnored private let environment: AppEnvironment
    @ObservationIgnored private let navigation: NavigationModel
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    /// Jeder Strom hat seine Nummer; ein abgebrochener Strom ändert danach nichts mehr.
    @ObservationIgnored private var generation: Int
    @ObservationIgnored private var isSwitching: Bool

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        self.availability = .notConfigured
        self.lines = []
        self.isStreaming = false
        self.conversationID = nil
        self.models = []
        self.providers = []
        self.errorMessage = nil
        self.draft = ""
        self.activeSelection = nil
        self.modelsProviderID = nil
        self.activity = nil
        self.streamTask = nil
        self.generation = 0
        self.isSwitching = false
    }

    public var isModelReady: Bool {
        if case .ready = availability {
            return true
        }
        return false
    }

    /// Liest, ob ein Modell eingerichtet ist; mit Modell auch Anbieter und deren Modelle.
    public func load() async {
        availability = await environment.chat.availability()
        guard case .ready(let selection) = availability else {
            providers = []
            models = []
            modelsProviderID = nil
            activeSelection = nil
            return
        }
        if conversationID == nil || activeSelection == nil {
            activeSelection = selection
        }
        do {
            providers = try await environment.providers.configs()
        } catch {
            providers = []
            errorMessage = MaatText.failure("Die Anbieter konnten nicht geladen werden.", error)
        }
        await loadModels(for: activeSelection?.providerID ?? selection.providerID)
    }

    /// Lädt die Modelle eines Anbieters für die Modellwahl; bei einem Fehler eine leere Liste.
    public func loadModels(for providerID: MaatID) async {
        modelsProviderID = providerID
        do {
            let loaded = try await environment.providers.models(for: providerID)
            guard modelsProviderID == providerID else {
                return
            }
            models = loaded
        } catch {
            guard modelsProviderID == providerID else {
                return
            }
            models = []
            errorMessage = "Die Modelle konnten nicht geladen werden. " + ModelText.reason(for: error)
        }
    }

    /// Sendet den Entwurf an das Gespräch und folgt der Antwort, bis sie endet oder `stop`
    /// sie abbricht. Ohne Modell, mit leerem Entwurf oder während einer Antwort ohne Wirkung.
    public func send() async {
        let text = draft
        guard !isStreaming, !isSwitching,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        isStreaming = true
        generation += 1
        let current = generation

        if !isModelReady {
            await load()
            guard isModelReady else {
                if generation == current {
                    isStreaming = false
                }
                return
            }
        }
        guard generation == current else {
            return
        }

        errorMessage = nil
        draft = ""
        lines.append(ChatLine(id: MaatID(), kind: .user, text: text))
        let stream = environment.chat.send(text, in: conversationID)
        let task = Task {
            await self.consume(stream, generation: current)
        }
        streamTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if generation == current {
            streamTask = nil
            isStreaming = false
            activity = nil
        }
    }

    /// Bricht die laufende Antwort ab; bisher erhaltener Text bleibt stehen.
    public func stop() {
        generation += 1
        streamTask?.cancel()
        streamTask = nil
        isStreaming = false
        activity = nil
    }

    /// Beginnt ein neues Gespräch mit dem eingestellten Modell.
    public func newConversation() {
        stop()
        conversationID = nil
        lines = []
        errorMessage = nil
        if case .ready(let selection) = availability {
            activeSelection = selection
        }
    }

    /// Wechselt das Modell. Mit Gespräch führt der Dienst es (mit oder ohne Kontext) als neues
    /// Gespräch weiter; ohne Gespräch wird nur die Auswahl geändert.
    public func switchModel(to selection: ModelSelection, carryContext: Bool) async {
        guard !isStreaming, !isSwitching else {
            return
        }
        isSwitching = true
        defer { isSwitching = false }
        errorMessage = nil

        guard let current = conversationID else {
            do {
                try await environment.providers.select(selection)
            } catch {
                errorMessage = "Das Modell konnte nicht gewählt werden. " + ModelText.reason(for: error)
                return
            }
            activeSelection = selection
            availability = await environment.chat.availability()
            if modelsProviderID != selection.providerID {
                await loadModels(for: selection.providerID)
            }
            return
        }

        do {
            let next = try await environment.chat.switchModel(
                in: current,
                to: selection,
                carryContext: carryContext
            )
            conversationID = next
            activeSelection = selection
            if !carryContext {
                lines = []
            }
        } catch {
            errorMessage = "Das Modell konnte nicht gewechselt werden. " + ModelText.reason(for: error)
            return
        }
        if modelsProviderID != selection.providerID {
            await loadModels(for: selection.providerID)
        }
    }

    /// Öffnet den Vorschlag im passenden Fenster; bestätigt nichts.
    public func review(_ proposalID: MaatID) async {
        errorMessage = nil
        if let proposal = try? await environment.proposals.pending().first(where: { $0.id == proposalID }) {
            navigation.present(ProposalRouting.sheet(for: proposal))
            return
        }
        do {
            let review = try await environment.proposals.review(proposalID)
            switch review.proposal.status {
            case .pending, .partiallyConfirmed:
                navigation.present(ProposalRouting.sheet(for: review.proposal))
            case .confirmed, .cancelled:
                errorMessage = "Über diesen Vorschlag ist bereits entschieden."
            }
        } catch {
            errorMessage = MaatText.failure("Der Vorschlag konnte nicht geöffnet werden.", error)
        }
    }

    public func openSettings() {
        navigation.show(.settings)
    }

    public func dismissError() {
        errorMessage = nil
    }

    /// Anzeigename eines Modells; unbekannte Modelle mit ihrer ID.
    public func modelName(_ selection: ModelSelection?) -> String {
        guard let selection else {
            return "Kein Modell"
        }
        if modelsProviderID == selection.providerID,
           let info = models.first(where: { $0.id == selection.modelID }),
           !info.displayName.isEmpty {
            return info.displayName
        }
        return selection.modelID
    }

    // MARK: Strom

    private func consume(_ stream: AsyncThrowingStream<ChatUpdate, any Error>, generation current: Int) async {
        var assistantID: MaatID?
        do {
            for try await update in stream {
                guard generation == current else {
                    return
                }
                switch update {
                case .textDelta(let piece):
                    activity = nil
                    assistantID = appendAssistant(piece, to: assistantID)
                case .toolStarted(let name):
                    activity = "Werkzeug läuft: " + name
                case .proposalCreated(let id):
                    activity = nil
                    lines.append(ChatLine(
                        id: MaatID(),
                        kind: .proposal(id),
                        text: "Vorschlag erstellt · Bestätigung ausstehend"
                    ))
                case .finished(let id):
                    conversationID = id
                }
            }
        } catch {
            guard generation == current, !ModelText.isCancellation(error) else {
                return
            }
            errorMessage = ModelText.reason(for: error)
        }
    }

    private func appendAssistant(_ piece: String, to lineID: MaatID?) -> MaatID {
        if let lineID, let index = lines.firstIndex(where: { $0.id == lineID }) {
            lines[index].text += piece
            return lineID
        }
        let line = ChatLine(id: MaatID(), kind: .assistant, text: piece)
        lines.append(line)
        return line.id
    }
}
