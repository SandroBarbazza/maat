import CoreGraphics

/// Design-Tokens im Code (L8). WP_0001: nur Abstände im 4-pt-Raster; Farben, Typografie
/// und Radien folgen in WP_0007.
public enum MaatDesign {
    public enum Spacing {
        public static let xxs: CGFloat = 4
        public static let xs: CGFloat = 8
        public static let sm: CGFloat = 12
        public static let md: CGFloat = 16
        public static let lg: CGFloat = 24
        public static let xl: CGFloat = 32
    }
}
