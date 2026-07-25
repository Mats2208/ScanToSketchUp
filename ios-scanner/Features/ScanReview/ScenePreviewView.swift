import SwiftUI
import SceneKit
import simd

/// Interactive 3D preview of a scanned `Scene`, so the designer can verify scale and
/// orientation before exporting — without leaving the app. Builds a SceneKit scene
/// from the same domain geometry that gets exported (surfaces + proxy boxes).
struct ScenePreviewView: View {
    let scene: Scene
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SceneKitContainer(scene: scene)
                .ignoresSafeArea(edges: .bottom)
                .background(AppColor.canvas.ignoresSafeArea())
                .navigationTitle("Vista previa 3D")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Cerrar") { dismiss() }
                            .font(AppFont.headline)
                    }
                }
        }
    }
}

private struct SceneKitContainer: UIViewRepresentable {
    let scene: Scene

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        // 2X MSAA: on a parametric preview (flat quads/boxes) it's visually on par
        // with 4X while roughly halving the GPU cost of each frame.
        view.antialiasingMode = .multisampling2X
        // v3: match the app's canvas token so the 3D stage reads as part of the app,
        // not a raw SceneKit surface (indigo-tinted near-black in dark, cool off-white in light).
        view.backgroundColor = UIColor { $0.userInterfaceStyle == .dark
            ? UIColor(hex: 0x0E1017) : UIColor(hex: 0xF4F3FB) }
        view.scene = Self.build(from: scene)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {}

    // Map our Z-up right-handed frame to SceneKit's Y-up: (x,y,z) -> (x, z, -y).
    // The same mapping works for directions (it's a fixed rotation, no translation).
    private static func v(_ p: Vector3) -> SCNVector3 {
        SCNVector3(Float(p.x), Float(p.z), Float(-p.y))
    }

    /// An oriented box for a surface: box axes x=uAxis (width), y=vAxis (height),
    /// z=normal (thickness). Basis + center are mapped into SceneKit's frame via `v`.
    private static func orientedBox(center: Vector3, u: Vector3, vAxis: Vector3, n: Vector3,
                                    w: Double, h: Double, t: Double, color: UIColor) -> SCNNode {
        let box = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(t), chamferRadius: 0.003)
        let mat = SCNMaterial()
        mat.diffuse.contents = color
        mat.roughness.contents = 0.85
        mat.metalness.contents = 0.0
        box.materials = [mat]
        let node = SCNNode(geometry: box)
        let ux = v(u), vx = v(vAxis), nx = v(n), c = v(center)
        node.simdTransform = simd_float4x4(
            SIMD4<Float>(ux.x, ux.y, ux.z, 0),
            SIMD4<Float>(vx.x, vx.y, vx.z, 0),
            SIMD4<Float>(nx.x, nx.y, nx.z, 0),
            SIMD4<Float>(c.x, c.y, c.z, 1))
        return node
    }

    private static func build(from scene: Scene) -> SCNScene {
        let scn = SCNScene()
        let root = scn.rootNode
        var mins = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maxs = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        func track(_ p: SCNVector3) {
            mins = min(mins, SIMD3(p.x, p.y, p.z))
            maxs = max(maxs, SIMD3(p.x, p.y, p.z))
        }

        // Surfaces as oriented boxes WITH thickness (not flat quads), so walls read as
        // solid volumes and the model looks architectural under lighting.
        for s in scene.surfaces {
            let center = s.originM + s.uAxis * (s.widthM / 2) + s.vAxis * (s.heightM / 2)
            let thickness = max(s.thicknessM, s.type == .wall ? 0.09 : 0.04)
            let node = orientedBox(center: center, u: s.uAxis, vAxis: s.vAxis, n: s.normal,
                                   w: s.widthM, h: s.heightM, t: thickness,
                                   color: UIColor(SurfaceStyle.tint(id: s.id, type: s.type)))
            root.addChildNode(node)
            [s.originM, s.originM + s.uAxis * s.widthM + s.vAxis * s.heightM].forEach { track(v($0)) }
        }

        // Proxy objects as translucent boxes.
        for o in scene.objects {
            let box = SCNBox(width: CGFloat(o.dimensionsM.x), height: CGFloat(o.dimensionsM.z),
                             length: CGFloat(o.dimensionsM.y), chamferRadius: 0)
            let mat = SCNMaterial()
            mat.diffuse.contents = UIColor.systemOrange.withAlphaComponent(0.35)
            box.materials = [mat]
            let node = SCNNode(geometry: box)
            node.position = v(o.centerM)
            root.addChildNode(node)
            track(node.position)
        }

        Self.addCamera(to: scn, mins: mins, maxs: maxs)
        return scn
    }

    private static func addCamera(to scn: SCNScene, mins: SIMD3<Float>, maxs: SIMD3<Float>) {
        guard mins.x <= maxs.x else { return }
        let center = (mins + maxs) / 2
        let size = maxs - mins
        let maxDim = max(size.x, max(size.y, size.z))
        let dist = max(2.0, maxDim * 1.6)

        let cameraNode = SCNNode()
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.zFar = Double(dist * 6 + 20)
        cameraNode.position = SCNVector3(center.x + dist * 0.7,
                                         center.y + dist * 0.7,
                                         center.z + dist * 1.1)
        let look = SCNLookAtConstraint(target: {
            let n = SCNNode(); n.position = SCNVector3(center.x, center.y, center.z); return n
        }())
        look.isGimbalLockEnabled = true
        cameraNode.constraints = [look]
        scn.rootNode.addChildNode(cameraNode)
    }
}
