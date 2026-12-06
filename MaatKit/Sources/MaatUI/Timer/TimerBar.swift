import MaatCore
import SwiftUI

/// Durchgehend sichtbare Timer-Leiste oben. Platzhalter aus WP_0007; WP_0014 ersetzt diese Datei.
public struct TimerBar: View {
    private let environment: AppEnvironment
    private let navigation: NavigationModel

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
    }

    public var body: some View {
        HStack(spacing: MaatDesign.Spacing.m) {
            Image(systemName: "timer")
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .accessibilityHidden(true)
            Text("Timer")
                .font(MaatDesign.Typography.heading)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            Text("Noch nicht verfügbar")
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            Spacer(minLength: MaatDesign.Spacing.s)
        }
        .padding(.horizontal, MaatDesign.Spacing.l)
        .padding(.vertical, MaatDesign.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MaatDesign.Palette.color(.surfaceRaised))
        .accessibilityElement(children: .combine)
    }
}
