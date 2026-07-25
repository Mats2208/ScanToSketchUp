import SwiftUI
import UIKit

/// Central design tokens, now **theme-driven**: `AppColor` / `Radius` / `AppStyle`
/// read from the currently selected `AppTheme`, so the whole app can be re-skinned
/// live from a picker (Perfil → Estilo). This is SwiftUI's idiomatic answer to
/// "Tailwind/Bootstrap": utility tokens + swappable themes, not a component library.

// MARK: - Color helpers

extension Color {
    /// Adaptive color that resolves per light/dark appearance.
    init(light: UInt32, dark: UInt32) {
        self = Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        })
    }
    init(hex: UInt32) { self = Color(uiColor: UIColor(hex: hex)) }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1.0)
    }
}

// MARK: - Theme model

/// How cards read: outlined (hairline), elevated (drop shadow), or flat (nothing).
enum CardStyle { case outlined, elevated, flat }

/// A full visual skin. All fields are appearance-adaptive `Color`s plus a few style
/// switches the core components honor (gradients on/off, card treatment, radii).
struct AppTheme: Identifiable, Equatable {
    let id: String
    let name: String
    let blurb: String

    // Palette
    let accent: Color
    let accentSoft: Color
    let brandStart: Color
    let brandEnd: Color
    let canvas: Color
    let background: Color
    let surface: Color
    let surfaceAlt: Color
    let textPrimary: Color
    let textSecondary: Color
    let separator: Color
    let success: Color
    let warning: Color
    let danger: Color
    let shadow: Color

    // Style switches
    let useGradients: Bool
    let cardStyle: CardStyle
    let radiusHero: CGFloat
    let radiusCard: CGFloat
    let radiusTile: CGFloat
    let radiusControl: CGFloat
    let shadowStrength: Double

    static func == (a: AppTheme, b: AppTheme) -> Bool { a.id == b.id }
}

/// Holds the app's single visual theme. The design language is **Studio** — a soft,
/// airy "designed" look (light-first, generous whitespace, big radii, white cards
/// floating on soft diffuse shadows, pill chips) inspired by modern product UI, not
/// stock iOS. Kept as a small indirection so token accessors resolve from one source.
final class ThemeManager {
    static let shared = ThemeManager()
    let theme: AppTheme = .studio
    private init() {}
}

// MARK: - The theme (Studio — soft product UI)

extension AppTheme {
    /// Studio — light, soft and airy. White cards on a cool off-white canvas with
    /// large radii and soft diffuse shadows (no hairlines), an electric cyan→blue
    /// brand gradient for hero moments, and pill chips. Dark stays clean and deep.
    /// This is the redesign's backbone: every screen reads these tokens.
    static let studio = AppTheme(
        id: "studio", name: "Studio",
        blurb: "Suave y aireado: tarjetas flotantes, esquinas grandes, sombras difusas.",
        accent: Color(light: 0x0EA5C4, dark: 0x38BDF8),
        accentSoft: Color(light: 0xDDF4FB, dark: 0x0E2A38),
        brandStart: Color(light: 0x22C9E8, dark: 0x22D3EE),
        brandEnd: Color(light: 0x3B82F6, dark: 0x60A5FA),
        canvas: Color(light: 0xEDF0F5, dark: 0x0B111C),
        background: Color(light: 0xE6EAF1, dark: 0x080D16),
        surface: Color(light: 0xFFFFFF, dark: 0x161E2E),
        surfaceAlt: Color(light: 0xF4F7FB, dark: 0x1E2838),
        textPrimary: Color(light: 0x141C28, dark: 0xEEF3FA),
        textSecondary: Color(light: 0x69788E, dark: 0x93A4BF),
        separator: Color(light: 0xE7ECF3, dark: 0x24324A),
        success: Color(light: 0x12A150, dark: 0x34D399),
        warning: Color(light: 0xD1841B, dark: 0xF0A94A),
        danger: Color(light: 0xE24545, dark: 0xFB7185),
        // Cool blue-gray shadow on light = soft neumorphic diffusion, not harsh black.
        shadow: Color(light: 0x9AA9C2, dark: 0x000000),
        useGradients: true, cardStyle: .elevated,
        radiusHero: 30, radiusCard: 26, radiusTile: 22, radiusControl: 24,
        shadowStrength: 1.0)

