import MaatCore
import SwiftUI

/// Masse der Zeitachse, abgeleitet aus dem Raster der Abstände.
enum AxisMetrics {
    static let hourHeight: CGFloat = MaatDesign.Spacing.xxl * 2
    static let minuteHeight: CGFloat = hourHeight / 60
    static let labelWidth: CGFloat = MaatDesign.Spacing.xxl + MaatDesign.Spacing.l
    static let hairline: CGFloat = MaatDesign.Spacing.xs / 4
    static let emphasis: CGFloat = MaatDesign.Spacing.xs / 2
    static let laneGap: CGFloat = MaatDesign.Spacing.xs / 2
    static let dragThreshold: CGFloat = MaatDesign.Spacing.xs
    static let popoverWidth: CGFloat = MaatDesign.Spacing.xxl * 9

    static func height(minutes: Int) -> CGFloat {
        CGFloat(minutes) * minuteHeight
    }

    /// Volle Stunden des Bereichs, z. B. 360, 420, … (ohne das Ende).
    static func hours(_ range: ClosedRange<Int>) -> [Int] {
        Array(stride(from: range.lowerBound, to: range.upperBound, by: 60))
    }
}

/// Kennzeichen eines Eintrags mit Symbol, Text und Farbrolle.
struct ItemMark: Identifiable {
    var symbol: String
    var text: String
    var role: MaatDesign.Role
    /// Zustände, die gut sichtbar gekennzeichnet sein müssen (schreibgeschützt, mehrdeutig, …).
    var isProminent: Bool

    var id: String { symbol }

    static func marks(for item: PlanItem) -> [ItemMark] {
        var marks: [ItemMark] = []
        if item.isWorkBlock {
            marks.append(ItemMark(symbol: "hammer", text: "Arbeitsblock", role: .accent, isProminent: false))
        }
        if item.isDeadline {
            marks.append(ItemMark(symbol: "flag", text: "Frist", role: .conflict, isProminent: false))
        }
        if item.event?.recurrence != nil || item.reminder?.recurrence != nil || item.series != nil {
            marks.append(ItemMark(symbol: "repeat", text: "Serie", role: .textSecondary, isProminent: false))
        }
        switch item.linkState {
        case .linked:
            break
        case .ambiguous:
            marks.append(ItemMark(symbol: "questionmark.diamond", text: "Mehrdeutig", role: .conflict, isProminent: true))
        case .unavailable:
            marks.append(ItemMark(symbol: "exclamationmark.triangle", text: "Unzugänglich", role: .conflict, isProminent: true))
        case .deleted:
            marks.append(ItemMark(symbol: "trash", text: "Gelöscht", role: .conflict, isProminent: true))
        }
        if item.isReadOnly {
            marks.append(ItemMark(symbol: "lock", text: "Schreibgeschützt", role: .textSecondary, isProminent: true))
        }
        return marks
    }

    /// Fortschritt der Checkliste, z. B. «2/5».
    static func progressText(_ item: PlanItem) -> String? {
        guard let progress = item.progress, progress.total > 0 else {
            return nil
        }
        return String(progress.done) + "/" + String(progress.total)
    }

