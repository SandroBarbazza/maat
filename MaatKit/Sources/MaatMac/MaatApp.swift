import MaatUI
import SwiftUI

/// Einstieg der macOS-App: setzt die Komposition zusammen, startet `bootstrap` und zeigt
/// das Hauptfenster.
@main
struct MaatApp: App {
    private let composed: Composed

    init() {
        let composed = Composition.make(arguments: CommandLine.arguments)
        self.composed = composed
        let bootstrap = composed.bootstrap
        Task {
            await bootstrap()
        }
    }

    var body: some Scene {
        MaatRootScene(environment: composed.environment)
    }
}
