import MaatCore
import SwiftUI

/// Einklappbare Chat-Spalte rechts (ein- und ausgeblendet über die Schale). Ohne Modell ein
/// ruhiger Hinweis; sonst Verlauf, Eingabe und Modellwahl. Darunter die Liste «Ausstehend».
/// Texte von Modellen, Werkzeugen und Vorschlägen erscheinen wörtlich (`Text(verbatim:)`):
/// kein Markdown, keine Links, keine daraus abgeleiteten Aktionen.
public struct ChatPanel: View {
    private let environment: AppEnvironment
    private let navigation: NavigationModel
    @State private var model: ChatModel
    @State private var inbox: ProposalInboxModel
    @State private var pendingSwitch: ModelSelection?

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        self._model = State(initialValue: ChatModel(environment: environment, navigation: navigation))
        self._inbox = State(initialValue: ProposalInboxModel(environment: environment, navigation: navigation))
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            MaatSeparator()
            if model.isModelReady {
                conversation
            } else {
                noModel
            }
            if !inbox.pending.isEmpty || inbox.errorMessage != nil {
                MaatSeparator()
                pendingList
            }
        }
        .background(MaatDesign.Palette.color(.surface))
        .task {
            await model.load()
        }
        .task {
            await inbox.start()
        }
        .confirmationDialog(
            "Gesprächskontext mitnehmen?",
            isPresented: Binding(
                get: { pendingSwitch != nil },
                set: { if !$0 { pendingSwitch = nil } }
            ),
            presenting: pendingSwitch
        ) { selection in
            Button("Kontext mitnehmen") {
                switchModel(to: selection, carryContext: true)
            }
            Button("Neu beginnen") {
                switchModel(to: selection, carryContext: false)
            }
            Button("Abbrechen", role: .cancel) {
                pendingSwitch = nil
            }
        } message: { _ in
            Text("Mitgenommen wird nur, was die Freigaben weiterhin erlauben.")
        }
    }

    // MARK: Kopf

    private var header: some View {
        HStack(spacing: MaatDesign.Spacing.s) {
            Text("Chat")
                .font(MaatDesign.Typography.heading)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            Spacer()
            if model.isModelReady {
                modelMenu
                Button("Neues Gespräch", systemImage: "square.and.pencil") {
                    model.newConversation()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(model.isStreaming)
                .help("Neues Gespräch")
            }
            Button("Chat ausblenden", systemImage: "sidebar.trailing") {
                navigation.toggleChat()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("Chat ausblenden")
        }
        .padding(MaatDesign.Spacing.m)
    }

    private var modelMenu: some View {
        Menu {
            if model.providers.count > 1 {
                ForEach(model.providers, id: \.id) { provider in
                    Button {
                        Task { await model.loadModels(for: provider.id) }
                    } label: {
                        Text(verbatim: "Anbieter: " + provider.name)
                    }
                }
                Divider()
            }
            if model.models.isEmpty {
                Text("Keine Modelle geladen")
            }
            ForEach(model.models, id: \.id) { info in
                Button {
                    requestSwitch(info)
                } label: {
                    Text(verbatim: info.displayName.isEmpty ? info.id : info.displayName)
                }
            }
            Divider()
            Button("Einstellungen …") {
                model.openSettings()
            }
        } label: {
            Text(verbatim: model.modelName(model.activeSelection))
                .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(model.isStreaming)
    }

    // MARK: Ohne Modell

    private var noModel: some View {
        VStack(spacing: MaatDesign.Spacing.m) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(MaatDesign.Typography.title)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .accessibilityHidden(true)
            Text("Kein Modell verbunden")
                .font(MaatDesign.Typography.heading)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            Text("Anbieter und Modell lassen sich in den Einstellungen festlegen. maat funktioniert auch ohne Modell vollständig.")
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .multilineTextAlignment(.center)
            Button("Einstellungen öffnen") {
                model.openSettings()
            }
        }
        .padding(MaatDesign.Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Gespräch

    private var conversation: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
                        if model.lines.isEmpty {
                            Text("Frag nach deinen Terminen, Aufgaben oder freien Zeiten.")
                                .font(MaatDesign.Typography.caption)
                                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                        }
                        ForEach(model.lines) { line in
                            lineView(line)
                                .id(line.id)
                        }
                        if let activity = model.activity {
                            Text(verbatim: activity)
                                .font(MaatDesign.Typography.caption)
                                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                        }
                    }
                    .padding(MaatDesign.Spacing.m)
                }
                .onChange(of: model.lines.last) { _, last in
                    if let last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            if let message = model.errorMessage {
                MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict) {
                    Button("Ausblenden", systemImage: "xmark") {
                        model.dismissError()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, MaatDesign.Spacing.m)
                .padding(.vertical, MaatDesign.Spacing.s)
            }
            MaatSeparator()
            input
        }
    }

    @ViewBuilder
    private func lineView(_ line: ChatLine) -> some View {
        switch line.kind {
        case .user:
            HStack {
                Spacer(minLength: MaatDesign.Spacing.xl)
                Text(verbatim: line.text)
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                    .textSelection(.enabled)
                    .padding(MaatDesign.Spacing.s)
                    .maatSurface(.surfaceRaised)
            }
        case .assistant:
            Text(verbatim: line.text)
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .notice:
            Text(verbatim: line.text)
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        case .proposal(let proposalID):
            MaatNoticeRow(line.text, systemImage: "tray.full", role: .accent) {
                Button("Prüfen") {
                    Task { await model.review(proposalID) }
                }
            }
            .padding(MaatDesign.Spacing.s)
            .maatSurface(.surfaceRaised)
        }
    }

    private var input: some View {
        HStack(alignment: .bottom, spacing: MaatDesign.Spacing.s) {
            TextField("Nachricht", text: Binding(
                get: { model.draft },
                set: { model.draft = $0 }
            ), axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .lineLimit(1...6)
            .onSubmit(send)
            .disabled(model.isStreaming)
            if model.isStreaming {
                Button("Stopp", systemImage: "stop.circle") {
                    model.stop()
                }
                .labelStyle(.iconOnly)
                .help("Antwort abbrechen")
            } else {
                Button("Senden", systemImage: "arrow.up.circle") {
                    send()
                }
                .labelStyle(.iconOnly)
                .disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Senden")
            }
        }
        .padding(MaatDesign.Spacing.m)
    }

    // MARK: Ausstehend

    private var pendingList: some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            MaatSectionHeader("Ausstehend", systemImage: "tray.full")
            if let message = inbox.errorMessage {
                MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
            }
            ForEach(inbox.pending, id: \.id) { proposal in
                HStack(spacing: MaatDesign.Spacing.s) {
                    Text(verbatim: inbox.label(proposal))
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                        .lineLimit(2)
                    Spacer(minLength: MaatDesign.Spacing.s)
                    Button("Prüfen") {
                        inbox.open(proposal.id)
                    }
                }
            }
        }
        .padding(MaatDesign.Spacing.m)
    }

    // MARK: Aktionen

    private func send() {
        Task { await model.send() }
    }

    private func requestSwitch(_ info: ModelInfo) {
        guard let providerID = model.modelsProviderID else {
            return
        }
        let selection = ModelSelection(providerID: providerID, modelID: info.id)
        guard selection != model.activeSelection else {
            return
        }
        if model.conversationID == nil {
            switchModel(to: selection, carryContext: false)
        } else {
            pendingSwitch = selection
        }
    }

    private func switchModel(to selection: ModelSelection, carryContext: Bool) {
        pendingSwitch = nil
        Task { await model.switchModel(to: selection, carryContext: carryContext) }
    }
}
