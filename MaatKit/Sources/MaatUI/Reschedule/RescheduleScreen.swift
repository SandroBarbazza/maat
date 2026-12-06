import MaatCore
import SwiftUI

/// Einstieg «Umplanung» als Sheet, für eine Verschiebeanfrage oder einen fertigen Plan.
/// Platzhalter aus WP_0007; WP_0015 ersetzt diese Datei.
public struct RescheduleScreen: View {
    private enum Input {
        case request(MoveRequest)
        case plan(ReschedulePlan)
    }

    private let input: Input
    private let environment: AppEnvironment
    private let navigation: NavigationModel

    public init(request: MoveRequest, environment: AppEnvironment, navigation: NavigationModel) {
        self.input = .request(request)
        self.environment = environment
        self.navigation = navigation
    }

    public init(plan: ReschedulePlan, environment: AppEnvironment, navigation: NavigationModel) {
        self.input = .plan(plan)
        self.environment = environment
        self.navigation = navigation
    }

    public var body: some View {
        VStack(spacing: 0) {
            MaatPlaceholder(title: "Umplanung", systemImage: "arrow.left.arrow.right")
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
