import MaatCore
import SwiftUI

/// Abschnitte «Freigaben für Modelle» und «Modellanbieter» der Einstellungen.
/// Schalter zeigen den gespeicherten Stand; Schlüsselfelder sind nie vorausgefüllt.
public struct ModelSettingsSection: View {
    private let environment: AppEnvironment
    private let navigation: NavigationModel
    @State private var policy: AccessPolicyModel
    @State private var providers: ProviderSettingsModel
    @State private var form: ProviderForm?
    @State private var chosenModel: [MaatID: String] = [:]

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        self._policy = State(initialValue: AccessPolicyModel(environment: environment))
        self._providers = State(initialValue: ProviderSettingsModel(environment: environment))
    }

    public var body: some View {
        Group {
            policySection
            providerSection
        }
        .task {
            await policy.load()
            await providers.load()
        }
    }

    // MARK: Freigaben

    private var policySection: some View {
        Section {
            if let message = policy.errorMessage {
                MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
            }
            sourceGroup("Kalender", entity: .event)
            sourceGroup("Erinnerungslisten", entity: .reminder)
            Text("Aktionen")
                .font(MaatDesign.Typography.heading)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            ForEach(ModelAction.allCases, id: \.self) { action in
                Toggle(policy.actionTitle(action), isOn: Binding(
                    get: { policy.allowedActions.contains(action) },
                    set: { allowed in
                        Task { await policy.setAction(action, allowed: allowed) }
                    }
                ))
                .disabled(policy.isSaving)
            }
        } header: {
            Text("Freigaben für Modelle")
        } footer: {
            Text("Gilt für alle Modelle und alle MCP-Clients. Vorgabe: nichts freigegeben. Jede Änderung durch ein Modell bleibt ein Vorschlag, bis du ihn in maat bestätigst.")
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
    }

    @ViewBuilder
    private func sourceGroup(_ title: String, entity: AppleEntity) -> some View {
        let sources = policy.calendars.filter { $0.entity == entity }
        Text(title)
            .font(MaatDesign.Typography.heading)
            .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
        if sources.isEmpty {
            Text("Keine Quellen verfügbar")
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
        ForEach(sources) { source in
            Toggle(isOn: Binding(
                get: { policy.allowedCalendarIDs.contains(source.id) },
                set: { allowed in
                    Task { await policy.setCalendar(source.id, allowed: allowed) }
                }
            )) {
                Text(verbatim: source.title + " · " + source.sourceTitle)
            }
            .disabled(policy.isSaving)
        }
    }

    // MARK: Anbieter

    private var providerSection: some View {
        Section {
            if let message = providers.errorMessage {
                MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
            }
            selectionRow
            ForEach(providers.configs, id: \.id) { config in
                providerRow(config)
            }
            if let current = form {
                providerForm(current)
            } else {
                HStack(spacing: MaatDesign.Spacing.m) {
                    Button("Anthropic hinzufügen") {
                        startForm(kind: .anthropic, existing: nil)
                    }
                    Button("OpenAI-kompatibel hinzufügen") {
                        startForm(kind: .openAICompatible, existing: nil)
                    }
                }
            }
        } header: {
            Text("Modellanbieter")
        } footer: {
            Text("Schlüssel liegen nur im Schlüsselbund und werden nie angezeigt. Ohne Modell bleibt maat vollständig bedienbar.")
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
    }

    private var selectionRow: some View {
        HStack(spacing: MaatDesign.Spacing.m) {
            Text("Modell im Chat")
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            Spacer()
            if let selection = providers.selection {
                Text(verbatim: selectionName(selection))
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                Button("Trennen") {
                    Task { await providers.select(nil) }
                }
            } else {
                Text("Kein Modell verbunden")
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
        }
    }

    private func providerRow(_ config: ProviderConfig) -> some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            HStack(spacing: MaatDesign.Spacing.m) {
                VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs) {
                    Text(verbatim: config.name)
                        .font(MaatDesign.Typography.body)
                        .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                    Text(verbatim: ProviderSettingsModel.kindName(config.kind) + " · " + config.baseURL.absoluteString)
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                }
                Spacer()
                Button("Verbindung testen") {
                    Task { await providers.test(config.id) }
                }
                Button("Bearbeiten") {
                    startForm(kind: config.kind, existing: config)
                }
                .disabled(form != nil)
                Button("Entfernen", role: .destructive) {
                    Task { await providers.remove(config.id) }
                }
                .disabled(providers.isWorking)
            }
            if let result = providers.testResult[config.id] {
                Text(verbatim: result)
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            if let list = providers.models[config.id], !list.isEmpty {
                modelChoice(config, models: list)
            }
        }
        .padding(.vertical, MaatDesign.Spacing.xs)
    }

    private func modelChoice(_ config: ProviderConfig, models list: [ModelInfo]) -> some View {
        let current = chosenModel[config.id] ?? providers.suggestedModelID(for: config.id) ?? ""
        return HStack(spacing: MaatDesign.Spacing.m) {
            Picker("Modell", selection: Binding(
                get: { current },
                set: { chosenModel[config.id] = $0 }
            )) {
                ForEach(list, id: \.id) { info in
                    Text(verbatim: info.displayName.isEmpty ? info.id : info.displayName).tag(info.id)
                }
            }
            Button("Für den Chat verwenden") {
                Task {
                    await providers.select(ModelSelection(providerID: config.id, modelID: current))
                }
            }
            .disabled(current.isEmpty || providers.selection == ModelSelection(providerID: config.id, modelID: current))
        }
    }

    // MARK: Formular

    private func providerForm(_ current: ProviderForm) -> some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            Text(current.existing == nil ? "Neuer Anbieter: " + ProviderSettingsModel.kindName(current.kind) : "Anbieter bearbeiten")
                .font(MaatDesign.Typography.heading)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            TextField("Name", text: formBinding(\.name))
            TextField("Basis-URL", text: formBinding(\.baseURL))
                .autocorrectionDisabled()
            if current.kind == .openAICompatible {
                Text("Beispiele: https://api.openai.com/v1 · http://192.168.1.20:11434/v1 (Rechner im Heimnetz)")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            if let hint = addressHint(current.baseURL) {
                Text(hint)
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.conflict))
            }
            SecureField(
                current.kind == .anthropic ? "API-Schlüssel" : "API-Schlüssel (optional)",
                text: Binding(
                    get: { providers.secretInput },
                    set: { providers.secretInput = $0 }
                )
            )
            if current.existing != nil {
                Text("Leer lassen, um den gespeicherten Schlüssel zu behalten.")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            HStack(spacing: MaatDesign.Spacing.m) {
                Spacer()
                Button("Abbrechen") {
                    providers.secretInput = ""
                    form = nil
                }
                Button("Sichern") {
                    Task {
                        let saved = await providers.save(
                            kind: current.kind,
                            name: current.name,
                            baseURL: current.baseURL,
                            existing: current.existing
                        )
                        if saved {
                            form = nil
                        }
                    }
                }
                .disabled(providers.isWorking)
            }
        }
        .padding(.vertical, MaatDesign.Spacing.xs)
    }

    private func startForm(kind: ProviderKind, existing: ProviderConfig?) {
        providers.secretInput = ""
        if let existing {
            form = ProviderForm(
                kind: existing.kind,
                name: existing.name,
                baseURL: existing.baseURL.absoluteString,
                existing: existing.id
            )
        } else {
            form = ProviderForm(
                kind: kind,
                name: ProviderSettingsModel.kindName(kind),
                baseURL: ProviderSettingsModel.defaultURL(for: kind),
                existing: nil
            )
        }
    }

    private func formBinding(_ keyPath: WritableKeyPath<ProviderForm, String>) -> Binding<String> {
        Binding(
            get: { form?[keyPath: keyPath] ?? "" },
            set: { value in
                guard var current = form else {
                    return
                }
                current[keyPath: keyPath] = value
                form = current
            }
        )
    }

    private func addressHint(_ text: String) -> String? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        if case .invalid(let message) = ProviderAddress.check(text) {
            return message
        }
        return nil
    }

    private func selectionName(_ selection: ModelSelection) -> String {
        let provider = providers.configs.first { $0.id == selection.providerID }?.name ?? "Unbekannter Anbieter"
        let model = providers.models[selection.providerID]?.first { $0.id == selection.modelID }
        let modelName = model.map { $0.displayName.isEmpty ? $0.id : $0.displayName } ?? selection.modelID
        return provider + " · " + modelName
    }
}

/// Eingaben des Anbieterformulars; ohne Schlüssel (der steht nur in `secretInput`).
private struct ProviderForm: Equatable {
    var kind: ProviderKind
    var name: String
    var baseURL: String
    var existing: MaatID?
}