    /// Text für Tooltips und Bedienungshilfen.
    static func summary(_ item: PlanItem, extra: [String] = []) -> String {
        var parts = [PlanText.title(item)] + extra
        parts += marks(for: item).map(\.text)
        if let progress = progressText(item) {
            parts.append("Checkliste " + progress)
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Symbole der Kennzeichen in einer Zeile.
struct ItemMarkIcons: View {
    let item: PlanItem

    var body: some View {
        let marks = ItemMark.marks(for: item)
        if !marks.isEmpty {
            HStack(spacing: MaatDesign.Spacing.xs) {
                ForEach(marks) { mark in
                    Image(systemName: mark.symbol)
                        .foregroundStyle(MaatDesign.Palette.color(mark.role))
                        .help(mark.text)
                        .accessibilityLabel(mark.text)
                }
            }
            .font(MaatDesign.Typography.caption)
        }
    }
}

/// Fortschritt einer Checkliste mit Symbol.
struct ItemProgressLabel: View {
    let item: PlanItem

    var body: some View {
        if let text = ItemMark.progressText(item) {
            let isComplete = (item.progress.map { $0.done >= $0.total }) ?? false
            HStack(spacing: MaatDesign.Spacing.xs) {
                Image(systemName: "checklist")
                    .accessibilityHidden(true)
                Text(text)
                    .monospacedDigit()
            }
            .font(MaatDesign.Typography.caption)
            .foregroundStyle(MaatDesign.Palette.color(isComplete ? .success : .textSecondary))
            .accessibilityLabel("Checkliste " + text)
        }
    }
}

/// Spalte mit den Stundenbeschriftungen; jede Stunde trägt ihre Minute als ID zum Scrollen.
struct AxisHourLabels: View {
    let range: ClosedRange<Int>

    var body: some View {
        VStack(spacing: 0) {
            ForEach(AxisMetrics.hours(range), id: \.self) { minute in
                Text(PlanText.minuteLabel(minute))
                    .font(MaatDesign.Typography.caption.monospacedDigit())
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    .padding(.trailing, MaatDesign.Spacing.s)
                    .frame(width: AxisMetrics.labelWidth, height: AxisMetrics.hourHeight, alignment: .topTrailing)
                    .id(minute)
            }
        }
        .accessibilityHidden(true)
    }

    /// Stunde, zu der die Achse beim Öffnen scrollt: eine Stunde vor `minute`, im Bereich.
    static func scrollTarget(for minute: Int, in range: ClosedRange<Int>) -> Int {
        let hour = (max(minute - 60, range.lowerBound) / 60) * 60
        let hours = AxisMetrics.hours(range)
        return hours.last { $0 <= hour } ?? range.lowerBound
    }
}

/// Handlungen einer Tagesspalte.
struct AxisActions {
    var open: @MainActor (PlanItemID) -> Void
    var move: @MainActor (PlanItemID, Date) -> Void
    var create: @MainActor (Date, Int) -> Void
    /// `nil`: die Ansicht bietet keinen Timerstart an.
    var startTimer: (@MainActor (PlanItemID) -> Void)?
}

/// Ein Tag in der Zeitachse: Stundenraster, Einträge nach Dauer, Ziehen eines Blocks zum
/// Verschieben (nur Umplanungsanfrage) und Ziehen im freien Bereich für einen neuen Termin.
struct AxisDayColumn: View {
    let day: DayKey
    let items: [PlanItem]
    let range: ClosedRange<Int>
    let width: CGFloat
    let calendar: Calendar
    let now: Date
    let running: Set<PlanItemID>
    let overlapping: Set<PlanItemID>
    let compact: Bool
    /// Breite einer Tagesspalte, wenn ein Block auch auf andere Tage gezogen werden darf.
    let dayStep: CGFloat?
    let actions: AxisActions

    @State private var drag: BlockDrag?
    @State private var selection: Selection?
    @State private var moveDraft: MoveDraft?

    private var totalHeight: CGFloat {
        AxisMetrics.height(minutes: range.upperBound - range.lowerBound)
    }

    var body: some View {
        let slots = PlanDisplay.slots(items, on: day, calendar: calendar)
        ZStack(alignment: .topLeading) {
            grid
            creationLayer
            ForEach(slots) { slot in
                block(slot)
            }
            nowLine
            selectionPreview
        }
        .frame(width: max(0, width), height: totalHeight, alignment: .topLeading)
    }

    // MARK: Raster und Jetzt-Linie

    private var grid: some View {
        VStack(spacing: 0) {
            ForEach(AxisMetrics.hours(range), id: \.self) { _ in
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(MaatDesign.Palette.color(.border))
                        .frame(height: AxisMetrics.hairline)
                    Spacer(minLength: 0)
                }
                .frame(height: AxisMetrics.hourHeight)
            }
        }
        .frame(width: max(0, width), alignment: .topLeading)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var nowLine: some View {
        if DayKey(now, calendar: calendar) == day {
            let minute = PlanDisplay.wallMinute(now, on: day, calendar: calendar)
            if range.contains(minute) {
                Rectangle()
                    .fill(MaatDesign.Palette.color(.accent))
                    .frame(width: max(0, width), height: AxisMetrics.emphasis)
                    .offset(y: AxisMetrics.height(minutes: minute - range.lowerBound))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: Neuer Termin durch Ziehen im freien Bereich

    private var creationLayer: some View {
        Color.clear
            .contentShape(Rectangle())
            .frame(width: max(0, width), height: totalHeight)
            .gesture(
                DragGesture(minimumDistance: AxisMetrics.dragThreshold, coordinateSpace: .local)
                    .onChanged { value in
                        selection = Selection(from: value.startLocation.y, to: value.location.y)
                    }
                    .onEnded { value in
                        selection = nil
                        create(from: value.startLocation.y, to: value.location.y)
                    }
            )
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var selectionPreview: some View {
        if let selection {
            let top = min(max(0, min(selection.from, selection.to)), totalHeight)
            let bottom = min(max(0, max(selection.from, selection.to)), totalHeight)
            RoundedRectangle(cornerRadius: MaatDesign.Radius.small)
                .fill(MaatDesign.Palette.color(.surfaceRaised))
                .overlay(
                    RoundedRectangle(cornerRadius: MaatDesign.Radius.small)
                        .stroke(MaatDesign.Palette.color(.accent), lineWidth: AxisMetrics.emphasis)
                )
                .frame(width: max(0, width - AxisMetrics.laneGap * 2), height: max(AxisMetrics.hairline, bottom - top))
                .offset(x: AxisMetrics.laneGap, y: top)
                .allowsHitTesting(false)
        }
    }

    private func create(from startY: CGFloat, to endY: CGFloat) {
        guard startY.isFinite, endY.isFinite else {
            return
        }
        let top = min(max(0, min(startY, endY)), totalHeight)
        let bottom = min(max(0, max(startY, endY)), totalHeight)
        let step = PlanDisplay.snapMinutes
        let rawStart = range.lowerBound + Int(top / AxisMetrics.minuteHeight)
        let rawEnd = range.lowerBound + Int((bottom / AxisMetrics.minuteHeight).rounded(.up))
        let startMinute = min(max(PlanDisplay.snapDown(rawStart), range.lowerBound), range.upperBound - step)
        let endMinute = min(PlanDisplay.snapUp(rawEnd), range.upperBound)
        let minutes = max(step, endMinute - startMinute)
        let start = PlanDisplay.date(atWallMinute: startMinute, on: day, calendar: calendar)
        actions.create(start, minutes)
    }

    // MARK: Einträge

    private func block(_ slot: PlanDisplay.Slot) -> some View {
        let laneCount = CGFloat(max(slot.laneCount, 1))
        let laneWidth = max(0, width / laneCount)
        let duration = max(slot.endMinute - slot.startMinute, PlanDisplay.minimumDisplayMinutes)
        let height = AxisMetrics.height(minutes: duration)
        let top = AxisMetrics.height(minutes: slot.startMinute - range.lowerBound)
        let y = min(max(0, top), max(0, totalHeight - height))
        let x = laneWidth * CGFloat(slot.lane) + AxisMetrics.laneGap
        let translation = drag?.id == slot.id ? (drag?.translation ?? .zero) : .zero
        let dragX = dayStep == nil ? 0 : translation.width
        let item = slot.item
        let timeText = PlanText.timeRange(item, on: day, calendar: calendar)

        return AxisEntryBlock(
            item: item,
            timeText: timeText,
            isRunning: running.contains(item.id),
            isOverlapping: overlapping.contains(item.id),
            compact: compact
        )
        .frame(width: max(0, laneWidth - AxisMetrics.laneGap * 2), height: height)
        .contentShape(Rectangle())
        .onTapGesture {
            actions.open(item.id)
        }
        .gesture(moveGesture(for: item))
        .contextMenu {
            Button("Öffnen") {
                actions.open(item.id)
            }
            if item.isWorkBlock, let startTimer = actions.startTimer {
                Button("Timer starten") {
                    startTimer(item.id)
                }
            }
            if let span = PlanDisplay.timedSpan(of: item) {
                Button("Verschieben …") {
                    moveDraft = MoveDraft(id: item.id, start: span.start)
                }
            }
        }
        .popover(isPresented: popoverBinding(for: item.id), arrowEdge: .trailing) {
            if let draft = moveDraft, draft.id == item.id {
                MovePopover(
                    title: PlanText.title(item),
                    start: draft.start,
                    calendar: calendar,
                    onCancel: { moveDraft = nil },
                    onConfirm: { newStart in
                        moveDraft = nil
                        if newStart != draft.start {
                            actions.move(item.id, newStart)
                        }
                    }
                )
            }
        }
        .help(ItemMark.summary(item, extra: [timeText]))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(ItemMark.summary(item, extra: [timeText]))
        .accessibilityAddTraits(.isButton)
        .offset(x: x + dragX, y: y + translation.height)
        .zIndex(drag?.id == slot.id ? 1 : 0)
    }

    private func moveGesture(for item: PlanItem) -> some Gesture {
        DragGesture(minimumDistance: AxisMetrics.dragThreshold, coordinateSpace: .global)
            .onChanged { value in
                drag = BlockDrag(id: item.id, translation: value.translation)
            }
            .onEnded { value in
                drag = nil
                let minutes = Double(value.translation.height / AxisMetrics.minuteHeight)
                var days = 0
                if let dayStep, dayStep > 0 {
                    let steps = (value.translation.width / dayStep).rounded()
                    if steps.isFinite {
                        days = Int(max(-6, min(6, steps)))
                    }
                }
                guard let start = PlanDisplay.movedStart(of: item, byMinutes: minutes, days: days, calendar: calendar) else {
                    return
                }
                actions.move(item.id, start)
            }
    }

    private func popoverBinding(for id: PlanItemID) -> Binding<Bool> {
        Binding(
            get: { moveDraft?.id == id },
            set: { isPresented in
                if !isPresented, moveDraft?.id == id {
                    moveDraft = nil
                }
            }
        )
    }

    private struct BlockDrag: Equatable {
        var id: PlanItemID
        var translation: CGSize
    }

    private struct Selection: Equatable {
        var from: CGFloat
        var to: CGFloat
    }

    private struct MoveDraft: Equatable {
        var id: PlanItemID
        var start: Date
    }
}

/// Ein Eintrag in der Zeitachse: Titel, Zeit, Kennzeichen und Checklisten-Fortschritt.
/// Laufend: Akzentrand; Überschneidung: Konfliktrand und -streifen; Arbeitsblock: Akzentstreifen.
struct AxisEntryBlock: View {
    let item: PlanItem
    let timeText: String
    let isRunning: Bool
    let isOverlapping: Bool
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.xs) {
                if !compact {
                    ItemMarkIcons(item: item)
                }
                Text(PlanText.title(item))
                    .font(MaatDesign.Typography.caption.weight(.semibold))
                    .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                    .lineLimit(compact ? 3 : 2)
            }
            if !compact {
                Text(timeText)
                    .font(MaatDesign.Typography.caption.monospacedDigit())
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    .lineLimit(1)
            }
            HStack(spacing: MaatDesign.Spacing.xs) {
                if compact {
                    ItemMarkIcons(item: item)
                }
                ItemProgressLabel(item: item)
                if isRunning {
                    Text("Läuft")
                        .font(MaatDesign.Typography.caption.weight(.semibold))
                        .foregroundStyle(MaatDesign.Palette.color(.accent))
                }
                if isOverlapping, !compact {
                    Text("Überschneidung")
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.conflict))
                }
            }
        }
        .padding(.leading, MaatDesign.Spacing.s)
        .padding(.trailing, MaatDesign.Spacing.xs)
        .padding(.vertical, MaatDesign.Spacing.xs / 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: MaatDesign.Radius.small)
                .fill(MaatDesign.Palette.color(isRunning ? .surface : .surfaceRaised))
        )
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(MaatDesign.Palette.color(stripeRole))
                .frame(width: MaatDesign.Spacing.xs)
        }
        .clipShape(RoundedRectangle(cornerRadius: MaatDesign.Radius.small))
        .overlay(
            RoundedRectangle(cornerRadius: MaatDesign.Radius.small)
                .stroke(MaatDesign.Palette.color(strokeRole), lineWidth: isRunning || isOverlapping ? AxisMetrics.emphasis : AxisMetrics.hairline)
        )
    }

