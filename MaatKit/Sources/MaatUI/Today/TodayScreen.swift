import MaatCore
import SwiftUI

/// Einstieg «Heute»: Kopf mit Datum und Blättern, «Jetzt» und «Als Nächstes», Zeitachse der
/// Termine und Arbeitsblöcke, ganztägige Einträge und die Listen «Fällig», «Vorgemerkt» und
/// «Überfällig». Die Logik liegt in `TodayModel`.
public struct TodayScreen: View {
    private let navigation: NavigationModel
    @State private var model: TodayModel

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.navigation = navigation
        self._model = State(initialValue: TodayModel(environment: environment, navigation: navigation))
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, MaatDesign.Spacing.l)
                .padding(.vertical, MaatDesign.Spacing.m)
            MaatSeparator()
            notices
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if model.showsOverdue {
                        nowAndNext
                            .padding(MaatDesign.Spacing.l)
                        MaatSeparator()
                    }
                    if !model.plan.allDay.isEmpty {
                        allDayStrip
                        MaatSeparator()
                    }
                    timeline
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                MaatSeparator(.vertical)
                taskLists
                    .frame(width: Self.listWidth)
                    .frame(maxHeight: .infinity)
            }
        }
        .background(MaatDesign.Palette.color(.background))
        .task {
            await model.start()
        }
        .task(id: navigation.focusDay) {
            await model.ensureWindow()
        }
        .task {
            await followClock()
        }
    }

    private static let listWidth = MaatDesign.Spacing.xxl * 10

    // MARK: Kopf

    private var header: some View {
        HStack(alignment: .center, spacing: MaatDesign.Spacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.s) {
                Text(PlanText.dayTitle(model.day, calendar: model.calendar))
                    .font(MaatDesign.Typography.title)
                    .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                    .lineLimit(1)
                if model.showsOverdue {
                    MaatStatusBadge("Heute", role: .accent)
                }
            }
            Spacer(minLength: MaatDesign.Spacing.s)
            HStack(spacing: MaatDesign.Spacing.xs) {
                Button {
                    navigation.shiftDay(by: -1, calendar: model.calendar)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .help("Vorheriger Tag")
                .accessibilityLabel("Vorheriger Tag")
                Button("Heute") {
                    navigation.goToToday(model.today)
                }
                .help("Zum heutigen Tag")
                Button {
                    navigation.shiftDay(by: 1, calendar: model.calendar)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .help("Nächster Tag")
                .accessibilityLabel("Nächster Tag")
            }
            Button("Neuer Termin", systemImage: "calendar.badge.plus") {
                model.newEvent(start: nil, minutes: nil)
            }
            .help("Neuer Termin; Zeit im Editor wählen oder in der Zeitachse ziehen")
            Button("Neue Aufgabe", systemImage: "plus") {
                model.newTask()
            }
        }
    }

    // MARK: Hinweise

    @ViewBuilder
    private var notices: some View {
        let missing = AppleEntity.allCases.filter { entity in
            guard let state = model.access[entity] else {
                return false
            }
            return state != .fullAccess
        }
        if model.errorMessage != nil || !missing.isEmpty {
            VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
                if let message = model.errorMessage {
                    MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
                }
                ForEach(missing, id: \.self) { entity in
                    MaatNoticeRow(accessText(entity), systemImage: "lock.shield", role: .conflict) {
                        Button("Zugriff anfragen") {
                            Task {
                                await model.requestAccess(entity)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, MaatDesign.Spacing.l)
            .padding(.vertical, MaatDesign.Spacing.s)
            MaatSeparator()
        }
    }

    private func accessText(_ entity: AppleEntity) -> String {
        let state = model.access[entity].map(MaatText.accessState) ?? ""
        return "Kein Vollzugriff auf " + MaatText.entityName(entity) + " (" + state + "). "
            + "Ohne Zugriff bleiben diese Einträge hier leer."
    }

    // MARK: Jetzt und Als Nächstes

    private var nowAndNext: some View {
        HStack(alignment: .top, spacing: MaatDesign.Spacing.m) {
            nowCard(
                label: "Jetzt",
                systemImage: "play.circle",
                item: model.current,
                detail: model.current.map { "bis " + endText($0) },
                empty: "Gerade läuft kein Termin.",
                role: .accent
            )
            nowCard(
                label: "Als Nächstes",
                systemImage: "arrow.forward.circle",
                item: model.next,
                detail: model.next.map(nextDetail),
                empty: "Heute folgt kein weiterer Termin.",
                role: .textSecondary
            )
        }
    }

    private func nowCard(
        label: String,
        systemImage: String,
        item: PlanItem?,
        detail: String?,
        empty: String,
        role: MaatDesign.Role
    ) -> some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs) {
            HStack(spacing: MaatDesign.Spacing.xs) {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
                Text(label)
            }
            .font(MaatDesign.Typography.caption.weight(.semibold))
            .foregroundStyle(MaatDesign.Palette.color(item == nil ? .textSecondary : role))
            if let item {
                HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.xs) {
                    ItemMarkIcons(item: item)
                    Text(PlanText.title(item))
                        .font(MaatDesign.Typography.heading)
                        .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                        .lineLimit(2)
                }
                HStack(spacing: MaatDesign.Spacing.s) {
                    if let detail {
                        Text(detail)
                            .font(MaatDesign.Typography.body.monospacedDigit())
                            .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    }
                    ItemProgressLabel(item: item)
                }
            } else {
                Text(empty)
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
        }
        .padding(MaatDesign.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .maatSurface(.surface)
        .overlay(
            RoundedRectangle(cornerRadius: MaatDesign.Radius.medium)
                .stroke(
                    MaatDesign.Palette.color(item == nil ? .border : role),
                    lineWidth: item == nil ? AxisMetrics.hairline : AxisMetrics.emphasis
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if let item {
                model.open(item.id)
            }
        }
        .contextMenu {
            if let item {
                Button("Öffnen") {
                    model.open(item.id)
                }
                if item.isWorkBlock {
                    Button("Timer starten") {
                        startTimer(item.id)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func endText(_ item: PlanItem) -> String {
        guard let span = PlanDisplay.timedSpan(of: item) else {
            return ""
        }
        return PlanText.time(span.end, calendar: model.calendar)
    }

    private func nextDetail(_ item: PlanItem) -> String {
        guard let span = PlanDisplay.timedSpan(of: item) else {
            return ""
        }
        let text = "ab " + PlanText.time(span.start, calendar: model.calendar)
        let seconds = span.start.timeIntervalSince(model.now)
        guard seconds.isFinite, seconds > 0, seconds < 24 * 3600 else {
            return text
        }
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 60 {
            return text + ", in " + String(minutes) + " Min."
        }
        let rest = minutes % 60
        return text + ", in " + String(minutes / 60) + " Std." + (rest == 0 ? "" : " " + String(rest) + " Min.")
    }

    // MARK: Ganztägig

    private var allDayStrip: some View {
        HStack(alignment: .center, spacing: MaatDesign.Spacing.s) {
            Text("Ganztägig")
                .font(MaatDesign.Typography.caption.weight(.semibold))
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            ScrollView(.horizontal) {
                HStack(spacing: MaatDesign.Spacing.s) {
                    ForEach(model.plan.allDay) { item in
                        PlanChip(item: item, isOverlapping: false) {
                            model.open(item.id)
                        }
                    }
                }
                .padding(.vertical, MaatDesign.Spacing.xs)
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, MaatDesign.Spacing.l)
        .padding(.vertical, MaatDesign.Spacing.s)
    }

    // MARK: Zeitachse

    private var timeline: some View {
        let range = PlanDisplay.axisRange([(model.day, model.plan.timed)], calendar: model.calendar)
        return VStack(alignment: .leading, spacing: 0) {
            if model.plan.timed.isEmpty {
                Text("Keine Termine an diesem Tag. In der Zeitachse ziehen, um einen Termin anzulegen.")
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    .padding(.horizontal, MaatDesign.Spacing.l)
                    .padding(.top, MaatDesign.Spacing.s)
            }
            GeometryReader { proxy in
                ScrollViewReader { reader in
                    ScrollView(.vertical) {
                        HStack(alignment: .top, spacing: 0) {
                            AxisHourLabels(range: range)
                            AxisDayColumn(
                                day: model.day,
                                items: model.plan.timed,
                                range: range,
                                width: max(0, proxy.size.width - AxisMetrics.labelWidth - MaatDesign.Spacing.l),
                                calendar: model.calendar,
                                now: model.now,
                                running: Set([model.current?.id].compactMap { $0 }),
                                overlapping: model.overlapping,
                                compact: false,
                                dayStep: nil,
                                actions: axisActions
                            )
                        }
                        .padding(.vertical, MaatDesign.Spacing.m)
                    }
                    .onAppear {
                        reader.scrollTo(scrollTarget(range), anchor: .top)
                    }
                    .onChange(of: model.day) {
                        reader.scrollTo(scrollTarget(range), anchor: .top)
                    }
                }
            }
        }
    }

    private var axisActions: AxisActions {
        AxisActions(
            open: { id in model.open(id) },
            move: { id, start in model.requestMove(id, toStart: start) },
            create: { start, minutes in model.newEvent(start: start, minutes: minutes) },
            startTimer: { id in startTimer(id) }
        )
    }

    /// Heute: eine Stunde vor jetzt; sonst eine Stunde vor dem ersten Termin, ohne Termin 08:00.
    private func scrollTarget(_ range: ClosedRange<Int>) -> Int {
        let calendar = model.calendar
        if model.showsOverdue {
            return AxisHourLabels.scrollTarget(
                for: PlanDisplay.wallMinute(model.now, on: model.day, calendar: calendar),
                in: range
            )
        }
        if let first = model.plan.timed.first, let span = PlanDisplay.timedSpan(of: first) {
            return AxisHourLabels.scrollTarget(
                for: PlanDisplay.wallMinute(span.start, on: model.day, calendar: calendar),
                in: range
            )
        }
        return AxisHourLabels.scrollTarget(for: 9 * 60, in: range)
    }

    // MARK: Aufgaben

    private var taskLists: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
                taskSection("Fällig", systemImage: "calendar.badge.clock", items: model.plan.due, empty: "Nichts fällig.")
                taskSection("Vorgemerkt", systemImage: "pin", items: model.plan.earmarked, empty: "Nichts vorgemerkt.")
                if model.showsOverdue {
                    taskSection(
                        "Überfällig",
                        systemImage: "exclamationmark.circle",
                        items: model.plan.overdue,
                        empty: "Nichts überfällig."
                    )
                }
            }
            .padding(MaatDesign.Spacing.l)
        }
    }

    @ViewBuilder
    private func taskSection(_ title: String, systemImage: String, items: [PlanItem], empty: String) -> some View {
        MaatSectionHeader(title, systemImage: systemImage) {
            Text(String(items.count))
                .font(MaatDesign.Typography.caption.monospacedDigit())
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
        .padding(.top, MaatDesign.Spacing.s)
        if items.isEmpty {
            Text(empty)
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        } else {
            ForEach(items) { item in
                PlanTaskRow(
                    item: item,
                    dueText: PlanText.due(item, on: model.day, calendar: model.calendar),
                    onToggle: {
                        Task {
                            await model.toggleCompleted(item.id)
                        }
                    },
                    onOpen: { model.open(item.id) },
                    onStartTimer: { startTimer(item.id) }
                )
            }
        }
    }

    // MARK: Hilfen

    private func startTimer(_ id: PlanItemID) {
        Task {
            await model.startTimer(id)
        }
    }

    /// Hält «Jetzt», «Als Nächstes» und die Jetzt-Linie aktuell, solange die Ansicht sichtbar ist.
    private func followClock() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else {
                return
            }
            model.refreshNow()
        }
    }
}

/// Zeile einer Aufgabe mit Abhaken. Der Haken zeigt den Stand aus Apple, nie einen erhofften.
struct PlanTaskRow: View {
    let item: PlanItem
    let dueText: String?
    let onToggle: () -> Void
    let onOpen: () -> Void
    let onStartTimer: () -> Void

    private var isCompleted: Bool {
        item.reminder?.isCompleted ?? false
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.s) {
            Button(action: onToggle) {
                Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(MaatDesign.Palette.color(isCompleted ? .success : .textSecondary))
            }
            .buttonStyle(.plain)
            .help(isCompleted ? "Wieder öffnen" : "Abhaken")
            .accessibilityLabel(isCompleted ? "Wieder öffnen" : "Abhaken")
            VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs) {
                Text(PlanText.title(item))
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(isCompleted ? .textSecondary : .textPrimary))
                    .strikethrough(isCompleted)
                    .lineLimit(3)
                meta
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, MaatDesign.Spacing.xs)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .contextMenu {
            Button("Öffnen", action: onOpen)
            Button(isCompleted ? "Wieder öffnen" : "Abhaken", action: onToggle)
            Button("Timer starten", action: onStartTimer)
        }
    }

    @ViewBuilder
    private var meta: some View {
        let marks = ItemMark.marks(for: item)
        let prominent = marks.filter(\.isProminent)
        let quiet = marks.filter { !$0.isProminent }
        if dueText != nil || !marks.isEmpty || item.progress != nil {
            HStack(spacing: MaatDesign.Spacing.s) {
                if let dueText {
                    Text(dueText)
                        .font(MaatDesign.Typography.caption.monospacedDigit())
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                        .lineLimit(1)
                }
                ForEach(quiet) { mark in
                    Image(systemName: mark.symbol)
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(mark.role))
                        .help(mark.text)
                        .accessibilityLabel(mark.text)
                }
                ItemProgressLabel(item: item)
                ForEach(prominent) { mark in
                    MaatStatusBadge(mark.text, systemImage: mark.symbol, role: mark.role)
                }
            }
        }
    }
}

/// Kompakter Eintrag ohne Zeitachse, z. B. ganztägig oder als Frist.
struct PlanChip: View {
    let item: PlanItem
    let isOverlapping: Bool
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: MaatDesign.Spacing.xs) {
            ItemMarkIcons(item: item)
            Text(PlanText.title(item))
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                .lineLimit(1)
        }
        .padding(.horizontal, MaatDesign.Spacing.s)
        .padding(.vertical, MaatDesign.Spacing.xs / 2)
        .background(
            RoundedRectangle(cornerRadius: MaatDesign.Radius.small)
                .fill(MaatDesign.Palette.color(.surfaceRaised))
        )
        .overlay(
            RoundedRectangle(cornerRadius: MaatDesign.Radius.small)
                .stroke(MaatDesign.Palette.color(isOverlapping ? .conflict : .border), lineWidth: AxisMetrics.hairline)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .help(ItemMark.summary(item))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
