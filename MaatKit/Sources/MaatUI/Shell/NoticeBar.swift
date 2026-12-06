import MaatCore
import SwiftUI

/// Hinweisleiste unter der Timer-Leiste: Demo-Modus, Startproblem, Probleme der Planung und
/// Fehler der Schale. Ohne Hinweis nimmt sie keinen Platz ein.
struct NoticeBar: View {
    let environment: AppEnvironment
    let shell: ShellModel
    let navigation: NavigationModel

    private struct Notice: Identifiable {
        var id: String { text }
        var text: String
        var opensSettings: Bool
    }

    var body: some View {
        let notices = currentNotices()
        if environment.isDemo || !notices.isEmpty {
            VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
                if environment.isDemo {
                    MaatNoticeRow(
                        "Demo-Modus: synthetische Daten, kein Zugriff auf Kalender, Erinnerungen, Schlüsselbund oder Netz.",
                        systemImage: "theatermasks",
                        role: .accent
                    ) {
                        MaatStatusBadge("Demo", role: .accent)
                    }
                }
                ForEach(notices) { notice in
                    MaatNoticeRow(notice.text, systemImage: "exclamationmark.triangle", role: .conflict) {
                        if notice.opensSettings {
                            Button("Einstellungen") {
                                navigation.show(.settings)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, MaatDesign.Spacing.l)
            .padding(.vertical, MaatDesign.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MaatDesign.Palette.color(.surface))
            MaatSeparator()
        }
    }

    private func currentNotices() -> [Notice] {
        var notices: [Notice] = []
        var seen: Set<String> = []
        func add(_ text: String, opensSettings: Bool) {
            guard !seen.contains(text) else {
                return
            }
            seen.insert(text)
            notices.append(Notice(text: text, opensSettings: opensSettings))
        }
        if let issue = environment.startupIssue {
            add(issue, opensSettings: false)
        }
        for issue in shell.issues {
            let opensSettings: Bool
            if case .accessMissing = issue {
                opensSettings = navigation.route != .settings
            } else {
                opensSettings = false
            }
            add(MaatText.issue(issue), opensSettings: opensSettings)
        }
        if let message = shell.errorMessage {
            add(message, opensSettings: false)
        }
        return notices
    }
}
