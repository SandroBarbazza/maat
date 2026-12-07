import MaatCore
import SwiftUI

/// Einstieg «Bereich»: Kopf mit Name, offenen Aufgaben und gebuchter Zeit, darunter Termine,
/// Aufgaben, Fristen und Verlauf. Bearbeiten als Sheet innerhalb der Ansicht. Die Logik liegt
/// in `AreaModel` und `AreaEditorModel`.
public struct AreaScreen: View {
    private let areaID: MaatID
    private let environment: AppEnvironment
    @State private var model: AreaModel
    @State private var isEditing = false

    public init(areaID: MaatID, environment: AppEnvironment, navigation: NavigationModel) {
        self.areaID = areaID
        self.environment = environment
        self._model = State(initialValue: AreaModel(areaID: areaID, environment: environment, navigation: navigation))
    }

    public var body: some View {
        Group {
            if let area = model.area {
                content(area)
            } else {
                missingArea
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MaatDesign.Palette.color(.background))
        .task {
            await model.start()
        }
        .sheet(isPresented: $isEditing) {
            AreaEditorSheet(areaID: areaID, environment: environment) {
                isEditing = false
            }
        }
    }

    private var missingArea: some View {
        VStack(spacing: MaatDesign.Spacing.m) {
            Image(systemName: "folder.badge.questionmark")
                .font(MaatDesign.Typography.title)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .accessibilityHidden(true)
            Text("Bereich nicht gefunden")
                .font(MaatDesign.Typography.title)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            Text("Dieser Bereich existiert nicht mehr. Seine Termine und Aufgaben bleiben in Apple erhalten.")
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .multilineTextAlignment(.center)
        }
        .padding(MaatDesign.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func content(_ area: Area) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MaatDesign.Spacing.xl) {
                header(area)
                if let message = model.errorMessage {
                    MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
                }
                if let overview = model.overview {
                    section("Termine", systemImage: "calendar", items: overview.events, empty: "Keine Termine.") {
                        eventRow($0)
                    }
                    section("Aufgaben", systemImage: "checklist", items: overview.tasks, empty: "Keine Aufgaben.") {
                        taskRow($0)
                    }
                    section("Fristen", systemImage: "flag", items: overview.deadlines, empty: "Keine Fristen.") {
                        deadlineRow($0)
                    }
                    section(
                        "Verlauf",
                        systemImage: "clock.arrow.circlepath",
                        items: overview.history,
                        empty: "Keine gelöschten Einträge."
                    ) {
                        historyRow($0)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(MaatDesign.Spacing.l)
        }
    }

    // MARK: Kopf

    private func header(_ area: Area) -> some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.m) {
                Text(area.name)
                    .font(MaatDesign.Typography.title)
                    .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                    .lineLimit(2)
                if area.archivedAt != nil {
                    MaatStatusBadge("Archiviert")
                }
                Spacer(minLength: MaatDesign.Spacing.s)
                if let overview = model.overview {
                    MaatStatusBadge(
                        overview.openTaskCount == 1 ? "1 offene Aufgabe" : "\(overview.openTaskCount) offene Aufgaben",
                        systemImage: "circle",
                        role: .textSecondary
                    )
                    .monospacedDigit()
                    MaatStatusBadge(
                        KanbanAreaFormat.duration(seconds: overview.bookedSeconds),
                        systemImage: "clock",
                        role: .accent
                    )
                    .monospacedDigit()
                }
            }
            Text(sourcesText)
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .lineLimit(3)
            HStack(spacing: MaatDesign.Spacing.s) {
                Button {
                    model.newTask()
                } label: {
                    Label("Neue Aufgabe", systemImage: "plus")
                }
                Button {
                    model.newEvent()
                } label: {
                    Label("Neuer Termin", systemImage: "calendar.badge.plus")
                }
                Spacer(minLength: MaatDesign.Spacing.s)
                Button {
                    isEditing = true
                } label: {
                    Label("Bereich bearbeiten", systemImage: "pencil")
                }
            }
        }
    }

    private var sourcesText: String {
        guard !model.sources.isEmpty else {
            return "Keine verknüpften Kalender oder Listen."
        }
        return "Quellen: " + model.sources.map(\.title).joined(separator: ", ")
    }

    // MARK: Abschnitte

