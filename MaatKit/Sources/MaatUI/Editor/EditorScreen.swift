import MaatCore
import SwiftUI

/// Einstieg «Editor» als Sheet: Anlegen und Bearbeiten von Aufgaben und Terminen sowie
/// Vorschläge eines Modells oder MCP-Clients mit sichtbarer Herkunft. Die Logik liegt in
/// `EditorModel`; geschrieben bzw. bestätigt wird erst mit «Sichern» bzw. «Bestätigen».
public struct EditorScreen: View {
    @State private var model: EditorModel
    @State private var isConfirmingDelete = false
    @State private var newSubtaskTitle = ""

    public init(request: EditorRequest, environment: AppEnvironment, navigation: NavigationModel) {
        self._model = State(
            initialValue: EditorModel(request: request, environment: environment, navigation: navigation)
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            MaatSectionHeader(headerTitle, systemImage: headerImage)
                .padding(MaatDesign.Spacing.l)
            MaatSeparator()
            if model.isLoaded {
                form
            } else {
                loading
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
        .confirmationDialog(deleteQuestion, isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            if model.isSeriesInstance {
                Button("Nur diesen Termin löschen", role: .destructive) {
                    delete(span: .thisOccurrence)
                }
                Button("Diesen und alle folgenden löschen", role: .destructive) {
                    delete(span: .thisAndFuture)
                }
            } else {
                Button("Löschen", role: .destructive) {
                    delete(span: model.span)
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Der Eintrag wird auch in Apple gelöscht.")
        }
    }

    /// Mindestgrösse des Sheets im Raster der Abstände.
    private static let minWidth = MaatDesign.Spacing.xxl * 18
    private static let minHeight = MaatDesign.Spacing.xxl * 20

    // MARK: Kopf

    private var headerTitle: String {
        switch model.mode {
        case .proposal:
            return model.kind == .task ? "Vorschlag: Aufgabe" : "Vorschlag: Termin"
        case .edit:
            return model.kind == .task ? "Aufgabe bearbeiten" : "Termin bearbeiten"
        case .create:
            return model.kind == .task ? "Neue Aufgabe" : "Neuer Termin"
        }
    }

    private var headerImage: String {
        switch model.mode {
        case .proposal:
            return "tray.and.arrow.down"
        case .edit:
            return "square.and.pencil"
        case .create:
            return "plus.square"
        }
    }

    private var loading: some View {
        HStack(spacing: MaatDesign.Spacing.s) {
            ProgressView()
                .controlSize(.small)
            Text("Wird geladen …")
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Formular

    private var form: some View {
        Form {
            noticeSection
            basicsSection
            timeSection
            if model.kind == .task {
                recurrenceSection
            }
            organisationSection
            linksSection
        }
        .formStyle(.grouped)
        .disabled(model.isSaving || isFinished)
    }

    @ViewBuilder
    private var noticeSection: some View {
        let hasProposal = model.originLabel != nil
        if hasProposal || model.staleNotice != nil || model.isReadOnly || model.errorMessage != nil {
            Section {
                if let origin = model.originLabel {
                    MaatStatusBadge(origin, systemImage: "tray.and.arrow.down", role: .accent)
                    Text("Erst «Bestätigen» führt den Vorschlag aus. «Abbrechen» verwirft ihn.")
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                }
                if let stale = model.staleNotice {
                    MaatNoticeRow(stale, systemImage: "arrow.triangle.2.circlepath", role: .conflict)
                }
                if let original = model.original {
                    comparison(original)
                }
                if model.isReadOnly {
                    MaatNoticeRow(
                        "Schreibgeschützte Quelle: Titel, Zeiten und weitere Apple-Felder lassen sich in maat nicht ändern. Bereiche und Verknüpfungen bleiben bearbeitbar.",
                        systemImage: "lock",
                        role: .textSecondary
                    )
                }
                if let message = model.errorMessage {
                    MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
                }
            }
        }
    }

    /// Ursprüngliche und vorgeschlagene Werte nebeneinander.
    private func comparison(_ original: ItemValues) -> some View {
        let rows = comparisonRows(original)
        return Grid(alignment: .leading, horizontalSpacing: MaatDesign.Spacing.l, verticalSpacing: MaatDesign.Spacing.xs) {
            GridRow {
                Text("")
                Text("Bisher")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                Text("Vorschlag")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            ForEach(rows, id: \.label) { row in
                GridRow {
                    Text(row.label)
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    Text(row.before)
                        .font(MaatDesign.Typography.body)
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    Text(row.after)
                        .font(MaatDesign.Typography.body)
                        .foregroundStyle(MaatDesign.Palette.color(row.before == row.after ? .textPrimary : .accent))
                }
            }
        }
    }

    private struct ComparisonRow {
        var label: String
        var before: String
        var after: String
    }

    private func comparisonRows(_ original: ItemValues) -> [ComparisonRow] {
        var rows = [
            ComparisonRow(label: "Titel", before: original.title, after: model.title),
            ComparisonRow(
                label: model.kind == .task ? "Liste" : "Kalender",
                before: model.calendarTitle(original.calendarID),
                after: model.calendarTitle(model.targetID)
            ),
        ]
        switch model.kind {
        case .task:
            rows.append(ComparisonRow(label: "Fällig", before: dueText(original.due), after: dueText(model.due)))
        case .event:
            rows.append(ComparisonRow(label: "Beginn", before: dateText(original.start), after: dateText(model.start)))
            rows.append(ComparisonRow(label: "Ende", before: dateText(original.end), after: dateText(model.end)))
        }
        rows.append(ComparisonRow(label: "Notizen", before: original.notes ?? "–", after: model.notes.isEmpty ? "–" : model.notes))
        if model.isSeriesInstance {
            let span = spanText(model.span)
            rows.append(ComparisonRow(label: "Reichweite", before: span, after: span))
        }
        return rows
    }

    private var basicsSection: some View {
        Section("Grunddaten") {
            TextField("Titel", text: $model.title)
                .disabled(model.isReadOnly)
            targetPicker
                .disabled(model.isReadOnly)
            if model.kind == .event {
                TextField("Ort", text: $model.location)
                    .disabled(model.isReadOnly)
            } else {
                Picker("Priorität", selection: $model.priority) {
                    ForEach(priorityOptions, id: \.value) { option in
                        Text(option.title).tag(option.value)
                    }
                }
                .disabled(model.isReadOnly)
            }
            TextField("Notizen", text: $model.notes, axis: .vertical)
                .lineLimit(2...6)
                .disabled(model.isReadOnly)
            if let message = model.validationMessage {
                Text(message)
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.conflict))
            }
        }
    }

    private var targetPicker: some View {
        Picker(model.kind == .task ? "Liste" : "Kalender", selection: $model.targetID) {
            if model.offersDefaultTarget {
                Text("Vorgabe: " + model.defaultTargetTitle).tag(String?.none)
            }
            if let current = model.targetID, !model.targets.contains(where: { $0.id == current }) {
                Text(model.calendarTitle(current)).tag(Optional(current))
            }
            ForEach(model.targets) { target in
                Text(target.title + " · " + target.sourceTitle).tag(Optional(target.id))
            }
        }
    }

    private struct PriorityOption {
        var value: Int
        var title: String
    }

    private var priorityOptions: [PriorityOption] {
        var options = [
            PriorityOption(value: 0, title: "Keine"),
            PriorityOption(value: 1, title: "Hoch"),
            PriorityOption(value: 5, title: "Mittel"),
            PriorityOption(value: 9, title: "Niedrig"),
        ]
        if !options.contains(where: { $0.value == model.priority }) {
            options.append(PriorityOption(value: model.priority, title: "Stufe \(model.priority)"))
        }
        return options
    }

    @ViewBuilder
    private var timeSection: some View {
        Section("Zeit") {
            switch model.kind {
            case .task:
                taskTime
            case .event:
                eventTime
            }
        }
    }

    @ViewBuilder
    private var taskTime: some View {
        Toggle("Fälligkeit", isOn: hasDue)
            .disabled(model.isReadOnly)
        if model.due != nil {
            DatePicker("Fällig am", selection: dueDate, displayedComponents: .date)
                .disabled(model.isReadOnly)
            Toggle("Mit Uhrzeit", isOn: dueHasTime)
                .disabled(model.isReadOnly)
            if model.due?.hasTime == true {
                DatePicker("Uhrzeit", selection: dueDate, displayedComponents: .hourAndMinute)
                    .disabled(model.isReadOnly)
            }
        }
    }

    @ViewBuilder
    private var eventTime: some View {
        Toggle("Ganztägig", isOn: $model.isAllDay)
            .disabled(model.isReadOnly)
        timeRow("Beginn", value: model.start, binding: startDate, set: {
            model.start = model.startOfToday
        }, clear: {
            model.start = nil
        })
        timeRow("Ende", value: model.end, binding: endDate, set: {
            model.end = model.start ?? model.startOfToday
        }, clear: {
            model.end = nil
        })
        if model.isSeriesInstance {
            Picker("Reichweite", selection: $model.span) {
                Text("Nur dieser Termin").tag(SeriesSpan.thisOccurrence)
                Text("Dieser und folgende").tag(SeriesSpan.thisAndFuture)
            }
            .disabled(!model.isEditable(.span) || model.isReadOnly)
        }
    }

    /// Eine Zeitangabe ohne Wert zeigt keinen Zeitpunkt, nur die Schaltfläche zum Festlegen (S13).
    @ViewBuilder
    private func timeRow(
        _ label: String,
        value: Date?,
        binding: Binding<Date>,
        set: @escaping () -> Void,
        clear: @escaping () -> Void
    ) -> some View {
        if value != nil {
            HStack {
                DatePicker(
                    label,
                    selection: binding,
                    displayedComponents: model.isAllDay ? [.date] : [.date, .hourAndMinute]
                )
                Button {
                    clear()
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .help(label + " entfernen")
            }
            .disabled(model.isReadOnly)
        } else {
            LabeledContent(label) {
                Button(label + " festlegen") {
                    set()
                }
            }
            .disabled(model.isReadOnly)
        }
    }

    private var recurrenceSection: some View {
        Section("Wiederholung") {
            Picker("Wiederholung", selection: $model.recurrence.mode) {
                Text("Keine").tag(RecurrenceChoice.Mode.none)
                Text("Nach Kalender").tag(RecurrenceChoice.Mode.calendar)
                Text("Ab Erledigung").tag(RecurrenceChoice.Mode.afterCompletion)
            }
            if model.recurrence.mode != .none {
                Picker("Häufigkeit", selection: $model.recurrence.frequency) {
                    Text("Täglich").tag(RecurrenceRule.Frequency.daily)
                    Text("Wöchentlich").tag(RecurrenceRule.Frequency.weekly)
                    Text("Monatlich").tag(RecurrenceRule.Frequency.monthly)
                    Text("Jährlich").tag(RecurrenceRule.Frequency.yearly)
                }
                Stepper(intervalText, value: $model.recurrence.interval, in: 1...365)
                if model.due == nil {
                    Text("Die erste Fälligkeit gibt den Ausgangspunkt vor.")
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                }
            }
        }
        .disabled(model.isReadOnly || !model.isEditable(.recurrence))
    }

    private var intervalText: String {
        let count = model.recurrence.interval
        let unit: String
        switch model.recurrence.frequency {
        case .daily:
            unit = count == 1 ? "Tag" : "Tage"
        case .weekly:
            unit = count == 1 ? "Woche" : "Wochen"
        case .monthly:
            unit = count == 1 ? "Monat" : "Monate"
        case .yearly:
            unit = count == 1 ? "Jahr" : "Jahre"
        }
        return count == 1 ? "Jede(n) " + unit : "Alle \(count) " + unit
    }

    private var organisationSection: some View {
        Section("Organisation") {
            if model.areas.isEmpty {
                Text("Noch keine Bereiche angelegt.")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            ForEach(model.areas, id: \.id) { area in
                Toggle(area.name, isOn: areaBinding(area.id))
            }
            .disabled(!model.isEditable(.areas))
            if model.kind == .task {
                Toggle("Vormerken für einen Tag", isOn: hasEarmark)
                    .disabled(!model.isEditable(.earmark))
                if model.earmark != nil {
                    DatePicker("Vorgemerkt am", selection: earmarkDate, displayedComponents: .date)
                        .disabled(!model.isEditable(.earmark))
                }
                Toggle("Schätzung", isOn: hasEstimate)
                    .disabled(!model.isEditable(.estimate))
                if let minutes = model.estimateMinutes {
                    Stepper("\(minutes) Minuten", value: estimateValue, in: 0...6000, step: 5)
                        .disabled(!model.isEditable(.estimate))
                }
            } else {
                Toggle("Arbeitsblock", isOn: $model.isWorkBlock)
                    .disabled(!model.isEditable(.workBlock))
            }
            Toggle("Ist eine Abgabefrist", isOn: $model.isDeadline)
                .disabled(!model.isEditable(.deadlineFlag))
        }
    }

    @ViewBuilder
    private var linksSection: some View {
        Section("Verknüpfungen") {
            switch model.kind {
            case .task:
                taskLinks
            case .event:
                itemList(
                    "Checkliste",
                    items: model.checklist,
                    candidates: model.taskCandidates,
                    editable: model.isEditable(.checklist),
                    add: { model.checklist.append($0) },
                    remove: { id in model.checklist.removeAll { $0 == id } }
                )
            }
        }
    }

    @ViewBuilder
    private var taskLinks: some View {
        if model.isEditable(.subtasks) {
            LabeledContent("Unteraufgaben") {
                VStack(alignment: .trailing, spacing: MaatDesign.Spacing.xs) {
                    ForEach(model.subtasks) { item in
                        Label(item.title, systemImage: item.reminder?.isCompleted == true ? "checkmark.circle" : "circle")
                    }
                    HStack {
                        TextField("Neue Unteraufgabe", text: $newSubtaskTitle)
                        Button("Hinzufügen") {
                            let text = newSubtaskTitle
                            Task {
                                await model.addSubtask(title: text)
                                if model.errorMessage == nil {
                                    newSubtaskTitle = ""
                                }
                            }
                        }
                        .disabled(newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
        Picker("Elternaufgabe", selection: $model.parent) {
            Text("Keine").tag(PlanItemID?.none)
            if let parent = model.parent, !model.taskCandidates.contains(where: { $0.id == parent }) {
                Text(model.itemTitle(parent)).tag(Optional(parent))
            }
            ForEach(model.taskCandidates) { item in
                Text(item.title).tag(Optional(item.id))
            }
        }
        .disabled(!model.isEditable(.parent))
        Picker("Frist", selection: $model.deadline) {
            Text("Keine").tag(PlanItemID?.none)
            if let deadline = model.deadline, !model.deadlineCandidates.contains(where: { $0.id == deadline }) {
                Text(model.itemTitle(deadline)).tag(Optional(deadline))
            }
            ForEach(model.deadlineCandidates) { item in
                Text(deadlineLabel(item)).tag(Optional(item.id))
            }
        }
        .disabled(!model.isEditable(.deadline))
        itemList(
            "Voraussetzungen",
            items: model.prerequisites,
            candidates: model.taskCandidates,
            editable: model.isEditable(.prerequisites),
            add: { model.prerequisites.append($0) },
            remove: { id in model.prerequisites.removeAll { $0 == id } }
        )
    }

    private func itemList(
        _ label: String,
        items: [PlanItemID],
        candidates: [PlanItem],
        editable: Bool,
        add: @escaping (PlanItemID) -> Void,
        remove: @escaping (PlanItemID) -> Void
    ) -> some View {
        LabeledContent(label) {
            VStack(alignment: .trailing, spacing: MaatDesign.Spacing.xs) {
                ForEach(items, id: \.self) { id in
                    HStack {
                        Text(model.itemTitle(id))
                        Button {
                            remove(id)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Entfernen")
                    }
                }
                let open = candidates.filter { !items.contains($0.id) }
                Menu("Hinzufügen") {
                    ForEach(open) { item in
                        Button(item.title) {
                            add(item.id)
                        }
                    }
                }
                .fixedSize()
                .disabled(open.isEmpty)
            }
        }
        .disabled(!editable)
    }

    // MARK: Fuss

    private var footer: some View {
        HStack(spacing: MaatDesign.Spacing.m) {
            if model.canDelete {
                Button("Löschen", role: .destructive) {
                    isConfirmingDelete = true
                }
                .disabled(model.isSaving)
            }
            if model.isSaving {
                ProgressView()
                    .controlSize(.small)
            }
            Spacer()
            Button(isFinished ? "Schliessen" : "Abbrechen") {
                Task {
                    await model.cancel()
                }
            }
            .keyboardShortcut(.cancelAction)
            .disabled(model.isSaving)
            if !isFinished {
                Button(primaryTitle) {
                    Task {
                        _ = await model.save()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canSave || model.isSaving)
            }
        }
    }

    private var isFinished: Bool {
        model.isFinished
    }

    private var primaryTitle: String {
        if case .proposal = model.mode {
            return "Bestätigen"
        }
        return "Sichern"
    }

    private var deleteQuestion: String {
        model.kind == .task ? "Aufgabe löschen?" : "Termin löschen?"
    }

    private func delete(span: SeriesSpan) {
        model.span = span
        Task {
            _ = await model.delete()
        }
    }

    // MARK: Bindungen

    private var hasDue: Binding<Bool> {
        Binding(
            get: { model.due != nil },
            set: { isOn in
                model.due = isOn ? DueDate(date: model.startOfToday, hasTime: false) : nil
            }
        )
    }

    private var dueDate: Binding<Date> {
        Binding(
            get: { model.due?.date ?? model.startOfToday },
            set: { date in
                model.due = DueDate(date: date, hasTime: model.due?.hasTime ?? false)
            }
        )
    }

    private var dueHasTime: Binding<Bool> {
        Binding(
            get: { model.due?.hasTime ?? false },
            set: { hasTime in
                guard let due = model.due else {
                    return
                }
                let date = hasTime ? due.date : model.calendar.startOfDay(for: due.date)
                model.due = DueDate(date: date, hasTime: hasTime)
            }
        )
    }

    private var startDate: Binding<Date> {
        Binding(
            get: { model.start ?? model.startOfToday },
            set: { model.start = $0 }
        )
    }

    private var endDate: Binding<Date> {
        Binding(
            get: { model.end ?? model.start ?? model.startOfToday },
            set: { model.end = $0 }
        )
    }

    private var hasEarmark: Binding<Bool> {
        Binding(
            get: { model.earmark != nil },
            set: { isOn in
                model.earmark = isOn ? DayKey(model.startOfToday, calendar: model.calendar) : nil
            }
        )
    }

    private var earmarkDate: Binding<Date> {
        Binding(
            get: { model.earmark?.start(in: model.calendar) ?? model.startOfToday },
            set: { model.earmark = DayKey($0, calendar: model.calendar) }
        )
    }

    private var hasEstimate: Binding<Bool> {
        Binding(
            get: { model.estimateMinutes != nil },
            set: { model.estimateMinutes = $0 ? 0 : nil }
        )
    }

    private var estimateValue: Binding<Int> {
        Binding(
            get: { model.estimateMinutes ?? 0 },
            set: { model.estimateMinutes = $0 }
        )
    }

    private func areaBinding(_ id: MaatID) -> Binding<Bool> {
        Binding(
            get: { model.areaIDs.contains(id) },
            set: { isOn in
                if isOn {
                    model.areaIDs.insert(id)
                } else {
                    model.areaIDs.remove(id)
                }
            }
        )
    }

    // MARK: Texte

    private func dateText(_ date: Date?) -> String {
        guard let date else {
            return "–"
        }
        return date.formatted(date: .abbreviated, time: model.isAllDay ? .omitted : .shortened)
    }

    private func dueText(_ due: DueDate?) -> String {
        guard let due else {
            return "–"
        }
        return due.date.formatted(date: .abbreviated, time: due.hasTime ? .shortened : .omitted)
    }

    private func spanText(_ span: SeriesSpan) -> String {
        switch span {
        case .thisOccurrence:
            return "Nur dieser Termin"
        case .thisAndFuture:
            return "Dieser und folgende"
        }
    }

    private func deadlineLabel(_ item: PlanItem) -> String {
        if let event = item.event {
            return item.title + " · " + event.start.formatted(date: .abbreviated, time: .omitted)
        }
        if let due = item.reminder?.due {
            return item.title + " · " + dueText(due)
        }
        return item.title
    }
}