    /// Legacy aliases so any lingering reference keeps compiling.
    static var blueprintPro: AppTheme { studio }
    static var blueprint: AppTheme { studio }
}

// MARK: - Palette (theme-backed)

enum AppColor {
    private static var t: AppTheme { ThemeManager.shared.theme }

    static var accent: Color { t.accent }
    static var accentSoft: Color { t.accentSoft }
    static var brandStart: Color { t.brandStart }
    static var brandEnd: Color { t.brandEnd }
    static var brandGradient: LinearGradient {
        LinearGradient(colors: [t.brandStart, t.brandEnd],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static var background: Color { t.background }
    static var canvas: Color { t.canvas }
    static var surface: Color { t.surface }
    static var surfaceAlt: Color { t.surfaceAlt }

    static var textPrimary: Color { t.textPrimary }
    static var textSecondary: Color { t.textSecondary }
    static var separator: Color { t.separator }

    static var success: Color { t.success }
    static var warning: Color { t.warning }
    static var danger: Color { t.danger }
    static var shadow: Color { t.shadow }

    enum Tone { case neutral, accent, success, warning, danger }
    static func color(_ tone: Tone) -> Color {
        switch tone {
        case .neutral: return textSecondary
        case .accent: return accent
        case .success: return success
        case .warning: return warning
        case .danger: return danger
        }
    }
}

/// Style switches the core components read to honor the active theme.
enum AppStyle {
    private static var t: AppTheme { ThemeManager.shared.theme }
    static var useGradients: Bool { t.useGradients }
    static var cardStyle: CardStyle { t.cardStyle }
    static var shadowStrength: Double { t.shadowStrength }
}

// MARK: - Typography (Inter — a neutral professional grotesk; Dynamic Type)

/// The app uses **Inter** (bundled, `Resources/Fonts`) instead of the system font:
/// a serious, precise, professional typeface (the standard for fintech / pro tools),
/// not the friendly rounded system look. An editorial scale — a strong oversized
/// display, then a clear drop to body. `Font.custom` falls back to system silently if
/// a weight is missing.
enum AppFont {
    private static func inter(_ weight: String, _ size: CGFloat, _ style: Font.TextStyle) -> Font {
        Font.custom("Inter-\(weight)", size: size, relativeTo: style)
    }
    static let display = inter("ExtraBold", 32, .largeTitle)
    static let largeTitle = inter("Bold", 26, .largeTitle)
    static let title = inter("SemiBold", 20, .title2)
    static let headline = inter("SemiBold", 16, .headline)
    static let body = inter("Regular", 16, .body)
    static let callout = inter("Regular", 15, .callout)
    static let subheadline = inter("Medium", 13, .subheadline)
    static let caption = inter("Medium", 12, .caption)
    static let metric = inter("Bold", 22, .title3)
}

// MARK: - Spacing & shape

enum Space {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum Radius {
    private static var t: AppTheme { ThemeManager.shared.theme }
    static var hero: CGFloat { t.radiusHero }
    static var card: CGFloat { t.radiusCard }
    static var tile: CGFloat { t.radiusTile }
    static var control: CGFloat { t.radiusControl }
    static let lg: CGFloat = 22
    static let pill: CGFloat = 999
}

/// Squircle shorthand — the standard rounded surface shape.
func Squircle(_ radius: CGFloat) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
}

// MARK: - Elevation

extension View {
    /// Soft floating shadow — the neumorphic "floating on the canvas" look. A single
    /// tuned shadow (one offscreen pass, not two) so long scrolling lists of cards
    /// stay smooth. Scaled by the theme's shadow strength.
    func floating(_ strength: Double = 1) -> some View {
        let s = strength * AppStyle.shadowStrength
        return shadow(color: AppColor.shadow.opacity(0.17 * s), radius: 18 * s, x: 0, y: 10 * s)
    }

    /// Colored glow — only meaningful in gradient themes; themes with
    /// `useGradients == false` suppress it so the flat looks stay clean.
    func glow(_ tint: Color, strength: Double = 1) -> some View {
        let on = AppStyle.useGradients
        return shadow(color: tint.opacity(on ? 0.30 * strength : 0),
                      radius: on ? 18 * strength : 0, x: 0, y: on ? 8 * strength : 0)
    }
}
