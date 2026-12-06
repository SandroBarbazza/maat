import MaatCore
import SwiftUI

/// Einstieg «Kanban». Platzhalter aus WP_0007; WP_0012 ersetzt diese Datei.
public struct KanbanScreen: View {
    private let environment: AppEnvironment
    private let navigation: NavigationModel

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
    }

    public var body: some View {
        MaatPlaceholder(title: "Kanban", systemImage: "rectangle.split.3x1")
            .background(MaatDesign.Palette.color(.background))
    }
}
