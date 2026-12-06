import MaatCore
import SwiftUI

/// Einstieg «Vorschlag» als Sheet. Platzhalter aus WP_0007; WP_0018 ersetzt diese Datei.
/// Der Platzhalter bestätigt und verwirft nichts.
public struct ProposalScreen: View {
    private let proposalID: MaatID
    private let environment: AppEnvironment
    private let navigation: NavigationModel

    public init(proposalID: MaatID, environment: AppEnvironment, navigation: NavigationModel) {
        self.proposalID = proposalID
        self.environment = environment
        self.navigation = navigation
    }

    public var body: some View {
        VStack(spacing: 0) {
            MaatPlaceholder(title: "Vorschlag", systemImage: "tray.full")
            MaatSeparator()
            HStack {
                Spacer()
                Button("Schliessen") {
                    navigation.dismissSheet()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(MaatDesign.Spacing.l)
        }
        .frame(minWidth: 480, minHeight: 320)
        .background(MaatDesign.Palette.color(.surface))
    }
}
