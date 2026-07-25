import Foundation

/// Fits an oriented bounding box (OBB) to a furniture cluster: PCA on the
/// horizontal projection of the face centroids (area-weighted) picks the box's
/// yaw, extents come from robust percentiles along the resulting axes. Gravity
/// stays the third axis — furniture is upright, so only the yaw is unknown.
///
/// This brings the mesh pipeline up to par with RoomPlan, which already emits
/// oriented boxes: `ProxyObject.xAxis/yAxis/zAxis` exist in the schema since
/// day one, the mesh path just always filled them with the identity.
public struct OrientedBoxFitter {

    /// Robust extent percentile (mirrors `SurfaceBuilder.extentPercentile`).
    public var extentPercentile: Double = 0.005
    /// Eigenvalue ratio under which the horizontal footprint is too round/square
    /// for PCA to give a stable yaw — fall back to the caller-provided axis.
    public var degenerateRatio: Double = 1.15

    public init() {}

    public struct Box {
        public var centerM: Vector3
        public var xAxis: Vector3
        public var yAxis: Vector3
        public var zAxis: Vector3
        public var dimensionsM: Vector3
    }

    /// - Parameters:
    ///   - faces: the cluster (already in EXPORT space, Z-up).
    ///   - fallbackXAxis: in-plane axis used when the footprint is degenerate
    ///     (e.g. the main wall's uAxis, so square objects align with the room).
    public func fit(_ faces: [MeshFace], fallbackXAxis: Vector3 = .unitX) -> Box? {
        guard !faces.isEmpty else { return nil }

        // Area-weighted horizontal centroid.
        var totalArea = 0.0
        var mean = Vector3.zero
        for f in faces {
            totalArea += f.area
            mean = mean + f.centroid * f.area
        }
        guard totalArea > 0 else { return nil }
        mean = mean * (1.0 / totalArea)

        // 2×2 covariance of the horizontal (x,y) footprint, area-weighted.
        var cxx = 0.0, cyy = 0.0, cxy = 0.0
        for f in faces {
            let dx = f.centroid.x - mean.x
            let dy = f.centroid.y - mean.y
            cxx += f.area * dx * dx
            cyy += f.area * dy * dy
            cxy += f.area * dx * dy
        }
        cxx /= totalArea; cyy /= totalArea; cxy /= totalArea

        // Principal axis in closed form; eigenvalues for the degeneracy check.
        let theta = 0.5 * atan2(2 * cxy, cxx - cyy)
        let tr = cxx + cyy
        let det = cxx * cyy - cxy * cxy
        let disc = max(0, tr * tr / 4 - det).squareRoot()
        let l1 = tr / 2 + disc, l2 = tr / 2 - disc

        var xAxis: Vector3
        if l2 <= 1e-12 || l1 / max(l2, 1e-12) >= degenerateRatio {
            xAxis = Vector3(cos(theta), sin(theta), 0)
        } else {
            // Near-isotropic footprint: yaw is noise — align with the room.
            xAxis = Vector3(fallbackXAxis.x, fallbackXAxis.y, 0).normalized()
            if xAxis.length < 0.5 { xAxis = .unitX }
        }
        let zAxis = Vector3.unitZ
        let yAxis = zAxis.cross(xAxis).normalized()

        // Robust extents along the fitted axes, over ALL corners.
        var us: [Double] = [], vs: [Double] = [], ws: [Double] = []
        for f in faces {
            for c in f.corners {
                us.append(c.dot(xAxis))
                vs.append(c.dot(yAxis))
                ws.append(c.dot(zAxis))
            }
        }
        guard !us.isEmpty else { return nil }
        let u0 = percentile(us, extentPercentile), u1 = percentile(us, 1 - extentPercentile)
        let v0 = percentile(vs, extentPercentile), v1 = percentile(vs, 1 - extentPercentile)
        let w0 = percentile(ws, extentPercentile), w1 = percentile(ws, 1 - extentPercentile)

        let dims = Vector3(u1 - u0, v1 - v0, w1 - w0)
        let center = xAxis * ((u0 + u1) / 2) + yAxis * ((v0 + v1) / 2)
            + zAxis * ((w0 + w1) / 2)

        return Box(centerM: center, xAxis: xAxis, yAxis: yAxis, zAxis: zAxis,
                   dimensionsM: dims)
    }
}
