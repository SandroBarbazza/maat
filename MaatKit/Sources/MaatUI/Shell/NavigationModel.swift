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
}
