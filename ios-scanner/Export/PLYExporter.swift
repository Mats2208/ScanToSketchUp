import Foundation

/// Builds an ASCII PLY reference mesh from a `Scene`, in the same Z-up meters frame.
/// Mirrors `scripts/scanpkg_lib.py::build_ply` so the Swift and Python producers agree.
public enum PLYExporter {

    public static func makePLY(from scene: Scene) -> String {
        var vertices: [Vector3] = []
        var faces: [(Int, Int, Int)] = []

        func addQuad(_ corners: [Vector3]) {
            let base = vertices.count
            vertices.append(contentsOf: corners)
            faces.append((base + 0, base + 1, base + 2))
            faces.append((base + 0, base + 2, base + 3))
        }

        func rectCorners(origin: Vector3, u: Vector3, v: Vector3, w: Double, h: Double) -> [Vector3] {
            let uu = u * w, vv = v * h
            return [origin, origin + uu, origin + uu + vv, origin + vv]
        }

        func addBox(center: Vector3, x: Vector3, y: Vector3, z: Vector3, dims: Vector3) {
            let base = vertices.count
            let hx = x * (dims.x / 2), hy = y * (dims.y / 2), hz = z * (dims.z / 2)
            // Corner ordering matches Python: iterate sx, sy, sz in {-1,1}.
            var corners: [Vector3] = []
            for sx in [-1.0, 1.0] {
                for sy in [-1.0, 1.0] {
                    for sz in [-1.0, 1.0] {
                        corners.append(center + hx * sx + hy * sy + hz * sz)
                    }
                }
            }
            vertices.append(contentsOf: corners)
            // index by (sx,sy,sz) bit order b2b1b0
            func idx(_ sx: Int, _ sy: Int, _ sz: Int) -> Int {
                let bx = sx > 0 ? 1 : 0, by = sy > 0 ? 1 : 0, bz = sz > 0 ? 1 : 0
                return base + (bx << 2 | by << 1 | bz)
            }
            let quads: [[(Int, Int, Int)]] = [
                [(-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1)],
                [(-1, -1, 1), (-1, 1, 1), (1, 1, 1), (1, -1, 1)],
                [(-1, -1, -1), (-1, -1, 1), (1, -1, 1), (1, -1, -1)],
                [(-1, 1, -1), (1, 1, -1), (1, 1, 1), (-1, 1, 1)],
                [(-1, -1, -1), (-1, 1, -1), (-1, 1, 1), (-1, -1, 1)],
                [(1, -1, -1), (1, -1, 1), (1, 1, 1), (1, 1, -1)],
            ]
            for q in quads {
                let a = idx(q[0].0, q[0].1, q[0].2)
                let b = idx(q[1].0, q[1].1, q[1].2)
                let c = idx(q[2].0, q[2].1, q[2].2)
                let d = idx(q[3].0, q[3].1, q[3].2)
                faces.append((a, b, c))
                faces.append((a, c, d))
            }
        }

        for s in scene.surfaces {
            addQuad(rectCorners(origin: s.originM, u: s.uAxis, v: s.vAxis, w: s.widthM, h: s.heightM))
        }
        for o in scene.objects {
            addBox(center: o.centerM, x: o.xAxis, y: o.yAxis, z: o.zAxis, dims: o.dimensionsM)
        }

        var lines: [String] = [
            "ply",
            "format ascii 1.0",
            "comment ScanToSketchUp reference_mesh \(ScanPkg.formatVersion)",
            "element vertex \(vertices.count)",
            "property float x",
            "property float y",
            "property float z",
            "element face \(faces.count)",
            "property list uchar int vertex_indices",
            "end_header",
        ]
        for v in vertices {
            lines.append(String(format: "%.6f %.6f %.6f", v.x, v.y, v.z))
        }
        for f in faces {
            lines.append("3 \(f.0) \(f.1) \(f.2)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
