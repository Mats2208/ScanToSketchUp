import Foundation

/// Display unit for the UI only. Internal geometry and the `.scanpkg` are always in
/// meters; this affects presentation exclusively.
public enum DisplayUnit: String, CaseIterable, Identifiable, Codable {
    case meters
    case centimeters
    case feetInches

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .meters: return "Metros"
        case .centimeters: return "Centímetros"
        case .feetInches: return "Pies y pulgadas"
        }
    }
}

/// Formats a length given in meters into a chosen display unit. Deterministic and
/// unit-testable (no UI dependency).
public enum UnitFormatter {

    public static func string(meters: Double, unit: DisplayUnit) -> String {
        switch unit {
        case .meters:
            return String(format: "%.2f m", meters)
        case .centimeters:
            return String(format: "%.0f cm", (meters * 100).rounded())
        case .feetInches:
            return feetInches(meters: meters)
        }
    }

    /// A "W × H" pair in the chosen unit.
    public static func dimensions(widthM: Double, heightM: Double, unit: DisplayUnit) -> String {
        "\(string(meters: widthM, unit: unit)) × \(string(meters: heightM, unit: unit))"
    }

    /// Imperial: total inches split into feet and inches, e.g. 4'11".
    static func feetInches(meters: Double) -> String {
        let totalInches = (meters / 0.0254).rounded()
        let feet = Int(totalInches) / 12
        let inches = Int(totalInches) % 12
        if feet == 0 { return "\(inches)\"" }
        return "\(feet)' \(inches)\""
    }
}
