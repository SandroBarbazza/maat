import Testing
import MaatCore
import MaatUI

@Suite("WP_0001 C14 NavigationModel")
@MainActor
struct WP0001NavigationModelTests {
    @Test("Startzustand: Route .today, focusDay = übergebener Tag, kein Sheet")
    func initialState() {
        let today = DayKey(year: 2026, month: 12, day: 7)
        let model = NavigationModel(today: today)
        #expect(model.route == .today)
        #expect(model.focusDay == today)
        #expect(model.sheet == nil)
    }

    @Test("Chat-Sichtbarkeit folgt der festen Vorgabe des Typs, unabhängig vom Tag")
    func chatVisibilityDefaultIsFixed() {
        let first = NavigationModel(today: DayKey(year: 2026, month: 12, day: 7))
        let second = NavigationModel(today: DayKey(year: 2027, month: 1, day: 1))
        #expect(first.isChatVisible == second.isChatVisible)
    }

    @Test("Felder sind veränderlich")
    func mutableFields() {
        let model = NavigationModel(today: DayKey(year: 2026, month: 12, day: 7))
        let area = MaatID()
        model.route = .area(area)
        model.focusDay = DayKey(year: 2026, month: 12, day: 9)
        model.isChatVisible.toggle()
        model.sheet = .proposal(area)
        #expect(model.route == .area(area))
        #expect(model.focusDay == DayKey(year: 2026, month: 12, day: 9))
        #expect(model.sheet == .proposal(area))
    }
}
