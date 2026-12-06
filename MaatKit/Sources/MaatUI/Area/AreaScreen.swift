import MaatCore
import SwiftUI

/// Einstieg «Bereich». Platzhalter aus WP_0007; WP_0012 ersetzt diese Datei.
public struct AreaScreen: View {
    private let areaID: MaatID
    private let environment: AppEnvironment
    private let navigation: NavigationModel

    public init(areaID: MaatID, environment: AppEnvironment, navigation: NavigationModel) {
        self.areaID = areaID
        self.environment = environment
        self.navigation = navigation
    }

    public var body: some View {
        MaatPlaceholder(title: "Bereich", systemImage: "folder")
            .background(MaatDesign.Palette.color(.background))
    }
}
