import MaatCore
import SwiftUI

/// Einstieg «Editor» als Sheet. Platzhalter aus WP_0007; WP_0013 ersetzt diese Datei.
public struct EditorScreen: View {
    private let request: EditorRequest
    private let environment: AppEnvironment
    private let navigation: NavigationModel

    public init(request: EditorRequest, environment: AppEnvironment, navigation: NavigationModel) {
        self.request = request
        self.environment = environment
        self.navigation = navigation
    }

    public var body: some View {
        VStack(spacing: 0) {
            MaatPlaceholder(title: "Editor", systemImage: "square.and.pencil")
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
