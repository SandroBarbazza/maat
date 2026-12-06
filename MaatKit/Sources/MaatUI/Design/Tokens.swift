import CoreGraphics
import SwiftUI
#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Design-Tokens im Code (L8): Systemschrift, Zeiten und Zähler in Monospace-Ziffern,
/// 4-pt-Raster, neutrale Graphitflächen hell und dunkel nach Systemeinstellung, ein Akzent
/// für aktive Zustände und Bernstein für Konflikte. Alle UI-WPs verwenden nur diese Werte.
public enum MaatDesign {
    /// Farbrollen. Jede Rolle hat einen Wert für die helle und einen für die dunkle Darstellung.
    public enum Role: String, CaseIterable, Sendable {
        case background
        case surface
        case surfaceRaised
        case border
        case textPrimary
        case textSecondary
        case accent
        case conflict
        case success
    }

    public enum Palette {
        /// Sechs Hexadezimalziffern ohne «#», z. B. `"007C8A"`.
        public static func hex(_ role: Role, dark: Bool) -> String {
            let pair = values(role)
            return dark ? pair.dark : pair.light
        }

        /// Farbe der Rolle; folgt der Systemdarstellung (hell oder dunkel) ohne Asset-Katalog.
        public static func color(_ role: Role) -> Color {
            let light = PaletteRGB(hex: hex(role, dark: false)) ?? PaletteRGB.fallback
            let dark = PaletteRGB(hex: hex(role, dark: true)) ?? PaletteRGB.fallback
            #if canImport(AppKit)
            let dynamic = NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let value = isDark ? dark : light
                return NSColor(srgbRed: value.red, green: value.green, blue: value.blue, alpha: 1)
            }
            return Color(nsColor: dynamic)
            #elseif canImport(UIKit)
            let dynamic = UIColor { traits in
                let value = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(red: value.red, green: value.green, blue: value.blue, alpha: 1)
            }
            return Color(uiColor: dynamic)
            #else
            return Color(.sRGB, red: light.red, green: light.green, blue: light.blue, opacity: 1)
            #endif
        }

        /// Werte nach WP_0007, hell / dunkel.
        private static func values(_ role: Role) -> (light: String, dark: String) {
            switch role {
            case .background:
                return ("F6F7F8", "111315")
            case .surface:
                return ("FFFFFF", "181B1E")
            case .surfaceRaised:
                return ("EEF0F2", "20242A")
            case .border:
                return ("D5D9DE", "2C3138")
            case .textPrimary:
                return ("14171A", "ECEFF1")
            case .textSecondary:
                return ("5B6570", "9AA4AE")
            case .accent:
                return ("007C8A", "19D3E6")
            case .conflict:
                return ("B26A00", "FFB020")
            case .success:
                return ("1E8E5A", "3DDC97")
            }
        }
    }

    /// Abstände im 4-pt-Raster.
    public enum Spacing {
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
    }

    /// Eckenradien.
    public enum Radius {
        public static let small: CGFloat = 4
        public static let medium: CGFloat = 8
    }

    /// Systemschrift; `timer` mit Monospace-Ziffern für Zeiten und Zähler.
    public enum Typography {
        public static let title: Font = .system(.title2).weight(.semibold)
        public static let heading: Font = .system(.headline)
        public static let body: Font = .system(.body)
        public static let caption: Font = .system(.caption)
        public static let timer: Font = .system(.title3).weight(.medium).monospacedDigit()
    }

    /// Farbe aus einer Hex-Angabe wie `"#1E8E5A"` oder `"1E8E5A"`, z. B. die Kalenderfarbe
    /// aus Apple-Daten. Ungültige Angaben ergeben `nil`.
    public static func color(hex: String) -> Color? {
        guard let value = PaletteRGB(hex: hex) else {
            return nil
        }
        return Color(.sRGB, red: value.red, green: value.green, blue: value.blue, opacity: 1)
    }
}

/// sRGB-Anteile 0…1 aus sechs Hexadezimalziffern.
struct PaletteRGB: Sendable, Equatable {
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat

    static let fallback = PaletteRGB(red: 0.5, green: 0.5, blue: 0.5)

    init(red: CGFloat, green: CGFloat, blue: CGFloat) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") {
            text.removeFirst()
        }
        guard text.utf8.count == 6, let value = UInt32(text, radix: 16) else {
            return nil
        }
        self.red = CGFloat((value >> 16) & 0xFF) / 255
        self.green = CGFloat((value >> 8) & 0xFF) / 255
        self.blue = CGFloat(value & 0xFF) / 255
    }
}
