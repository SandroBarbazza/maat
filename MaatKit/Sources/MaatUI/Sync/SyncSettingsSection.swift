import Foundation
import MaatCore
import SwiftUI
import UniformTypeIdentifiers

/// Abschnitt «Abgleich» der Einstellungen: gewählter Ordner, «Ordner wählen …» über den
/// Systemdialog, «Jetzt abgleichen», «Ordner entfernen», Stand und übersprungene Dateien.
/// Im Demo-Modus nur «Im Demo-Modus aus»; ist der Speicher nicht geöffnet, nur ein Hinweis.
public struct SyncSettingsSection: View {
    private let environment: AppEnvironment
    private let navigation: NavigationModel
    @State private var model: SyncSettingsModel
    @State private var isChoosingFolder = false
    @State private var isWorking = false

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        self._model = State(initialValue: SyncSettingsModel(environment: environment))
    }

    public var body: some View {
        Section {
            if environment.isDemo {
                Text("Im Demo-Modus aus")
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            } else if environment.startupIssue != nil {
                Text("Aus, weil der Speicher von maat nicht geöffnet werden konnte.")
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            } else {
                activeContent
            }
        } header: {
            Text("Abgleich")
        } footer: {
            if !environment.isDemo && environment.startupIssue == nil {
                Text("maat gleicht seine eigenen Daten über Dateien im gewählten Ordner ab, z. B. in iCloud Drive. Die Dateien enthalten Titel verknüpfter Einträge und liegen unverschlüsselt im gewählten Ordner. Freigaben, Vorschläge, Gespräche und Anbieter bleiben auf diesem Gerät.")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
        }
        .task {
            guard !environment.isDemo, environment.startupIssue == nil else { return }
            await model.load()
            await model.start()
        }
    }

    @ViewBuilder
    private var activeContent: some View {
        if let message = model.errorMessage {
            MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
        }
        HStack(spacing: MaatDesign.Spacing.m) {
            Label("Ordner", systemImage: "folder")
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            Spacer(minLength: MaatDesign.Spacing.s)
            Text(model.folderName ?? "Keiner gewählt")
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(model.folderName == nil ? .textSecondary : .textPrimary))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        HStack(spacing: MaatDesign.Spacing.m) {
            Text("Stand")
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            Spacer(minLength: MaatDesign.Spacing.s)
            MaatStatusBadge(model.statusText(), systemImage: statusSymbol, role: statusRole)
        }
        if let skipped = model.lastReport?.skippedFiles, !skipped.isEmpty {
            VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs) {
                Label("Übersprungene Dateien", systemImage: "doc.badge.ellipsis")
                    .font(MaatDesign.Typography.caption.weight(.semibold))
                    .foregroundStyle(MaatDesign.Palette.color(.conflict))
                ForEach(skipped, id: \.self) { name in
                    Text(verbatim: name)
                        .font(MaatDesign.Typography.caption.monospaced())
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                        .textSelection(.enabled)
                }
                Text("Diese Dateien sind beschädigt, zu gross oder stammen von einer neueren maat-Version. maat versucht es bei jedem Abgleich erneut.")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        HStack(spacing: MaatDesign.Spacing.m) {
            Button {
                isChoosingFolder = true
            } label: {
                Label("Ordner wählen …", systemImage: "folder.badge.plus")
            }
            .disabled(isWorking)
            Button {
                run { await model.syncNow() }
            } label: {
                Label("Jetzt abgleichen", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(isWorking || !isConfigured || model.state == .running)
            Spacer(minLength: MaatDesign.Spacing.s)
            Button(role: .destructive) {
                run { await model.removeFolder() }
            } label: {
                Label("Ordner entfernen", systemImage: "folder.badge.minus")
            }
            .disabled(isWorking || !isConfigured)
        }
        .fileImporter(
            isPresented: $isChoosingFolder,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            run { await model.chooseFolder(url) }
        }
    }

    private var isConfigured: Bool {
        model.state != .notConfigured
    }

    private func run(_ action: @escaping @MainActor () async -> Void) {
        guard !isWorking else { return }
        isWorking = true
        Task { @MainActor in
            await action()
            isWorking = false
        }
    }

    private var statusRole: MaatDesign.Role {
        switch model.state {
        case .notConfigured:
            return .textSecondary
        case .idle(let lastRun):
            return lastRun == nil ? .textSecondary : .success
        case .running:
            return .accent
        case .failed:
            return .conflict
        }
    }

    private var statusSymbol: String {
        switch model.state {
        case .notConfigured:
            return "minus.circle"
        case .idle:
            return "checkmark.circle"
        case .running:
            return "arrow.triangle.2.circlepath"
        case .failed:
            return "exclamationmark.triangle"
        }
    }
}
