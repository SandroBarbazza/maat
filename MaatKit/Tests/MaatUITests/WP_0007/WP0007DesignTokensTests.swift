import CoreGraphics
import Foundation
import Testing
import MaatUI

/// Relative Leuchtdichte und Kontrastverhältnis nach WCAG 2.x, berechnet aus sechsstelligen Hex-Werten.
private enum WP0007Contrast {
    /// Liest «RRGGBB» oder «#RRGGBB» (Gross- oder Kleinschreibung); sonst `nil`.
    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        var text = hex
        if text.hasPrefix("#") {
            text.removeFirst()
        }
        guard text.count == 6, text.allSatisfy(\.isHexDigit), let value = UInt32(text, radix: 16) else {
            return nil
        }
        return (
            Double((value >> 16) & 0xFF) / 255,
            Double((value >> 8) & 0xFF) / 255,
            Double(value & 0xFF) / 255
        )
    }

    static func luminance(_ hex: String) -> Double? {
        guard let (r, g, b) = rgb(hex) else { return nil }
        func linear(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    static func ratio(_ first: String, _ second: String) -> Double? {
        guard let a = luminance(first), let b = luminance(second) else { return nil }
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

@Suite("WP_0007 Design-Tokens", .timeLimit(.minutes(1)))
@MainActor
struct WP0007DesignTokensTests {
    private static let roles: [MaatDesign.Role] = [
        .background, .surface, .surfaceRaised, .border, .textPrimary, .textSecondary, .accent, .conflict, .success,
    ]

    @Test("Role umfasst genau die neun Rollen")
    func rolesAreComplete() {
        #expect(Set(MaatDesign.Role.allCases) == Set(Self.roles))
        #expect(MaatDesign.Role.allCases.count == 9)
    }

    @Test("Jede Rolle hat hell und dunkel einen gültigen sechsstelligen Hex-Wert", arguments: [false, true])
    func everyRoleHasValidHex(dark: Bool) {
        for role in MaatDesign.Role.allCases {
            let hex = MaatDesign.Palette.hex(role, dark: dark)
            #expect(WP0007Contrast.rgb(hex) != nil, "Rolle \(role.rawValue), dunkel: \(dark), Wert «\(hex)»")
        }
    }

    @Test("Text erreicht auf background und surface mindestens 4,5:1", arguments: [false, true])
    func textContrast(dark: Bool) {
        for text in [MaatDesign.Role.textPrimary, .textSecondary] {
            for base in [MaatDesign.Role.background, .surface] {
                let ratio = WP0007Contrast.ratio(
                    MaatDesign.Palette.hex(text, dark: dark), MaatDesign.Palette.hex(base, dark: dark)
                )
                #expect((ratio ?? 0) >= 4.5, "\(text.rawValue) auf \(base.rawValue), dunkel: \(dark)")
            }
        }
    }

    @Test("Akzent, Konflikt und Erfolg erreichen auf background und surface mindestens 3:1", arguments: [false, true])
    func signalContrast(dark: Bool) {
        for signal in [MaatDesign.Role.accent, .conflict, .success] {
            for base in [MaatDesign.Role.background, .surface] {
                let ratio = WP0007Contrast.ratio(
                    MaatDesign.Palette.hex(signal, dark: dark), MaatDesign.Palette.hex(base, dark: dark)
                )
                #expect((ratio ?? 0) >= 3.0, "\(signal.rawValue) auf \(base.rawValue), dunkel: \(dark)")
            }
        }
    }

    @Test("Palette.color liefert für jede Rolle einen Wert ohne Abbruch")
    func colorForEveryRole() {
        for role in MaatDesign.Role.allCases {
            _ = MaatDesign.Palette.color(role)
        }
    }

    @Test("Abstände 4, 8, 12, 16, 24, 32 im 4-pt-Raster")
    func spacing() {
        #expect(MaatDesign.Spacing.xs == 4)
        #expect(MaatDesign.Spacing.s == 8)
        #expect(MaatDesign.Spacing.m == 12)
        #expect(MaatDesign.Spacing.l == 16)
        #expect(MaatDesign.Spacing.xl == 24)
        #expect(MaatDesign.Spacing.xxl == 32)
    }

    @Test("Radien 4 und 8")
    func radius() {
        #expect(MaatDesign.Radius.small == 4)
        #expect(MaatDesign.Radius.medium == 8)
    }
}
