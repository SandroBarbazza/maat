import MaatCore
import SwiftUI

/// Hauptfenster von maat. WP_0001: Minimalfassung mit dem Zugriffsstand auf Kalender und
/// Erinnerungen; Navigation und Bereiche folgen in WP_0007.
public struct MaatRootScene: Scene {
    private let environment: AppEnvironment

    @MainActor public init(environment: AppEnvironment) {
        self.environment = environment
    }

    public var body: some Scene {
        #if os(macOS)
        Window("maat", id: "main") {
            AccessOverview(environment: environment)
        }
        #else
        WindowGroup("maat") {
            AccessOverview(environment: environment)
        }
        #endif
    }
}

private struct AccessOverview: View {
    let environment: AppEnvironment
    @State private var model: AccessStatusModel

    init(environment: AppEnvironment) {
        self.environment = environment
        self._model = State(initialValue: AccessStatusModel(reading: environment.reading))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.md) {
            HStack(spacing: MaatDesign.Spacing.xs) {
                Text("maat")
                    .font(.largeTitle)
                if environment.isDemo {
                    Text("Demo")
                        .font(.caption)
                        .padding(.horizontal, MaatDesign.Spacing.xs)
                        .padding(.vertical, MaatDesign.Spacing.xxs)
                        .overlay(Capsule().stroke(.secondary))
                        .accessibilityLabel("Demo-Modus")
                }
            }

            if let issue = environment.startupIssue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }

            Text("Zugriff auf Apple-Daten")
                .font(.headline)

            ForEach(AppleEntity.allCases, id: \.self) { entity in
                HStack(spacing: MaatDesign.Spacing.sm) {
                    Text(AccessStatusModel.name(of: entity))
                        .frame(minWidth: 110, alignment: .leading)
                    Text(Self.label(for: model.states[entity] ?? .notDetermined))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 130, alignment: .leading)
                    Spacer()
                    Button("Zugriff anfragen") {
                        Task { await model.request(entity) }
                    }
                }
            }

            if let message = model.errorMessage {
                Label(message, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            }
        }
        .padding(MaatDesign.Spacing.lg)
        .frame(minWidth: 460, alignment: .topLeading)
        .task {
            await model.load()
        }
    }

    private static func label(for state: AccessState) -> String {
        switch state {
        case .notDetermined:
            return "Nicht festgelegt"
        case .denied:
            return "Verweigert"
        case .restricted:
            return "Eingeschränkt"
        case .writeOnly:
            return "Nur Schreiben"
        case .fullAccess:
            return "Vollzugriff"
        }
    }
}
