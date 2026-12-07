import MaatCore
import SwiftUI

/// Einstieg «Kanban»: Bereichsfilter und Zusammenfassung oben, darunter die vier abgeleiteten
/// Spalten. Karten wechseln die Spalte erst mit dem nächsten Planungsstand; die Logik liegt in
/// `KanbanModel`.
public struct KanbanScreen: View {
    @State private var model: KanbanModel
    @State private var dropTarget: KanbanColumn?

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self._model = State(initialValue: KanbanModel(environment: environment, navigation: navigation))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(MaatDesign.Spacing.l)
            MaatSeparator()
            if let message = model.errorMessage {
                MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
                    .padding(.horizontal, MaatDesign.Spacing.l)
                    .padding(.vertical, MaatDesign.Spacing.s)
                MaatSeparator()
            }
            HStack(alignment: .top, spacing: MaatDesign.Spacing.m) {
                ForEach(KanbanColumn.allCases, id: \.self) { column in
                    columnView(column)
                }
            }
            .padding(MaatDesign.Spacing.l)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MaatDesign.Palette.color(.background))
        .task {
            await model.start()
        }
    }

    // MARK: Kopf

    private var header: some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.m) {
                Text("Kanban")
                    .font(MaatDesign.Typography.title)
                    .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                Spacer(minLength: MaatDesign.Spacing.s)
                summaryView
            }
            areaFilter
        }
    }

    @ViewBuilder
    private var summaryView: some View {
        if let summary = model.summary {
            HStack(spacing: MaatDesign.Spacing.s) {
                Text(model.selectedAreaIDs.isEmpty ? "Alle Bereiche:" : "Auswahl:")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                MaatStatusBadge(
                    summary.openTaskCount == 1 ? "1 offene Aufgabe" : "\(summary.openTaskCount) offene Aufgaben",
                    systemImage: "circle",
                    role: .textSecondary
                )
                MaatStatusBadge(
                    KanbanAreaFormat.duration(seconds: summary.bookedSeconds),
                    systemImage: "clock",
                    role: .accent
                )
            }
            .monospacedDigit()
        }
    }

    private var areaFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: MaatDesign.Spacing.s) {
                chip("Alle", isSelected: model.selectedAreaIDs.isEmpty) {
                    model.select([])
                }
                ForEach(model.areas, id: \.id) { area in
                    chip(area.name, isSelected: model.selectedAreaIDs.contains(area.id)) {
                        var selection = model.selectedAreaIDs
                        if selection.contains(area.id) {
                            selection.remove(area.id)
                        } else {
                            selection.insert(area.id)
                        }
                        model.select(selection)
                    }
                }
            }
        }
    }

    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: MaatDesign.Spacing.xs) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .accessibilityHidden(true)
                }
                Text(title)
                    .lineLimit(1)
            }
            .font(MaatDesign.Typography.caption.weight(isSelected ? .semibold : .regular))
            .foregroundStyle(MaatDesign.Palette.color(isSelected ? .accent : .textPrimary))
            .padding(.horizontal, MaatDesign.Spacing.s)
            .padding(.vertical, MaatDesign.Spacing.xs)
            .maatSurface(isSelected ? .surfaceRaised : .surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Spalten

    private func columnView(_ column: KanbanColumn) -> some View {
        let items = model.items(in: column)
        let isTarget = dropTarget == column
        return VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            MaatSectionHeader(KanbanModel.title(of: column), systemImage: Self.symbol(of: column)) {
                Text("\(items.count)")
                    .font(MaatDesign.Typography.caption.monospacedDigit())
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            .padding(.horizontal, MaatDesign.Spacing.m)
            .padding(.top, MaatDesign.Spacing.m)
            if items.isEmpty {
                Text("Keine Aufgaben")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(MaatDesign.Spacing.l)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
                        ForEach(items) { item in
                            card(item)
                        }
                    }
                    .padding(.horizontal, MaatDesign.Spacing.s)
                    .padding(.bottom, MaatDesign.Spacing.s)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: MaatDesign.Radius.medium)
                .fill(MaatDesign.Palette.color(isTarget ? .surfaceRaised : .surface))
        )
        .overlay(
            RoundedRectangle(cornerRadius: MaatDesign.Radius.medium)
                .stroke(MaatDesign.Palette.color(isTarget ? .accent : .border), lineWidth: 1)
        )
        .dropDestination(for: String.self) { tokens, _ in
            model.drop(tokens, on: column)
        } isTargeted: { targeted in
            if targeted {
                dropTarget = column
            } else if dropTarget == column {
                dropTarget = nil
            }
        }
    }

    private static func symbol(of column: KanbanColumn) -> String {
        switch column {
        case .open: return "circle"
        case .inProgress: return "play.circle"
        case .blocked: return "lock"
        case .done: return "checkmark.circle"
        }
    }

    // MARK: Karte

    @ViewBuilder
    private func card(_ item: PlanItem) -> some View {
        let base = cardContent(item)
            .padding(MaatDesign.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .maatSurface(.surfaceRaised)
            .contentShape(Rectangle())
            .onTapGesture {
                model.open(item.id)
            }
            .contextMenu {
                cardMenu(item)
            }
        if let token = model.dragToken(for: item.id) {
            base.draggable(token)
        } else {
            base
        }
    }

    private func cardContent(_ item: PlanItem) -> some View {
        let completed = model.isCompleted(item)
        let names = model.areaNames(for: item)
        return VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.s) {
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
                Text(item.title)
                    .font(MaatDesign.Typography.body.weight(.medium))
                    .foregroundStyle(MaatDesign.Palette.color(completed ? .textSecondary : .textPrimary))
                    .strikethrough(completed)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if item.isReadOnly {
                    Image(systemName: "lock.fill")
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                        .help("Schreibgeschützte Liste")
                        .accessibilityLabel("Schreibgeschützt")
                }
            }
            metaLine(item)
            if !names.isEmpty {
                Label(names.joined(separator: ", "), systemImage: "folder")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    .lineLimit(2)
            }
            if let blocker = model.blockerText(for: item) {
                Label(blocker, systemImage: "exclamationmark.lock")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.conflict))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func metaLine(_ item: PlanItem) -> some View {
        let due = item.reminder?.due
        let progress = item.progress.flatMap { $0.total > 0 ? $0 : nil }
        if due != nil || progress != nil || item.bookedSeconds > 0 {
            HStack(spacing: MaatDesign.Spacing.m) {
                if let due {
                    Label(model.format.due(due), systemImage: "calendar")
                        .foregroundStyle(
                            MaatDesign.Palette.color(model.isOverdue(item) ? .conflict : .textSecondary)
                        )
                }
                if let progress {
                    Label("\(progress.done)/\(progress.total)", systemImage: "checklist")
                        .foregroundStyle(
                            MaatDesign.Palette.color(progress.done >= progress.total ? .success : .textSecondary)
                        )
                        .help("Erledigte Unteraufgaben")
                }
                if item.bookedSeconds > 0 {
                    Label(KanbanAreaFormat.duration(seconds: item.bookedSeconds), systemImage: "clock")
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                        .help("Gebuchte Zeit")
                }
            }
            .font(MaatDesign.Typography.caption.monospacedDigit())
            .lineLimit(1)
        }
    }

    @ViewBuilder
    private func cardMenu(_ item: PlanItem) -> some View {
        if model.canBegin(item) {
            Button("Beginnen") {
                Task {
                    await model.begin(item.id)
                }
            }
        }
        if !model.isCompleted(item) {
            Button("Timer starten") {
                Task {
                    await model.startTimer(item.id)
                }
            }
        }
        Button("Öffnen") {
            model.open(item.id)
        }
        let targets = model.moveTargets(for: item)
        if !targets.isEmpty {
            Menu("Verschieben nach …") {
                ForEach(targets, id: \.self) { column in
                    Button(KanbanModel.title(of: column)) {
                        Task {
                            await model.move(item.id, to: column)
                        }
                    }
                }
            }
        }
    }
}
