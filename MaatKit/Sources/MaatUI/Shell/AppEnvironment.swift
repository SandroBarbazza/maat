import Foundation
import MaatCore

/// Alle Fassaden, die die Oberfläche braucht. `MaatUI` kennt keine Adapter.
@MainActor public final class AppEnvironment {
    public let reading: any PlanningReading
    public let writing: any PlanningWriting
    public let timer: any TimerControlling
    public let time: any TimeReporting
    public let rescheduling: any Rescheduling
    public let proposals: any ProposalReviewing
    public let policy: any AccessPolicyManaging
    public let chat: any ChatControlling
    public let providers: any ProviderSettingsManaging
    public let mcp: any MCPControlling
    public let clock: any MaatClock
    public let isDemo: Bool
    /// Zum Beispiel: Speicher nicht zu öffnen.
    public let startupIssue: String?
    /// Abgleich über einen gemeinsamen Ordner (C18, L40); ohne Angabe aus.
    public let sync: any SyncControlling

    public init(
        reading: any PlanningReading,
        writing: any PlanningWriting,
        timer: any TimerControlling,
        time: any TimeReporting,
        rescheduling: any Rescheduling,
        proposals: any ProposalReviewing,
        policy: any AccessPolicyManaging,
        chat: any ChatControlling,
        providers: any ProviderSettingsManaging,
        mcp: any MCPControlling,
        clock: any MaatClock,
        isDemo: Bool,
        startupIssue: String?,
        sync: any SyncControlling = DisabledSync()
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
        self.isDemo = isDemo
        self.startupIssue = startupIssue
        self.sync = sync
    }
}