    private func section<Row: View>(
        _ title: String,
        systemImage: String,
        items: [PlanItem],
        empty: String,
        @ViewBuilder row: @escaping (PlanItem) -> Row
    ) -> some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            MaatSectionHeader(title, systemImage: systemImage) {
                Text("\(items.count)")
                    .font(MaatDesign.Typography.caption.monospacedDigit())
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            if items.isEmpty {
                Text(empty)
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { entry in
                        if entry.offset > 0 {
                            MaatSeparator()
                        }
                        row(entry.element)
                            .padding(.horizontal, MaatDesign.Spacing.m)
                            .padding(.vertical, MaatDesign.Spacing.s)
                    }
                }
                .maatSurface(.surface)
            }
        }
    }

    private func eventRow(_ item: PlanItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.m) {
            Image(systemName: item.isWorkBlock ? "hammer" : "calendar")
                .foregroundStyle(MaatDesign.Palette.color(item.isWorkBlock ? .accent : .textSecondary))
                .accessibilityHidden(true)
            titleText(item, completed: false)
            Spacer(minLength: MaatDesign.Spacing.s)
            if let when = model.format.when(item) {
                Text(when)
                    .font(MaatDesign.Typography.caption.monospacedDigit())
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.open(item.id)
        }
        .contextMenu {
            Button("Öffnen") {
                model.open(item.id)
            }
        }
    }

    private func taskRow(_ item: PlanItem) -> some View {
        let completed = item.reminder?.isCompleted ?? false
        return HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.m) {
            Button {
                Task {
                    await model.toggleCompleted(item.id)
                }
            } label: {
                Image(systemName: completed ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(MaatDesign.Palette.color(completed ? .success : .textSecondary))
            }
            .buttonStyle(.plain)
            .help(completed ? "Wieder öffnen" : "Abhaken")
            .accessibilityLabel(completed ? "Wieder öffnen" : "Abhaken")
            titleText(item, completed: completed)
            Spacer(minLength: MaatDesign.Spacing.s)
            if let progress = item.progress, progress.total > 0 {
                Label("\(progress.done)/\(progress.total)", systemImage: "checklist")
                    .font(MaatDesign.Typography.caption.monospacedDigit())
                    .foregroundStyle(
                        MaatDesign.Palette.color(progress.done >= progress.total ? .success : .textSecondary)
                    )
            }
            if let due = item.reminder?.due {
                Text(model.format.due(due))
                    .font(MaatDesign.Typography.caption.monospacedDigit())
                    .foregroundStyle(MaatDesign.Palette.color(model.isOverdue(item) ? .conflict : .textSecondary))
            }
            if item.bookedSeconds > 0 {
                Label(KanbanAreaFormat.duration(seconds: item.bookedSeconds), systemImage: "clock")
                    .font(MaatDesign.Typography.caption.monospacedDigit())
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            Button {
                Task {
                    await model.unassign(item.id)
                }
            } label: {
                Image(systemName: "minus.circle")
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            .buttonStyle(.plain)
            .help("Aus Bereich entfernen")
            .accessibilityLabel("Aus Bereich entfernen")
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.open(item.id)
        }
        .contextMenu {
            Button("Öffnen") {
                model.open(item.id)
            }
            Button(completed ? "Wieder öffnen" : "Abhaken") {
                Task {
                    await model.toggleCompleted(item.id)
                }
            }
            Button("Aus Bereich entfernen") {
                Task {
                    await model.unassign(item.id)
                }
            }
        }
    }

    private func deadlineRow(_ item: PlanItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.m) {
            Image(systemName: "flag.fill")
                .foregroundStyle(MaatDesign.Palette.color(model.isOverdue(item) ? .conflict : .accent))
                .accessibilityHidden(true)
            titleText(item, completed: item.reminder?.isCompleted ?? false)
            Spacer(minLength: MaatDesign.Spacing.s)
            if !item.deadlineMembers.isEmpty {
                Text(item.deadlineMembers.count == 1 ? "1 Aufgabe" : "\(item.deadlineMembers.count) Aufgaben")
                    .font(MaatDesign.Typography.caption.monospacedDigit())
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            if let when = model.format.when(item) {
                Text(when)
                    .font(MaatDesign.Typography.caption.monospacedDigit())
                    .foregroundStyle(MaatDesign.Palette.color(model.isOverdue(item) ? .conflict : .textSecondary))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            model.open(item.id)
        }
        .contextMenu {
            Button("Öffnen") {
                model.open(item.id)
            }
        }
    }

    /// Gelöschter Eintrag mit seiner gebuchten Zeit; nicht mehr zu öffnen.
    private func historyRow(_ item: PlanItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.m) {
            Image(systemName: "trash")
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .accessibilityHidden(true)
            Text(item.title)
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .lineLimit(2)
            MaatStatusBadge("Gelöscht")
            Spacer(minLength: MaatDesign.Spacing.s)
            Label(KanbanAreaFormat.duration(seconds: item.bookedSeconds), systemImage: "clock")
                .font(MaatDesign.Typography.caption.monospacedDigit())
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
        }
    }

    private func titleText(_ item: PlanItem, completed: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.xs) {
            Text(item.title)
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(completed ? .textSecondary : .textPrimary))
                .strikethrough(completed)
                .lineLimit(2)
            if item.isReadOnly {
                Image(systemName: "lock.fill")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    .help("Schreibgeschützt")
                    .accessibilityLabel("Schreibgeschützt")
            }
        }
    }
}
