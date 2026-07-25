import Foundation

/// Builds the same wall-corner geometry as the Python fixture, in Swift. Used by
/// the Phase-1 vertical slice to exercise the full export path before ARKit exists.
/// Once the real pipeline lands, `SurfaceBuilder` replaces this producer but feeds
/// the identical `Scene`/`ScanPackageBuilder`.
public enum SyntheticScene {

    public static func wallCorner() -> Scene {
        let surfaces = [
            Surface(id: "wall_main", type: .wall,
                    originM: .zero, normal: Vector3(0, -1, 0),
                    uAxis: .unitX, vAxis: .unitZ,
                    widthM: 4.0, heightM: 2.5, thicknessM: 0.10,
                    source: .measured, confidence: 0.92),
            Surface(id: "floor", type: .floor,
                    originM: .zero, normal: .unitZ,
                    uAxis: .unitX, vAxis: .unitY,
                    widthM: 4.0, heightM: 2.0, thicknessM: 0.0,
                    source: .measured, confidence: 0.88),
            Surface(id: "wall_second", type: .wall,
                    originM: .zero, normal: .unitX,
                    uAxis: .unitY, vAxis: .unitZ,
                    widthM: 2.0, heightM: 2.5, thicknessM: 0.10,
                    source: .measured, confidence: 0.85),
        ]
        let objects = [
            ProxyObject(id: "proxy_001", centerM: Vector3(1.20, 0.18, 1.10),
                        xAxis: .unitX, yAxis: .unitY, zAxis: .unitZ,
                        dimensionsM: Vector3(0.70, 0.18, 1.05),
                        source: .measured, confidence: 0.70),
            ProxyObject(id: "proxy_002", centerM: Vector3(0.35, 0.90, 0.30),
                        xAxis: .unitX, yAxis: .unitY, zAxis: .unitZ,
                        dimensionsM: Vector3(0.40, 0.50, 0.60),
                        source: .measured, confidence: 0.66),
        ]
        return Scene(originM: .zero, surfaces: surfaces, objects: objects)
    }

    /// A default control measurement (main wall width) for the synthetic slice.
    public static func defaultMeasurements() -> Measurements {
        let control = ControlMeasurement(
            id: "ctrl_wall_width", label: "Ancho pared principal", capturedM: 4.02,
            pointAM: Vector3(0, 0, 0.05), pointBM: Vector3(4.02, 0, 0.05))
        let verified = MeasurementEngine.applyReal(control, real: 4.00)
        return Measurements(controls: [verified])
    }
}
