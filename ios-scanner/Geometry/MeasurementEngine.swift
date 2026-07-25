import Foundation

/// Deterministic math for manual control measurements and scale verification.
/// No ARKit dependency; fully unit-testable.
public enum MeasurementEngine {

    /// Default acceptance tolerance for a control measurement (fraction, e.g. 0.01 = 1%).
    public static let defaultToleranceFraction = 0.01

    public static func absoluteError(captured: Double, real: Double) -> Double {
        abs(captured - real)
    }

    /// Signed percent error: 100 * (captured - real) / real.
    public static func percentError(captured: Double, real: Double) -> Double {
        guard real != 0 else { return .nan }
        return 100.0 * (captured - real) / real
    }

    /// Multiply captured by this to reach real.
    public static func correctionFactor(captured: Double, real: Double) -> Double {
        guard captured != 0 else { return .nan }
        return real / captured
    }

    public static func verificationStatus(captured: Double, real: Double,
                                          toleranceFraction: Double = defaultToleranceFraction) -> VerificationStatus {
        let pct = abs(percentError(captured: captured, real: real))
        return pct <= toleranceFraction * 100.0 ? .verified : .failed
    }

    /// Return a copy of `control` with `realM` applied and derived fields filled in.
    public static func applyReal(_ control: ControlMeasurement, real: Double,
                                 toleranceFraction: Double = defaultToleranceFraction) -> ControlMeasurement {
        var c = control
        c.realM = real
        c.absoluteErrorM = absoluteError(captured: c.capturedM, real: real)
        c.percentError = percentError(captured: c.capturedM, real: real)
        c.verificationStatus = verificationStatus(captured: c.capturedM, real: real,
                                                  toleranceFraction: toleranceFraction)
        return c
    }

    /// Build a global scale correction record. Requires an explicit `confirmedBy`;
    /// scale is never corrected silently (see RISKS.md R2).
    public static func makeScaleCorrection(original: Double, real: Double,
                                           confirmedBy: String, confirmedAt: String,
                                           applied: Bool) -> ScaleCorrection {
        ScaleCorrection(
            originalValueM: original,
            realValueM: real,
            correctionFactor: correctionFactor(captured: original, real: real),
            confirmedBy: confirmedBy,
            confirmedAt: confirmedAt,
            applied: applied
        )
    }
}
