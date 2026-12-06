import MaatCore
import SwiftUI

/// Abschnitt «MCP-Dienst» der Einstellungen. Platzhalter aus WP_0007; WP_0018 ersetzt diese Datei.
public struct MCPSettingsSection: View {
    private let environment: AppEnvironment
    private let navigation: NavigationModel

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
    }

    public var body: some View {
        Section {
            Text("Noch nicht verfügbar")
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        } header: {
            Text("MCP-Dienst")
        }
    }
}
