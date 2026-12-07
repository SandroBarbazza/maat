import MaatCore
import SwiftUI

/// Hauptfenster von maat (L7): Seitenleiste, Inhalt nach `route`, oben die Timer-Leiste,
/// rechts der einklappbare Chat; Editor, Umplanung und Vorschläge als Sheets.
public struct MaatRootScene: Scene {
    private let environment: AppEnvironment
    /// Liegen auf Szenenebene, damit die Menübefehle sie ohne Fokus erreichen.
    @State private var navigation: NavigationModel
    @State private var shell: ShellModel

    @MainActor public init(environment: AppEnvironment) {
        self.environment = environment
        let navigation = NavigationModel(today: ShellActions.today(in: environment))
        self._navigation = State(initialValue: navigation)
        self._shell = State(initialValue: ShellModel(environment: environment, navigation: navigation))
    }

    public var body: some Scene {
        #if os(macOS)
        Window("maat", id: "main") {
            MaatRootView(environment: environment, navigation: navigation, shell: shell)
        }
        .defaultSize(width: 1200, height: 780)
        .windowResizability(.contentMinSize)
        .commands {
            MaatCommands(environment: environment, navigation: navigation)
        }
        #else
        WindowGroup("maat") {
            MaatRootView(environment: environment, navigation: navigation, shell: shell)
        }
        .commands {
            MaatCommands(environment: environment, navigation: navigation)
        }
        #endif
    }
}

/// Inhalt des Hauptfensters.
struct MaatRootView: View {
    let environment: AppEnvironment
    let navigation: NavigationModel
    let shell: ShellModel

    var body: some View {
        NavigationSplitView {
            ShellSidebar(shell: shell, navigation: navigation)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            VStack(spacing: 0) {
                TimerBar(environment: environment, navigation: navigation)
                MaatSeparator()
                NoticeBar(environment: environment, shell: shell, navigation: navigation)
                HStack(spacing: 0) {
                    RouteContent(environment: environment, navigation: navigation)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // Der Chat bleibt eingeklappt in der Hierarchie, damit sein Verlauf
                    // erhalten bleibt; eingeklappt ohne Breite, unsichtbar, ohne Treffer und Fokus.
                    HStack(spacing: 0) {
                        MaatSeparator(.vertical)
                        ChatPanel(environment: environment, navigation: navigation)
                            .frame(width: 320)
                            .frame(maxHeight: .infinity)
                    }
                    .frame(width: navigation.isChatVisible ? nil : 0, alignment: .leading)
                    .clipped()
                    .opacity(navigation.isChatVisible ? 1 : 0)
                    .allowsHitTesting(navigation.isChatVisible)
                    .disabled(!navigation.isChatVisible)
                    .accessibilityHidden(!navigation.isChatVisible)
                }
            }
            .background(MaatDesign.Palette.color(.background))
            .navigationTitle(ShellActions.title(for: navigation.route, areas: shell.areas))
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Neue Aufgabe", systemImage: "plus") {
                        navigation.present(ShellActions.newTaskRequest(for: navigation.route))
                    }
                    .help("Neue Aufgabe (⌘N)")
                    Button(
                        navigation.isChatVisible ? "Chat ausblenden" : "Chat einblenden",
                        systemImage: "bubble.left.and.bubble.right"
                    ) {
                        navigation.toggleChat()
                    }
                    .help("Chat ein- oder ausblenden (⌥⌘C)")
                }
            }
        }
        .frame(minWidth: 1000, minHeight: 640)
        .sheet(item: sheetBinding) { request in
            SheetContent(request: request, environment: environment, navigation: navigation)
        }
        .task {
            await shell.start()
        }
    }

    private var sheetBinding: Binding<SheetRequest?> {
        Binding(
            get: { navigation.sheet },
            set: { navigation.sheet = $0 }
        )
    }
}

/// Inhalt nach `route`.
struct RouteContent: View {
    let environment: AppEnvironment
    let navigation: NavigationModel

    var body: some View {
        switch navigation.route {
        case .today:
            TodayScreen(environment: environment, navigation: navigation)
        case .week:
            WeekScreen(environment: environment, navigation: navigation)
        case .kanban:
            KanbanScreen(environment: environment, navigation: navigation)
        case .area(let areaID):
            AreaScreen(areaID: areaID, environment: environment, navigation: navigation)
                .id(areaID)
        case .settings:
            SettingsScreen(environment: environment, navigation: navigation)
        }
    }
}

/// Sheet nach `SheetRequest`.
struct SheetContent: View {
    let request: SheetRequest
    let environment: AppEnvironment
    let navigation: NavigationModel

    var body: some View {
        switch request {
        case .editor(let editorRequest):
            EditorScreen(request: editorRequest, environment: environment, navigation: navigation)
        case .reschedule(let moveRequest):
            RescheduleScreen(request: moveRequest, environment: environment, navigation: navigation)
        case .plan(let plan):
            RescheduleScreen(plan: plan, environment: environment, navigation: navigation)
        case .proposal(let proposalID):
            ProposalScreen(proposalID: proposalID, environment: environment, navigation: navigation)
        }
    }
}
