import MaatCore
import SwiftUI

/// Vorschlagsfenster: Herkunft, je Aktion Auswahl, Beschreibung, aktueller Stand und Konflikte;
/// «Bestätigen (n)», «Verwerfen», «Schliessen». Bestätigt nur auf Klick.
/// Inhalte von Modellen und Kalendern erscheinen wörtlich (`Text(verbatim:)`).
public struct ProposalScreen: View {
    private let proposalID: MaatID
    private let environment: AppEnvironment
    private let navigation: NavigationModel
    @State private var model: ProposalModel

    public init(proposalID: MaatID, environment: AppEnvironment, navigation: NavigationModel) {
        self.proposalID = proposalID
        self.environment = environment
        self.navigation = navigation
        self._model = State(initialValue: ProposalModel(
            proposalID: proposalID,
            environment: environment,
            navigation: navigation
        ))
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            MaatSeparator()
            ScrollView {
                VStack(alignment: .leading, spacing: MaatDesign.Spacing.m) {
                    notices
                    ForEach(model.actions) { action in
                        actionRow(action)
                        MaatSeparator()
                    }
                    if model.review == nil, model.errorMessage == nil {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(MaatDesign.Spacing.l)
            }
            MaatSeparator()
            buttons
        }
        .frame(minWidth: 520, minHeight: 360)
        .background(MaatDesign.Palette.color(.surface))
        .task {
            await model.load()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs) {
            Text("Vorschlag prüfen")
                .font(MaatDesign.Typography.title)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            if !model.originLabel.isEmpty {
                MaatStatusBadge(model.originLabel, systemImage: "sparkles", role: .accent)
            }
            Text("Nichts ändert sich, bevor du bestätigst.")
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(MaatDesign.Spacing.l)
    }

    @ViewBuilder
    private var notices: some View {
        if let notice = model.staleNotice {
            MaatNoticeRow(notice, systemImage: "arrow.triangle.2.circlepath", role: .conflict)
        }
        if let message = model.errorMessage {
            MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
        }
    }

    private func actionRow(_ action: ProposedAction) -> some View {
        HStack(alignment: .top, spacing: MaatDesign.Spacing.m) {
            if model.outcome == nil {
                Toggle(isOn: Binding(
                    get: { model.selected.contains(action.id) },
                    set: { _ in model.toggle(action.id) }
                )) {
                    EmptyView()
                }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!model.isOpen || model.isWorking || !model.isExecutable(action.id))
                .accessibilityLabel("Aktion auswählen")
            }
            VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs) {
                Text(verbatim: model.actionText(action))
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let current = model.currentText(action) {
                    Text(verbatim: current)
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.conflict))
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(model.conflictTexts(action).enumerated()), id: \.offset) { _, conflict in
                    Label {
                        Text(verbatim: conflict)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.conflict))
                }
                if model.outcome == nil, model.review != nil, !model.isExecutable(action.id) {
                    Text("Nicht ausführbar")
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                }
                if let result = model.resultText(action) {
                    MaatStatusBadge(
                        result,
                        systemImage: model.isFailed(action) ? "xmark.circle" : "checkmark.circle",
                        role: model.isFailed(action) ? .conflict : .success
                    )
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var buttons: some View {
        HStack(spacing: MaatDesign.Spacing.m) {
            if model.isWorking {
                ProgressView()
                    .controlSize(.small)
            }
            Spacer()
            if model.isOpen {
                Button("Verwerfen", role: .destructive) {
                    Task { await model.cancel() }
                }
                .disabled(model.isWorking)
                Button("Schliessen") {
                    model.close()
                }
                .keyboardShortcut(.cancelAction)
                // Bewusst ohne Tastenkürzel: Bestätigt wird nur mit einem Klick.
                Button("Bestätigen (\(model.selected.count))") {
                    Task { await model.confirm() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canConfirm)
            } else {
                Button("Schliessen") {
                    model.close()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(MaatDesign.Spacing.l)
    }
}
