import Foundation
import MaatCore
import Observation

/// Navigationszustand des Hauptfensters.
@MainActor @Observable public final class NavigationModel {
    public var route: AppRoute
    public var focusDay: DayKey
    /// Startet eingeklappt: Der Chat ist erst mit einem eingerichteten Anbieter nutzbar.
    public var isChatVisible: Bool
    public var sheet: SheetRequest?

    public init(today: DayKey) {
        self.route = .today
        self.focusDay = today
        self.isChatVisible = false
        self.sheet = nil
    }

    /// Zeigt eine Ansicht; ändert nur `route`.
    public func show(_ route: AppRoute) {
        self.route = route
    }

    /// Öffnet ein Sheet; ein offenes Sheet wird ersetzt.
    public func present(_ sheet: SheetRequest) {
        self.sheet = sheet
    }

    /// Schliesst das offene Sheet.
    public func dismissSheet() {
        sheet = nil
    }

    /// Setzt den betrachteten Tag auf heute; die Ansicht bleibt (in der Woche: die laufende Woche).
    public func goToToday(_ today: DayKey) {
        focusDay = today
    }

    /// Verschiebt den betrachteten Tag um Kalendertage.
    public func shiftDay(by days: Int, calendar: Calendar) {
        focusDay = Self.day(focusDay, movedBy: days, calendar: calendar)
    }

    /// Verschiebt den betrachteten Tag um Wochen zu je sieben Kalendertagen.
    public func shiftWeek(by weeks: Int, calendar: Calendar) {
        let product = weeks.multipliedReportingOverflow(by: 7)
        guard !product.overflow else {
            return
        }
        focusDay = Self.day(focusDay, movedBy: product.partialValue, calendar: calendar)
    }

    /// Blendet die Chat-Spalte ein oder aus.
    public func toggleChat() {
        isChatVisible.toggle()
    }

    /// Rechnet im Kalender auf Tageskomponenten, nie mit Sekunden: Bezug ist die Tagesmitte,
    /// die es auch an Tagen gibt, an denen Mitternacht wegen einer Zeitumstellung fehlt.
    private static func day(_ day: DayKey, movedBy days: Int, calendar: Calendar) -> DayKey {
        guard days != 0 else {
            return day
        }
        var components = DateComponents()
        components.year = day.year
        components.month = day.month
        components.day = day.day
        components.hour = 12
        guard let anchor = calendar.date(from: components),
              let moved = calendar.date(byAdding: .day, value: days, to: anchor) else {
            return day
        }
        return DayKey(moved, calendar: calendar)
    }
}
