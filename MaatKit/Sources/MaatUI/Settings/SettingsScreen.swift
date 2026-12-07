import Foundation
import MaatCore
import SwiftUI

/// Einstellungen: Zugriff, Kalender und Listen, Modell, MCP-Dienst, Abgleich, Info.
public struct SettingsScreen: View {
    private let environment: AppEnvironment
    private let navigation: NavigationModel
    @State private var model: SettingsModel
    @Environment(\.openURL) private var openURL

    public init(environment: AppEnvironment, navigation: NavigationModel) {
        self.environment = environment
        self.navigation = navigation
        self._model = State(initialValue: SettingsModel(environment: environment))
    }

    public var body: some View {
        Form {
            if let message = model.errorMessage {
                Section {
                    MaatNoticeRow(message, systemImage: "exclamationmark.triangle", role: .conflict)
                }
            }
            accessSection
            calendarSection
            ModelSettingsSection(environment: environment, navigation: navigation)
            MCPSettingsSection(environment: environment, navigation: navigation)
            SyncSettingsSection(environment: environment, navigation: navigation)
            infoSection
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(MaatDesign.Palette.color(.background))
        .task {
            await model.load()
            await model.follow()
        }
    }

    // MARK: Zugriff

    private var accessSection: some View {
        Section {
            ForEach(AppleEntity.allCases, id: \.self) { entity in
                accessRow(entity)
            }
        } header: {
            Text("Zugriff")
        } footer: {
            Text("maat liest und ändert Kalender und Erinnerungen nur mit Vollzugriff.")
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
    }

    @ViewBuilder
    private func accessRow(_ entity: AppleEntity) -> some View {
        let state = model.access[entity] ?? .notDetermined
        VStack(alignment: .leading, spacing: MaatDesign.Spacing.s) {
            HStack(spacing: MaatDesign.Spacing.m) {
                Label(MaatText.entityName(entity), systemImage: Self.symbol(for: entity))
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                Spacer(minLength: MaatDesign.Spacing.s)
                MaatStatusBadge(MaatText.accessState(state), role: Self.role(for: state))
                if state == .notDetermined || state == .writeOnly {
                    Button("Zugriff anfragen") {
                        Task { await model.requestAccess(entity) }
                    }
                    .accessibilityLabel("Zugriff auf \(MaatText.entityName(entity)) anfragen")
                }
            }
            if state == .denied || state == .restricted {
                HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.m) {
                    Text("Der Zugriff ist gesperrt. Freigeben lässt er sich in den Systemeinstellungen unter «Datenschutz & Sicherheit» › «\(MaatText.entityName(entity))».")
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: MaatDesign.Spacing.s)
                    if let url = Self.privacySettingsURL(for: entity) {
                        Button("Systemeinstellungen öffnen") {
                            openURL(url)
                        }
                    }
                }
            }
        }
        .padding(.vertical, MaatDesign.Spacing.xs)
    }

    // MARK: Kalender und Listen

    private var calendarSection: some View {
        Section {
            if model.calendars.isEmpty {
                Text("Keine Kalender oder Listen verfügbar. Mit Vollzugriff zeigt maat sie hier an.")
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            } else {
                ForEach(AppleEntity.allCases, id: \.self) { entity in
                    let group = model.calendars.filter { $0.entity == entity }
                    if !group.isEmpty {
                        Text(entity == .event ? "Kalender" : "Listen")
                            .font(MaatDesign.Typography.caption.weight(.semibold))
                            .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                        ForEach(group) { calendar in
                            calendarRow(calendar)
                        }
                    }
                }
            }
        } header: {
            Text("Kalender und Listen")
        } footer: {
            Text("Termine aus fixen Kalendern verschiebt maat bei einer Umplanung nie.")
                .font(MaatDesign.Typography.caption)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
    }

    private func calendarRow(_ calendar: AppleCalendar) -> some View {
        HStack(spacing: MaatDesign.Spacing.m) {
            Circle()
                .fill(calendar.colorHex.flatMap { MaatDesign.color(hex: $0) } ?? MaatDesign.Palette.color(.border))
                .frame(width: MaatDesign.Spacing.m, height: MaatDesign.Spacing.m)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(calendar.title)
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                Text(calendar.sourceTitle)
                    .font(MaatDesign.Typography.caption)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
            }
            Spacer(minLength: MaatDesign.Spacing.s)
            if !calendar.allowsModifications {
                MaatStatusBadge("schreibgeschützt", systemImage: "lock", role: .textSecondary)
            }
            if calendar.entity == .event {
                Toggle("fix", isOn: fixedBinding(for: calendar.id))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityLabel("\(calendar.title) fix")
            }
        }
    }

    private func fixedBinding(for calendarID: String) -> Binding<Bool> {
        Binding(
            get: { model.fixedCalendarIDs.contains(calendarID) },
            set: { fixed in
                Task { await model.setFixed(calendarID: calendarID, fixed) }
            }
        )
    }

    // MARK: Info

    private var infoSection: some View {
        Section {
            LabeledContent("Version", value: Self.version)
            LabeledContent("Demo-Modus", value: environment.isDemo ? "Ein" : "Aus")
            if let issue = environment.startupIssue {
                MaatNoticeRow(issue, systemImage: "exclamationmark.triangle", role: .conflict)
            }
        } header: {
            Text("Info")
        }
    }

    // MARK: Hilfen

    private static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (short, build) {
        case let (short?, build?):
            return "\(short) (\(build))"
        case let (short?, nil):
            return short
        default:
            return "–"
        }
    }

    private static func symbol(for entity: AppleEntity) -> String {
        switch entity {
        case .event:
            return "calendar"
        case .reminder:
            return "checklist"
        }
    }

    private static func role(for state: AccessState) -> MaatDesign.Role {
        switch state {
        case .fullAccess:
            return .success
        case .denied, .restricted:
            return .conflict
        case .notDetermined, .writeOnly:
            return .textSecondary
        }
    }

    private static func privacySettingsURL(for entity: AppleEntity) -> URL? {
        switch entity {
        case .event:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
        case .reminder:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")
        }
    }
}
