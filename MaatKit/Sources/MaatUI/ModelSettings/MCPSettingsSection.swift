import AppKit
import MaatCore
import SwiftUI

/// Abschnitt «MCP-Dienst» der Einstellungen: Schalter, Port, Adresse, Token (nur auf
/// Anfrage sichtbar), Kopieren, Erneuern, Stand.
public struct MCPSettingsSection: View {
    private let environment: AppEnvironment
    private let navigation: NavigationModel
    @State private var model: MCPSettingsModel
    @State private var portInput: String = ""

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        self._model = State(initialValue: MCPSettingsModel(environment: environment))
    }

    public var body: some View {
        Section {
            if let message = model.errorMessage {
                MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
            }
            if let notice = model.notice {
                MaatNoticeRow(notice, systemImage: "info.circle", role: .accent)
            }
            Toggle("MCP-Dienst aktiv", isOn: Binding(
                get: { model.isEnabled },
                set: { enabled in
                    Task { await model.setEnabled(enabled) }
                }
            ))
            .disabled(model.isWorking)
            HStack(spacing: MaatDesign.Spacing.m) {
                Text("Stand")
                Spacer()
                MaatStatusBadge(model.statusText(), role: statusRole)
            }
            HStack(spacing: MaatDesign.Spacing.m) {
                TextField("Port", text: $portInput)
                    .onSubmit(applyPort)
                Button("Port übernehmen", action: applyPort)
                    .disabled(model.isWorking || Int(portInput) == nil || Int(portInput) == model.port)
            }
            HStack(spacing: MaatDesign.Spacing.m) {
                Text("Adresse")
                Spacer()
                Text(verbatim: model.endpoint())
                    .textSelection(.enabled)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            tokenRow
        } header: {
            Text("MCP-Dienst")
        } footer: {
            Text("Der Dienst hört nur auf diesem Mac (127.0.0.1) und verlangt das Token. Vorschläge von MCP-Clients bestätigst du in maat.")
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
        .task {
            await model.load()
            portInput = String(model.port)
        }
        .onChange(of: model.port) { _, port in
            portInput = String(port)
        }
    }

    @ViewBuilder
    private var tokenRow: some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            HStack(spacing: MaatDesign.Spacing.m) {
                Text("Zugangstoken")
                Spacer()
                if let token = model.tokenVisible {
                    Button("Kopieren") {
                        copy(token)
                    }
                    Button("Verbergen") {
                        model.hideToken()
                    }
                } else {
                    Button("Anzeigen") {
                        Task { await model.revealToken() }
                    }
                }
                Button("Token erneuern") {
                    Task { await model.regenerateToken() }
                }
                .disabled(model.isWorking)
            }
            if let token = model.tokenVisible {
                Text(verbatim: token)
                    .font(MaatDesign.Typography.caption.monospaced())
                    .textSelection(.enabled)
                    .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            }
        }
    }

    private var statusRole: MaatDesign.Role {
        switch model.status {
        case .disabled:
            return .textSecondary
        case .running:
            return .success
        case .failed:
            return .conflict
        }
    }

    private func applyPort() {
        guard let port = Int(portInput.trimmingCharacters(in: .whitespaces)) else {
            portInput = String(model.port)
            return
        }
        Task {
            await model.setPort(port)
            portInput = String(model.port)
        }
    }

    private func copy(_ token: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(token, forType: .string)
    }
}
