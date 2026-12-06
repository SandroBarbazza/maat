import MaatCore
import SwiftUI

/// Einklappbare Chat-Spalte rechts. Platzhalter aus WP_0007; WP_0018 ersetzt diese Datei.
public struct ChatPanel: View {
    private let environment: AppEnvironment
    private let navigation: NavigationModel

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
    }

    public var body: some View {
        MaatPlaceholder(title: "Chat", systemImage: "bubble.left.and.bubble.right")
            .background(MaatDesign.Palette.color(.surface))
    }
}
