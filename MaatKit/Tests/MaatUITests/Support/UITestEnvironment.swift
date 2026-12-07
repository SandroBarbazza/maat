import Foundation
import MaatCore
import MaatFakes
import MaatUI

/// Eine `AppEnvironment` aus lauter Doubles (Support), mit Zugriff auf jedes Double.
/// Kein EventKit, kein Keychain, kein Netz, kein Store. Vorgabe: kein Modell eingerichtet,
/// MCP aus, leerer Planungsstand, Uhr auf `UIFixtures.referenceDate` (Europe/Zurich).
@MainActor
final class UITestEnvironment {
    let reading: PlanningReadingDouble
    let writing: PlanningWritingDouble
    let timer: TimerControllingDouble
    let time: TimeReportingDouble
    let rescheduling: ReschedulingDouble
    let proposals: ProposalReviewingDouble
    let policy: AccessPolicyDouble
    let chat: ChatControllingDouble
    let providers: ProviderSettingsDouble
    let mcp: MCPControllingDouble
    let clock: TestClock
    let environment: AppEnvironment

    init(
        reading: PlanningReadingDouble = PlanningReadingDouble(),
        writing: PlanningWritingDouble = PlanningWritingDouble(),
        timer: TimerControllingDouble = TimerControllingDouble(),
        time: TimeReportingDouble = TimeReportingDouble(),
        rescheduling: ReschedulingDouble = ReschedulingDouble(),
        proposals: ProposalReviewingDouble = ProposalReviewingDouble(),
        policy: AccessPolicyDouble = AccessPolicyDouble(),
        chat: ChatControllingDouble = ChatControllingDouble(),
        providers: ProviderSettingsDouble = ProviderSettingsDouble(),
        mcp: MCPControllingDouble = MCPControllingDouble(),
        clock: TestClock = TestClock(UIFixtures.referenceDate),
        isDemo: Bool = false,
        startupIssue: String? = nil
    ) {
        self.reading = reading
        self.writing = writing
        self.timer = timer
        self.time = time
        self.rescheduling = rescheduling
        self.proposals = proposals
        self.policy = policy
        self.chat = chat
        self.providers = providers
        self.mcp = mcp
        self.clock = clock
        self.environment = AppEnvironment(
            reading: reading,
            writing: writing,
            timer: timer,
            time: time,
            rescheduling: rescheduling,
            proposals: proposals,
            policy: policy,
            chat: chat,
            providers: providers,
            mcp: mcp,
            clock: clock,
            isDemo: isDemo,
            startupIssue: startupIssue
        )
    }

    /// Heutiger Tag nach Uhr und Kalender der Testuhr.
    var today: DayKey {
        DayKey(clock.now(), calendar: clock.calendar)
    }

    /// Neues `NavigationModel` mit `today`.
    func makeNavigation() -> NavigationModel {
        NavigationModel(today: today)
    }

    /// Anzahl aller aufgezeichneten Aufrufe über alle Doubles.
    var totalCallCount: Int {
        reading.calls.count + writing.calls.count + timer.calls.count + time.calls.count
            + rescheduling.calls.count + proposals.calls.count + policy.calls.count + chat.calls.count
            + providers.calls.count + mcp.calls.count
    }
}
