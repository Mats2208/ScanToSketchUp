import Foundation
#if canImport(ARKit)
import ARKit
#endif
#if canImport(RoomPlan)
import RoomPlan
#endif

/// Explicit LiDAR / scene-reconstruction capability gating. The scanning screen
/// must call this before starting a session and refuse gracefully on unsupported
/// devices (see RISKS.md R4). Building the `.scanpkg` does not require any of this,
/// so the vertical slice runs on the simulator.
public struct DeviceCapabilityService {

    public struct Capabilities {
        public let supportsWorldTracking: Bool
        public let supportsSceneReconstruction: Bool
        /// Apple RoomPlan (`RoomCaptureSession`) — parametric walls/windows/doors/objects.
        /// The preferred interior pipeline; needs a LiDAR device.
        public let supportsRoomPlan: Bool
        public var isScanningSupported: Bool { supportsWorldTracking && supportsSceneReconstruction }
    }

    public init() {}

    public func capabilities() -> Capabilities {
        #if canImport(ARKit)
        let world = ARWorldTrackingConfiguration.isSupported
        let mesh = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        return Capabilities(supportsWorldTracking: world, supportsSceneReconstruction: mesh,
                            supportsRoomPlan: Self.roomPlanSupported)
        #else
        return Capabilities(supportsWorldTracking: false, supportsSceneReconstruction: false,
                            supportsRoomPlan: false)
        #endif
    }

    private static var roomPlanSupported: Bool {
        #if canImport(RoomPlan)
        return RoomCaptureSession.isSupported
        #else
        return false
        #endif
    }

    public var unsupportedMessage: String {
        "Este dispositivo no tiene LiDAR / reconstrucción de escena. El escaneo requiere un iPhone o iPad Pro compatible. Podés seguir creando proyectos y exportar paquetes de ejemplo."
    }
}
