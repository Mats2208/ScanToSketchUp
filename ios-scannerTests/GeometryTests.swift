import Testing
import Foundation
@testable import ScanToSketchUp

@Suite("Vector3 math")
struct Vector3Tests {

    @Test func normalizationProducesUnitLength() {
        let v = Vector3(3, 0, 4)
        let n = v.normalized()
        #expect(abs(n.length - 1.0) < 1e-9)
        #expect(abs(n.x - 0.6) < 1e-9)
        #expect(abs(n.z - 0.8) < 1e-9)
    }

    @Test func degenerateVectorStaysStable() {
        let v = Vector3.zero.normalized()
        #expect(v == .zero)
    }

    @Test func crossProductIsRightHanded() {
        let c = Vector3.unitX.cross(.unitY)
        #expect(c == .unitZ)
    }

    @Test func dotAndOrthogonality() {
        #expect(Vector3.unitX.dot(.unitY) == 0)
        #expect(Vector3.unitX.isOrthogonal(to: .unitZ))
    }

    @Test func codableRoundTripsAsArray() throws {
        let v = Vector3(1.5, -2.0, 3.25)
        let data = try JSONEncoder().encode(v)
        let json = String(decoding: data, as: UTF8.self)
        #expect(json == "[1.5,-2,3.25]")
        let back = try JSONDecoder().decode(Vector3.self, from: data)
        #expect(back == v)
    }
}

@Suite("Coordinate normalization")
struct CoordinateNormalizerTests {

    @Test func builtBasisIsOrthonormalRightHanded() {
        // Wall running along a tilted horizontal direction; up is +Z.
        let basis = CoordinateNormalizer.makeBasis(
            origin: Vector3(1, 2, 3),
            wallHorizontal: Vector3(1, 1, 0.2),  // has a small vertical component
            up: .unitZ)
        let normalizer = CoordinateNormalizer(basis: basis)
        #expect(normalizer.isValid())
        // X must be horizontal (no z component after projection).
        #expect(abs(basis.xAxis.z) < 1e-9)
    }

    @Test func pointMapsOriginToZero() {
        let basis = CoordinateNormalizer.makeBasis(
            origin: Vector3(5, 5, 0), wallHorizontal: .unitX, up: .unitZ)
        let n = CoordinateNormalizer(basis: basis)
        let mapped = n.point(Vector3(5, 5, 0))
        #expect(mapped.length < 1e-9)
    }

    @Test func identityBasisPreservesCoordinates() {
        let basis = CoordinateNormalizer.Basis(
            origin: .zero, xAxis: .unitX, yAxis: .unitY, zAxis: .unitZ)
        let n = CoordinateNormalizer(basis: basis)
        let p = Vector3(1.2, 3.4, 5.6)
        #expect(n.point(p) == p)
        #expect(n.direction(p) == p)
    }
}

@Suite("Measurement engine")
struct MeasurementEngineTests {

    @Test func percentAndAbsoluteError() {
        #expect(abs(MeasurementEngine.absoluteError(captured: 4.02, real: 4.0) - 0.02) < 1e-9)
        #expect(abs(MeasurementEngine.percentError(captured: 4.02, real: 4.0) - 0.5) < 1e-9)
    }

    @Test func correctionFactor() {
        #expect(abs(MeasurementEngine.correctionFactor(captured: 2.0, real: 2.2) - 1.1) < 1e-9)
    }

    @Test func verificationWithinTolerance() {
        #expect(MeasurementEngine.verificationStatus(captured: 4.02, real: 4.0) == .verified)
        #expect(MeasurementEngine.verificationStatus(captured: 4.20, real: 4.0) == .failed)
    }

    @Test func applyRealFillsDerivedFields() {
        let c = ControlMeasurement(id: "c1", label: "w", capturedM: 4.02)
        let out = MeasurementEngine.applyReal(c, real: 4.0)
        #expect(out.realM == 4.0)
        #expect(out.verificationStatus == .verified)
        #expect(out.percentError != nil)
    }
}