    private var stripeRole: MaatDesign.Role {
        if isOverlapping {
            return .conflict
        }
        if isRunning || item.isWorkBlock {
            return .accent
        }
        return .textSecondary
    }

    private var strokeRole: MaatDesign.Role {
        if isRunning {
            return .accent
        }
        if isOverlapping {
            return .conflict
        }
        return .border
    }
}

/// Wahl eines neuen Beginns für «Verschieben …»; öffnet danach die Umplanung, schreibt nichts.
struct MovePopover: View {
    let title: String
    let calendar: Calendar
    let onCancel: () -> Void
    let onConfirm: (Date) -> Void
    @State private var start: Date

    init(title: String, start: Date, calendar: Calendar, onCancel: @escaping () -> Void, onConfirm: @escaping (Date) -> Void) {
        self.title = title
        self.calendar = calendar
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        self._start = State(initialValue: start)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.m) {
            Text("Verschieben")
                .font(MaatDesign.Typography.heading)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            Text(title)
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .lineLimit(2)
            DatePicker("Neuer Beginn", selection: $start, displayedComponents: [.date, .hourAndMinute])
                .environment(\.calendar, PlanText.displayCalendar(calendar))
                .environment(\.timeZone, calendar.timeZone)
                .environment(\.locale, PlanText.locale)
            Text("Die Umplanung zeigt die Folgen, bevor etwas gespeichert wird.")
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abbrechen", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Weiter …") {
                    onConfirm(start)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(MaatDesign.Spacing.l)
        .frame(width: AxisMetrics.popoverWidth)
    }
}
