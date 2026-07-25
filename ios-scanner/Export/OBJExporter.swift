import Foundation

/// Exports a `Scene` as a Wavefront OBJ — a plain-text 3D format that opens in macOS
/// Preview/QuickLook and almost any 3D viewer. Handy to *visually compare* a scan
/// without SketchUp. Not part of the `.scanpkg` contract; a convenience side-format.
public enum OBJExporter {

    public static func makeOBJ(from scene: Scene, name: String = "scan") -> String {
        var vertices: [Vector3] = []
        var lines: [String] = ["# ScanToSketchUp OBJ export", "o \(sanitize(name))"]

        func addQuad(_ a: Vector3, _ b: Vector3, _ c: Vector3, _ d: Vector3, group: String) {
            let base = vertices.count
            vertices.append(contentsOf: [a, b, c, d])
            lines.append("g \(group)")
            // OBJ indices are 1-based.
            lines.append("f \(base+1) \(base+2) \(base+3) \(base+4)")
        }

        // Surfaces as oriented rectangles.
        for s in scene.surfaces {
            let o = s.originM
            let u = s.uAxis * s.widthM
            let v = s.vAxis * s.heightM
            addQuad(o, o + u, o + u + v, o + v, group: s.id)
        }

        // Proxy objects as boxes.
        for obj in scene.objects {
            addBox(center: obj.centerM, x: obj.xAxis, y: obj.yAxis, z: obj.zAxis,
                   dims: obj.dimensionsM, group: obj.id, vertices: &vertices, lines: &lines)
        }

        // Emit vertices first (OBJ wants them before faces), then re-emit the file
        // with vertices at the top followed by the recorded faces/groups.
        var out: [String] = ["# ScanToSketchUp OBJ export", "o \(sanitize(name))"]
        for p in vertices { out.append(String(format: "v %.6f %.6f %.6f", p.x, p.y, p.z)) }
        out.append(contentsOf: lines.dropFirst(2))   // skip the duplicate header lines
        return out.joined(separator: "\n") + "\n"
    }

    private static func addBox(center: Vector3, x: Vector3, y: Vector3, z: Vector3,
                               dims: Vector3, group: String,
                               vertices: inout [Vector3], lines: inout [String]) {
        let hx = x * (dims.x / 2), hy = y * (dims.y / 2), hz = z * (dims.z / 2)
        var corners: [Vector3] = []
        for sx in [-1.0, 1.0] { for sy in [-1.0, 1.0] { for sz in [-1.0, 1.0] {
            corners.append(center + hx * sx + hy * sy + hz * sz)
        }}}
        let base = vertices.count
        vertices.append(contentsOf: corners)
        func idx(_ x: Int, _ y: Int, _ z: Int) -> Int { base + 1 + ((x << 2) | (y << 1) | z) }
        let quads = [
            (0,0,0, 1,0,0, 1,1,0, 0,1,0),
            (0,0,1, 0,1,1, 1,1,1, 1,0,1),
            (0,0,0, 0,0,1, 1,0,1, 1,0,0),
            (0,1,0, 1,1,0, 1,1,1, 0,1,1),
            (0,0,0, 0,1,0, 0,1,1, 0,0,1),
            (1,0,0, 1,0,1, 1,1,1, 1,1,0),
        ]
        lines.append("g \(group)")
        for q in quads {
            lines.append("f \(idx(q.0,q.1,q.2)) \(idx(q.3,q.4,q.5)) \(idx(q.6,q.7,q.8)) \(idx(q.9,q.10,q.11))")
        }
    }

    private static func sanitize(_ s: String) -> String {
        s.replacingOccurrences(of: " ", with: "_")
    }

    /// Write the OBJ to a temporary file and return its URL (for sharing).
    public static func writeTemp(scene: Scene, name: String) throws -> URL {
        let safe = sanitize(name)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).obj")
        try Data(makeOBJ(from: scene, name: name).utf8).write(to: url, options: .atomic)
        return url
    }
}
