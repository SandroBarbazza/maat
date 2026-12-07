import MaatCore
import SwiftUI

/// Einstieg «Umplanung» als Sheet, für eine Verschiebeanfrage oder einen fertigen Plan.
/// Oben die Konflikte, darunter je Änderung eine Zeile mit Auswahl; geschrieben wird erst mit
/// «Übernehmen». Die Logik liegt in `RescheduleModel`.
public struct RescheduleScreen: View {
    @State private var model: RescheduleModel

    public init(request: MoveRequest, environment: AppEnvironment, navigation: NavigationModel) {
        self._model = State(
            initialValue: RescheduleModel(request: request, environment: environment, navigation: navigation)
        )
    }

    public init(plan: ReschedulePlan, environment: AppEnvironment, navigation: NavigationModel) {
        self._model = State(
            initialValue: RescheduleModel(plan: plan, environment: environment, navigation: navigation)
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            MaatSectionHeader("Umplanung", systemImage: "arrow.left.arrow.right")
                .padding(MaatDesign.Spacing.l)
            MaatSeparator()
            ScrollView {
                VStack(alignment: .leading, spacing: MaatDesign.Spacing.l) {
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(MaatDesign.Spacing.l)
            }
            MaatSeparator()
            footer
                .padding(MaatDesign.Spacing.l)
        }
        .frame(minWidth: Self.minWidth, minHeight: Self.minHeight)
        .background(MaatDesign.Palette.color(.surface))
        .task {
            await model.load()
        }
    }

    /// Mindestgrösse des Sheets im Raster der Abstände.
    private static let minWidth = MaatDesign.Spacing.xxl * 18
    private static let minHeight = MaatDesign.Spacing.xxl * 12

    // MARK: Inhalt

    @ViewBuilder
    private var content: some View {
        if let message = model.errorMessage {
            MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
        }
        if let plan = model.plan {
            if !plan.conflicts.isEmpty {
                conflictSection(plan.conflicts)
            }
            if plan.changes.isEmpty {
                Text("Keine Änderung vorgeschlagen.")
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            } else {
                changeSection(plan.changes)
            }
        } else if model.errorMessage == nil {
            HStack(spacing: MaatDesign.Spacing.s) {
                ProgressView()
                    .controlSize(.small)
                Text("Umplanung wird berechnet …")
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
        }
    }

    private func conflictSection(_ conflicts: [Conflict]) -> some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            MaatSectionHeader("Konflikte", systemImage: "exclamationmark.triangle")
            ForEach(Array(conflicts.enumerated()), id: \.offset) { entry in
                MaatNoticeRow(
                    model.conflictText(entry.element),
                    systemImage: "exclamationmark.triangle.fill",
                    role: .conflict
                )
            }
        }
    }

    private func changeSection(_ changes: [ProposedMove]) -> some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            MaatSectionHeader("Änderungen", systemImage: "list.bullet")
            ForEach(changes) { change in
                changeRow(change)
            }
        }
    }

    private func changeRow(_ change: ProposedMove) -> some View {
        let applied = model.isApplied(change.id)
        return HStack(alignment: .top, spacing: MaatDesign.Spacing.m) {
            selectionControl(change.id, applied: applied)
            VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.s) {
                    Text(change.title)
                        .font(MaatDesign.Typography.body.weight(.semibold))
                        .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                    MaatStatusBadge(model.causeText(change.cause))
                    if applied {
                        MaatStatusBadge("Übernommen", systemImage: "checkmark", role: .success)
                    }
                    Spacer(minLength: MaatDesign.Spacing.s)
                }
                Text("Bisher: " + model.intervalText(change.old))
                    .font(MaatDesign.Typography.caption.monospacedDigit())
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                Text("Neu: " + model.intervalText(change.new))
                    .font(MaatDesign.Typography.body.monospacedDigit())
                    .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                ForEach(Array(change.warnings.enumerated()), id: \.offset) { entry in
                    colouredLine(
                        model.warningText(entry.element),
                        systemImage: "exclamationmark.circle",
                        role: .conflict
                    )
                }
                if let reason = model.failureReason(for: change.id) {
                    colouredLine(reason, systemImage: "xmark.octagon", role: .conflict)
                }
            }
        }
        .padding(MaatDesign.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .maatSurface(applied ? .surface : .surfaceRaised)
    }

    @ViewBuilder
    private func selectionControl(_ id: MaatID, applied: Bool) -> some View {
        if applied {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(MaatDesign.Palette.color(.success))
                .accessibilityLabel("Übernommen")
        } else {
            Toggle(
                "Auswählen",
                isOn: Binding(
                    get: { model.selected.contains(id) },
                    set: { _ in model.toggle(id) }
                )
            )
            .labelsHidden()
            #if os(macOS)
            .toggleStyle(.checkbox)
            #endif
            .disabled(model.isApplying)
        }
    }

    private func colouredLine(_ text: String, systemImage: String, role: MaatDesign.Role) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.xs) {
            Image(systemName: systemImage)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(MaatDesign.Typography.caption)
        .foregroundStyle(MaatDesign.Palette.color(role))
    }

    // MARK: Schaltflächen

    /// Nur «Schliessen», solange es nichts zu übernehmen gibt: Plan fehlt (Laden, Fehler)
    /// oder enthält keine Änderung.
    private var offersOnlyClose: Bool {
        guard let plan = model.plan else {
            return true
        }
        return plan.changes.isEmpty
    }

    private var footer: some View {
        HStack(spacing: MaatDesign.Spacing.s) {
            if model.isApplying {
                ProgressView()
                    .controlSize(.small)
                Text("Wird übernommen …")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            Spacer()
            if offersOnlyClose {
                Button("Schliessen") {
                    model.cancel()
                }
                .keyboardShortcut(.cancelAction)
            } else {
                Button(hasAppliedAny ? "Schliessen" : "Abbrechen") {
                    model.cancel()
                }
                .keyboardShortcut(.cancelAction)
                Button("Übernehmen (\(model.idsToSend.count))") {
                    Task {
                        await model.confirm()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isApplying)
            }
        }
    }

    /// Nach einer Teilübernahme heisst «Abbrechen» «Schliessen»: Übernommenes bleibt bestehen.
    private var hasAppliedAny: Bool {
        !(model.result?.applied.isEmpty ?? true)
    }
}
