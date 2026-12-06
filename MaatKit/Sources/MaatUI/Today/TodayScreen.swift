import MaatCore
import SwiftUI

/// Einstieg «Heute». Platzhalter aus WP_0007; WP_0010 ersetzt diese Datei.
public struct TodayScreen: View {
    private let environment: AppEnvironment
    private let navigation: NavigationModel

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
    }

    public var body: some View {
        MaatPlaceholder(title: "Heute", systemImage: "sun.max")
            .background(MaatDesign.Palette.color(.background))
    }
}
