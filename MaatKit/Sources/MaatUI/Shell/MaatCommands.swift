import MaatCore
import SwiftUI

/// Menübefehle und Tastatur: ⌘1–⌘4 Ansichten, ⌘T heute, ⌘N neue Aufgabe, ⇧⌘N neuer Termin,
/// ⌥⌘C Chat.
struct MaatCommands: Commands {
    let environment: AppEnvironment
    let navigation: NavigationModel

    var body: some Commands {
        SidebarCommands()

        CommandGroup(replacing: .newItem) {
            Button("Neue Aufgabe") {
                navigation.present(ShellActions.newTaskRequest(for: navigation.route))
            }
            .keyboardShortcut("n", modifiers: .command)
            Button("Neuer Termin") {
                navigation.present(ShellActions.newEventRequest(for: navigation.route))
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .appSettings) {
            Button("Einstellungen …") {
                navigation.show(.settings)
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        CommandGroup(after: .sidebar) {
            Button("Chat ein- oder ausblenden") {
                navigation.toggleChat()
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
        }

        CommandMenu("Gehe zu") {
            Button("Heute") {
                navigation.show(.today)
            }
            .keyboardShortcut("1", modifiers: .command)
            Button("Woche") {
                navigation.show(.week)
            }
            .keyboardShortcut("2", modifiers: .command)
            Button("Kanban") {
                navigation.show(.kanban)
            }
            .keyboardShortcut("3", modifiers: .command)
            Button("Einstellungen") {
                navigation.show(.settings)
            }
            .keyboardShortcut("4", modifiers: .command)
            Divider()
            Button("Zum heutigen Tag") {
                navigation.goToToday(ShellActions.today(in: environment))
            }
            .keyboardShortcut("t", modifiers: .command)
        }
    }
}
