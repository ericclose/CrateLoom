import AppKit
import SwiftUI

/// Centralized visual tokens for CrateLoom's Indigo design system,
/// adaptive to Light and Dark appearances and shared across the main app and Quick Look extension.
public enum CrateLoomTheme {
    private static func adaptiveColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    /// Adaptive indigo accent used for text, icons, and badges (brighter in Dark Mode for WCAG AA contrast).
    public static let brandPrimaryNSColor = adaptiveColor(
        light: NSColor(srgbRed: 0.31, green: 0.35, blue: 0.90, alpha: 1.0),
        dark: NSColor(srgbRed: 0.52, green: 0.58, blue: 1.0, alpha: 1.0)
    )

    public static var brandPrimary: Color { Color(nsColor: brandPrimaryNSColor) }
    public static let brandButtonStart = Color(red: 0.31, green: 0.35, blue: 0.90)
    public static let brandButtonEnd = Color(red: 0.44, green: 0.38, blue: 0.95)

    public static let brandGradient = LinearGradient(
        colors: [brandButtonStart, brandButtonEnd],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    public static var brandTint: Color { brandPrimary.opacity(0.14) }

    public static let canvasNSColor = adaptiveColor(
        light: NSColor(srgbRed: 0.962, green: 0.966, blue: 0.984, alpha: 1.0),
        dark: NSColor(srgbRed: 0.095, green: 0.100, blue: 0.122, alpha: 1.0)
    )

    public static let cardNSColor = adaptiveColor(
        light: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        dark: NSColor(srgbRed: 0.138, green: 0.145, blue: 0.178, alpha: 1.0)
    )

    public static let subtleSurfaceNSColor = adaptiveColor(
        light: NSColor(srgbRed: 0.935, green: 0.941, blue: 0.968, alpha: 1.0),
        dark: NSColor(srgbRed: 0.180, green: 0.190, blue: 0.232, alpha: 1.0)
    )

    public static let tintedSidebarSurfaceNSColor = adaptiveColor(
        light: NSColor(srgbRed: 0.944, green: 0.948, blue: 0.978, alpha: 1.0),
        dark: NSColor(srgbRed: 0.114, green: 0.120, blue: 0.152, alpha: 1.0)
    )

    public static let floatingDockSurfaceNSColor = adaptiveColor(
        light: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.94),
        dark: NSColor(srgbRed: 0.155, green: 0.163, blue: 0.200, alpha: 0.92)
    )

    public static let cardBorderNSColor = adaptiveColor(
        light: NSColor.black.withAlphaComponent(0.06),
        dark: NSColor.white.withAlphaComponent(0.08)
    )

    public static let dividerHairlineNSColor = adaptiveColor(
        light: NSColor.black.withAlphaComponent(0.065),
        dark: NSColor.white.withAlphaComponent(0.07)
    )

    public static var canvasBackground: Color { Color(nsColor: canvasNSColor) }
    public static var cardBackground: Color { Color(nsColor: cardNSColor) }
    public static var subtleSurface: Color { Color(nsColor: subtleSurfaceNSColor) }
    public static var tintedSidebarSurface: Color { Color(nsColor: tintedSidebarSurfaceNSColor) }
    public static var floatingDockSurface: Color { Color(nsColor: floatingDockSurfaceNSColor) }
    public static var cardBorder: Color { Color(nsColor: cardBorderNSColor) }
    public static var dividerHairline: Color { Color(nsColor: dividerHairlineNSColor) }
    public static let cardShadowColor = Color.black.opacity(0.04)
    public static let floatingShadowColor = Color.black.opacity(0.11)

    public static let cornerRadiusCard: CGFloat = 14
    public static let cornerRadiusSheetCard: CGFloat = 16
    public static let cornerRadiusControl: CGFloat = 9
    public static let windowPadding: CGFloat = 20
    public static let cardPadding: CGFloat = 14
    public static let sectionSpacing: CGFloat = 12
}
