import MaatCore
import SwiftUI

/// Einstieg «Woche»: sieben Spalten von Montag bis Sonntag mit gemeinsamer Zeitachse, darüber
/// Tageskopf, Fristen und ganztägige Einträge; Blättern wochenweise. Die Logik liegt in
/// `WeekModel`.
public struct WeekScreen: View {
    @State private var model: WeekModel

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self._model = State(initialValue: WeekModel(environment: environment, navigation: navigation))
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, MaatDesign.Spacing.l)
                .padding(.vertical, MaatDesign.Spacing.m)
            MaatSeparator()
            if let message = model.errorMessage {
                MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
                    .padding(.horizontal, MaatDesign.Spacing.l)
                    .padding(.vertical, MaatDesign.Spacing.s)
                MaatSeparator()
            }
            GeometryReader { proxy in
                let columnWidth = max(0, (proxy.size.width - AxisMetrics.labelWidth - MaatDesign.Spacing.l) / 7)
                VStack(alignment: .leading, spacing: 0) {
                    dayHeaders(columnWidth)
                    MaatSeparator()
                    deadlineRow(columnWidth)
                    allDayRow(columnWidth)
                    MaatSeparator()
                    timeline(columnWidth)
                }
            }
        }
        .background(MaatDesign.Palette.color(.background))
        .task {
            await model.start()
        }
        .task(id: model.weekStart) {
            await model.ensureWindow()
        }
        .task {
            await followClock()
        }
    }

    private var days: [DayPlan] {
        model.week.days
    }

    // MARK: Kopf

    private var header: some View {
        HStack(alignment: .center, spacing: MaatDesign.Spacing.m) {
            Text(PlanText.weekTitle(days.map(\.day), calendar: model.calendar))
                .font(MaatDesign.Typography.title)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                .lineLimit(1)
            Spacer(minLength: MaatDesign.Spacing.s)
            HStack(spacing: MaatDesign.Spacing.xs) {
                Button {
                    model.shiftWeek(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .help("Vorherige Woche")
                .accessibilityLabel("Vorherige Woche")
                Button("Diese Woche") {
                    model.goToToday()
                }
                .help("Zur laufenden Woche")
                Button {
                    model.shiftWeek(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .help("Nächste Woche")
                .accessibilityLabel("Nächste Woche")
            }
            Button("Neuer Termin", systemImage: "calendar.badge.plus") {
                model.newEvent(start: nil, minutes: nil)
            }
            .help("Neuer Termin; Zeit im Editor wählen oder in einer Tagesspalte ziehen")
        }
    }

    // MARK: Zeilen über der Zeitachse

    private func dayHeaders(_ columnWidth: CGFloat) -> some View {
        let today = model.today
        return HStack(alignment: .top, spacing: 0) {
            Spacer(minLength: 0)
                .frame(width: AxisMetrics.labelWidth)
            ForEach(days, id: \.day) { plan in
                let isToday = plan.day == today
                Button {
                    model.showDay(plan.day)
                } label: {
                    VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs / 2) {
                        Text(PlanText.weekdayShort(plan.day, calendar: model.calendar))
                            .font(MaatDesign.Typography.caption)
                            .foregroundStyle(MaatDesign.Palette.color(isToday ? .accent : .textSecondary))
                        Text(PlanText.dayShort(plan.day))
                            .font(MaatDesign.Typography.heading.monospacedDigit())
                            .foregroundStyle(MaatDesign.Palette.color(isToday ? .accent : .textPrimary))
                        Text(plan.due.isEmpty ? " " : String(plan.due.count) + " fällig")
                            .font(MaatDesign.Typography.caption.monospacedDigit())
                            .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    }
                    .lineLimit(1)
                    .padding(.horizontal, MaatDesign.Spacing.xs)
                    .padding(.vertical, MaatDesign.Spacing.s)
                    .frame(width: columnWidth, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Tag in «Heute» zeigen")
            }
        }
    }

    private func deadlineRow(_ columnWidth: CGFloat) -> some View {
        let calendar = model.calendar
        var byDay: [DayKey: [PlanItem]] = [:]
        for item in model.week.deadlines {
            if let time = PlanDisplay.time(of: item) {
                byDay[DayKey(time, calendar: calendar), default: []].append(item)
            }
        }
        return chipRow(columnWidth, symbol: "flag", label: "Fristen", items: byDay, limit: 3)
    }

    private func allDayRow(_ columnWidth: CGFloat) -> some View {
        let byDay = Dictionary(days.map { ($0.day, $0.allDay) }, uniquingKeysWith: { first, _ in first })
        return chipRow(columnWidth, symbol: "sun.max", label: "Ganztägig", items: byDay, limit: 2)
    }

    private func chipRow(
        _ columnWidth: CGFloat,
        symbol: String,
        label: String,
        items: [DayKey: [PlanItem]],
        limit: Int
    ) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Image(systemName: symbol)
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .frame(width: AxisMetrics.labelWidth, alignment: .center)
                .padding(.top, MaatDesign.Spacing.xs)
                .help(label)
                .accessibilityLabel(label)
            ForEach(days, id: \.day) { plan in
                let entries = items[plan.day] ?? []
                VStack(alignment: .leading, spacing: MaatDesign.Spacing.xs / 2) {
                    ForEach(entries.prefix(limit)) { item in
                        PlanChip(item: item, isOverlapping: false) {
                            model.open(item.id)
                        }
                    }
                    if entries.count > limit {
                        Button("+" + String(entries.count - limit) + " weitere") {
                            model.showDay(plan.day)
                        }
                        .buttonStyle(.plain)
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    }
                }
                .padding(.horizontal, MaatDesign.Spacing.xs / 2)
                .padding(.vertical, MaatDesign.Spacing.xs)
                .frame(width: columnWidth, alignment: .topLeading)
            }
        }
    }

    // MARK: Zeitachse

    private func timeline(_ columnWidth: CGFloat) -> some View {
        let calendar = model.calendar
        let range = PlanDisplay.axisRange(days.map { ($0.day, $0.timed) }, calendar: calendar)
        let now = model.now
        return ScrollViewReader { reader in
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: 0) {
                    AxisHourLabels(range: range)
                    ForEach(days, id: \.day) { plan in
                        AxisDayColumn(
                            day: plan.day,
                            items: plan.timed,
                            range: range,
                            width: columnWidth,
                            calendar: calendar,
                            now: now,
                            running: Set(plan.timed.filter { PlanDisplay.isRunning($0, now: now) }.map(\.id)),
                            overlapping: model.overlapping,
                            compact: true,
                            dayStep: columnWidth,
                            actions: axisActions
                        )
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(MaatDesign.Palette.color(.border))
                                .frame(width: AxisMetrics.hairline)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .padding(.vertical, MaatDesign.Spacing.m)
            }
            .onAppear {
                reader.scrollTo(AxisHourLabels.scrollTarget(for: 9 * 60, in: range), anchor: .top)
            }
        }
    }

    private var axisActions: AxisActions {
        AxisActions(
            open: { id in model.open(id) },
            move: { id, start in model.requestMove(id, toStart: start) },
            create: { start, minutes in model.newEvent(start: start, minutes: minutes) },
            startTimer: nil
        )
    }

    /// Hält die Kennzeichnung laufender Einträge aktuell, solange die Ansicht sichtbar ist.
    private func followClock() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else {
                return
            }
            model.refreshNow()
        }
    }
}
