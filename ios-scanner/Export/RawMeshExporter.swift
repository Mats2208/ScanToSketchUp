import Foundation

/// Exports the RAW accumulated LiDAR mesh (every reconstructed triangle) as an ASCII
/// PLY — for debugging why the detector missed/merged something. This is the dense
/// mesh in ARKit world coordinates (Y-up), NOT the clean surface geometry that goes
/// into the `.scanpkg`. Debug/diagnostic only.
public enum RawMeshExporter {

    public static func makePLY(from sample: MeshSample) -> String {
        var lines: [String] = []
        let faces = sample.faces.filter { $0.corners.count == 3 }
        let vertexCount = faces.count * 3

        lines.append("ply")
        lines.append("format ascii 1.0")
        lines.append("comment ScanToSketchUp RAW LiDAR mesh (world coords, Y-up)")
        lines.append("element vertex \(vertexCount)")
        lines.append("property float x")
        lines.append("property float y")
        lines.append("property float z")
        lines.append("element face \(faces.count)")
        lines.append("property list uchar int vertex_indices")
        lines.append("end_header")

        for f in faces {
            for c in f.corners {
                lines.append(String(format: "%.5f %.5f %.5f", c.x, c.y, c.z))
            }
        }
        var idx = 0
        for _ in faces {
            lines.append("3 \(idx) \(idx + 1) \(idx + 2)")
            idx += 3
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func writeTemp(sample: MeshSample, name: String) throws -> URL {
        let safe = name.replacingOccurrences(of: " ", with: "_")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe)-raw.ply")
        try Data(makePLY(from: sample).utf8).write(to: url, options: .atomic)
        return url
    }
}
