import SwiftUI

/// Per-scan-type accent colors — a small, semantic palette (not a rainbow) that
/// gives each category its own identity in tiles, cards and headers.
extension ScanType {
    var tint: Color {
        switch self {
        case .wall: return Color(light: 0x2F5BEA, dark: 0x6E8BFF)      // blue
        case .corner: return Color(light: 0x7C4DFF, dark: 0xA98BFF)    // violet
        case .technical: return Color(light: 0x0E9E8E, dark: 0x3AD6C2) // teal
        case .free: return Color(light: 0xF2913D, dark: 0xF8B267)      // amber
        }
    }
    var tintSoft: Color { tint.opacity(0.16) }

    /// v2: each type gets a two-stop analogous gradient (its tint flowing into a
    /// neighboring hue — never a rainbow). Used on hero cards, type tiles and the
    /// scanner's coverage ring.
    private var gradientEnd: Color {
        switch self {
        case .wall: return Color(light: 0x22B8E6, dark: 0x5AD1F5)      // blue → cyan
        case .corner: return Color(light: 0xC44BE0, dark: 0xD98BF0)    // violet → magenta
        case .technical: return Color(light: 0x2FB35C, dark: 0x5FDB8B) // teal → green
        case .free: return Color(light: 0xF25C4D, dark: 0xF88B72)      // amber → coral
        }
    }

    var gradient: LinearGradient {
        LinearGradient(colors: [tint, gradientEnd],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// Angular variant for progress rings.
    var angularGradient: AngularGradient {
        AngularGradient(colors: [tint, gradientEnd, tint], center: .center,
                        startAngle: .degrees(-90), endAngle: .degrees(270))
    }
}

/// Accent color for a detected surface, by semantic id/type.
enum SurfaceStyle {
    static func tint(id: String, type: SurfaceType) -> Color {
        switch id {
        case "wall_main": return Color(light: 0x2F5BEA, dark: 0x6E8BFF)
        case "wall_second": return Color(light: 0x7C4DFF, dark: 0xA98BFF)
        case "floor": return Color(light: 0x0E9E8E, dark: 0x3AD6C2)
        case "ceiling": return Color(light: 0xF2913D, dark: 0xF8B267)
        default:
            switch type {
            case .wall: return Color(light: 0x2F5BEA, dark: 0x6E8BFF)
            case .floor: return Color(light: 0x0E9E8E, dark: 0x3AD6C2)
            case .ceiling: return Color(light: 0xF2913D, dark: 0xF8B267)
            case .surface: return AppColor.textSecondary
            }
        }
    }
}
