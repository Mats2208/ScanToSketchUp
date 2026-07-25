import Foundation

/// Per-scan-type capture flow: guidance steps, coverage target and detector
/// tolerances. Until now `ScanType` was pure metadata — every project scanned
/// with the same generic 7 steps and a fixed 12m² target. Pure and testable.
struct ScanFlowProfile {
    var steps: [ScannerModel.GuidanceStep]
    var targetAreaM2: Double
    var detectorTolerances: PlaneDetector.Tolerances

    static func profile(for type: ScanType) -> ScanFlowProfile {
        switch type {
        case .wall:
            // A single wall section: small target, focused steps, and detection
            // tuned to accept one partial wall (half the default minimum area).
            var tol = PlaneDetector.Tolerances()
            tol.minWallArea = 0.5
            tol.wallConnectivityGapM = 1.0
            return ScanFlowProfile(
                steps: [
                    .init(id: 0, text: "Encuadrá la pared completa en cámara."),
                    .init(id: 1, text: "Capturá la unión entre piso y pared."),
                    .init(id: 2, text: "Barré la pared de lado a lado, despacio."),
                    .init(id: 3, text: "Repasá los bordes y el contorno de ventanas/puertas."),
                ],
                targetAreaM2: 6,
                detectorTolerances: tol)

        case .corner:
            // Two walls meeting: bigger target, steps that walk the corner.
            return ScanFlowProfile(
                steps: [
                    .init(id: 0, text: "Apuntá primero al piso frente a la esquina."),
                    .init(id: 1, text: "Capturá la unión piso-pared de un lado."),
                    .init(id: 2, text: "Barré la primera pared hacia la esquina."),
                    .init(id: 3, text: "Cruzá la esquina y barré la segunda pared."),
                    .init(id: 4, text: "Repasá la línea vertical de la esquina."),
                ],
                targetAreaM2: 10,
                detectorTolerances: PlaneDetector.Tolerances())

        case .technical:
            // Pipes/equipment: detection more sensitive to small protruding objects.
            var tol = PlaneDetector.Tolerances()
            tol.minSurfaceArea = 0.1
            tol.proxyPlaneDistance = 0.10
            return ScanFlowProfile(
                steps: [
                    .init(id: 0, text: "Capturá primero la pared o superficie de fondo."),
                    .init(id: 1, text: "Acercate despacio a caños y equipos."),
                    .init(id: 2, text: "Rodeá cada elemento desde varios ángulos."),
                    .init(id: 3, text: "Repasá las conexiones y soportes."),
                ],
                targetAreaM2: 8,
                detectorTolerances: tol)

        case .free:
            // Generic fallback profile. Legacy behavior, verbatim: 7 steps, 12m² target.
            return ScanFlowProfile(
                steps: [
                    .init(id: 0, text: "Apuntá primero al piso."),
                    .init(id: 1, text: "Capturá la unión entre piso y pared."),
                    .init(id: 2, text: "Recorré horizontalmente la pared principal."),
                    .init(id: 3, text: "Capturá los bordes laterales."),
                    .init(id: 4, text: "Si hay esquina, capturá la segunda pared."),
                    .init(id: 5, text: "Capturá la zona superior."),
                    .init(id: 6, text: "Acercate lateralmente a objetos relevantes, sin movimientos bruscos."),
                ],
                targetAreaM2: 12,
                detectorTolerances: PlaneDetector.Tolerances())
        }
    }
}
