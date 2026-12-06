import MaatCore
import SwiftUI

/// Seitenleiste: Heute, Woche, Kanban, Bereiche mit «+», Einstellungen; darunter der Zähler
/// ausstehender Vorschläge, ein Klick blendet die Chat-Spalte ein.
struct ShellSidebar: View {
    let shell: ShellModel
    let navigation: NavigationModel

    var body: some View {
        List(selection: selection) {
            Section {
                Label("Heute", systemImage: "sun.max")
                    .tag(Optional(AppRoute.today))
                Label("Woche", systemImage: "calendar")
                    .tag(Optional(AppRoute.week))
                Label("Kanban", systemImage: "rectangle.split.3x1")
                    .tag(Optional(AppRoute.kanban))
            }

            Section {
                ForEach(shell.areas, id: \.id) { area in
                    Label(area.name.isEmpty ? "Ohne Namen" : area.name, systemImage: "folder")
                        .tag(Optional(AppRoute.area(area.id)))
                }
                if shell.areas.isEmpty {
                    Text("Noch keine Bereiche")
                        .font(MaatDesign.Typography.caption)
                        .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                }
            } header: {
                HStack(spacing: MaatDesign.Spacing.s) {
                    Text("Bereiche")
                    Spacer(minLength: MaatDesign.Spacing.s)
                    Button("Neuer Bereich", systemImage: "plus") {
                        Task { await shell.addArea() }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Neuer Bereich")
                }
            }

            Section {
                Label("Einstellungen", systemImage: "gearshape")
                    .tag(Optional(AppRoute.settings))
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if shell.pendingProposalCount > 0 {
                pendingButton
            }
        }
    }

    private var selection: Binding<AppRoute?> {
        Binding(
            get: { navigation.route },
            set: { route in
                if let route {
                    navigation.show(route)
                }
            }
        )
    }

    private var pendingButton: some View {
        Button {
            navigation.isChatVisible = true
        } label: {
            HStack(spacing: MaatDesign.Spacing.s) {
                Image(systemName: "tray.full")
                    .foregroundStyle(MaatDesign.Palette.color(.accent))
                    .accessibilityHidden(true)
                Text(shell.pendingProposalCount == 1 ? "Vorschlag wartet" : "Vorschläge warten")
                    .font(MaatDesign.Typography.body)
                    .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                Spacer(minLength: MaatDesign.Spacing.s)
                Text("\(shell.pendingProposalCount)")
                    .font(MaatDesign.Typography.body.monospacedDigit().weight(.semibold))
                    .foregroundStyle(MaatDesign.Palette.color(.accent))
            }
            .padding(.horizontal, MaatDesign.Spacing.m)
            .padding(.vertical, MaatDesign.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .maatSurface(.surfaceRaised)
        }
        .buttonStyle(.plain)
        .padding(MaatDesign.Spacing.s)
        .help("Chat-Spalte mit den Vorschlägen einblenden")
        .accessibilityLabel(
            shell.pendingProposalCount == 1
                ? "1 Vorschlag wartet, Chat einblenden"
                : "\(shell.pendingProposalCount) Vorschläge warten, Chat einblenden"
        )
    }
}
