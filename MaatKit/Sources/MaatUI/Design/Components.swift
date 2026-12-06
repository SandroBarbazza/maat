import SwiftUI

/// Kopf eines Abschnitts: Titel in `Typography.heading`, optional mit Symbol und Zusatz rechts.
public struct MaatSectionHeader<Trailing: View>: View {
    private let title: String
    private let systemImage: String?
    private let trailing: Trailing

    public init(_ title: String, systemImage: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.systemImage = systemImage
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: MaatDesign.Spacing.s) {
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(MaatDesign.Typography.heading)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            Spacer(minLength: MaatDesign.Spacing.s)
            trailing
        }
    }
}

extension MaatSectionHeader where Trailing == EmptyView {
    public init(_ title: String, systemImage: String? = nil) {
        self.init(title, systemImage: systemImage) { EmptyView() }
    }
}

/// Kleines Kennzeichen für einen Zustand, z. B. «Demo», «schreibgeschützt» oder «Konflikt».
/// Die Rolle bestimmt die Farbe; sinnvoll sind `accent`, `conflict`, `success` und `textSecondary`.
public struct MaatStatusBadge: View {
    private let text: String
    private let systemImage: String?
    private let role: MaatDesign.Role

    public init(_ text: String, systemImage: String? = nil, role: MaatDesign.Role = .textSecondary) {
        self.text = text
        self.systemImage = systemImage
        self.role = role
    }

    public var body: some View {
        HStack(spacing: MaatDesign.Spacing.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
            }
            Text(text)
        }
        .font(MaatDesign.Typography.caption.weight(.semibold))
        .foregroundStyle(MaatDesign.Palette.color(role))
        .padding(.horizontal, MaatDesign.Spacing.s)
        .padding(.vertical, MaatDesign.Spacing.xs)
        .overlay(
            RoundedRectangle(cornerRadius: MaatDesign.Radius.small)
                .stroke(MaatDesign.Palette.color(role), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}

/// Eine Zeile mit Symbol und kurzem Hinweistext, optional mit einer Handlung rechts.
public struct MaatNoticeRow<Action: View>: View {
    private let text: String
    private let systemImage: String
    private let role: MaatDesign.Role
    private let action: Action

    public init(_ text: String, systemImage: String, role: MaatDesign.Role = .conflict, @ViewBuilder action: () -> Action) {
        self.text = text
        self.systemImage = systemImage
        self.role = role
        self.action = action()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: MaatDesign.Spacing.s) {
            Image(systemName: systemImage)
                .foregroundStyle(MaatDesign.Palette.color(role))
                .accessibilityHidden(true)
            Text(text)
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: MaatDesign.Spacing.s)
            action
        }
    }
}

extension MaatNoticeRow where Action == EmptyView {
    public init(_ text: String, systemImage: String, role: MaatDesign.Role = .conflict) {
        self.init(text, systemImage: systemImage, role: role) { EmptyView() }
    }
}

/// Inhalt eines noch nicht umgesetzten Bereichs: Bereichstitel und «Noch nicht verfügbar».
public struct MaatPlaceholder: View {
    private let title: String
    private let systemImage: String

    public init(title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    public var body: some View {
        VStack(spacing: MaatDesign.Spacing.m) {
            Image(systemName: systemImage)
                .font(MaatDesign.Typography.title)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
                .accessibilityHidden(true)
            Text(title)
                .font(MaatDesign.Typography.title)
                .foregroundStyle(MaatDesign.Palette.color(.textPrimary))
            Text("Noch nicht verfügbar")
                .font(MaatDesign.Typography.body)
                .foregroundStyle(MaatDesign.Palette.color(.textSecondary))
        }
        .padding(MaatDesign.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Fläche mit Rand und mittlerem Radius aus den Tokens, z. B. für Karten und Gruppen.
    public func maatSurface(_ role: MaatDesign.Role = .surface) -> some View {
        background(
            RoundedRectangle(cornerRadius: MaatDesign.Radius.medium)
                .fill(MaatDesign.Palette.color(role))
        )
        .overlay(
            RoundedRectangle(cornerRadius: MaatDesign.Radius.medium)
                .stroke(MaatDesign.Palette.color(.border), lineWidth: 1)
        )
    }
}

/// Trennlinie in der Randfarbe der Tokens.
public struct MaatSeparator: View {
    public enum Direction: Sendable {
        case horizontal
        case vertical
    }

    private let direction: Direction

    public init(_ direction: Direction = .horizontal) {
        self.direction = direction
    }

    public var body: some View {
        switch direction {
        case .horizontal:
            Rectangle()
                .fill(MaatDesign.Palette.color(.border))
                .frame(height: 1)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        case .vertical:
            Rectangle()
                .fill(MaatDesign.Palette.color(.border))
                .frame(width: 1)
                .frame(maxHeight: .infinity)
                .accessibilityHidden(true)
        }
    }
}
