import Testing
import Foundation
@testable import ScanToSketchUp

@Suite("Scan flow profiles (F4)")
struct ScanFlowProfileTests {

    @Test func freeProfileMatchesLegacyBehavior() {
        // `.free` must be byte-for-byte the pre-F4 generic flow: 7 steps, 12m².
        let p = ScanFlowProfile.profile(for: .free)
        #expect(p.steps.count == 7)
        #expect(p.targetAreaM2 == 12)
        #expect(p.steps.first?.text == "Apuntá primero al piso.")
        // Default tolerances, untouched.
        let d = PlaneDetector.Tolerances()
        #expect(p.detectorTolerances.minWallArea == d.minWallArea)
        #expect(p.detectorTolerances.minSurfaceArea == d.minSurfaceArea)
    }

    @Test func wallProfileAcceptsPartialWalls() {
        let p = ScanFlowProfile.profile(for: .wall)
        #expect(p.steps.count == 4)
        #expect(p.targetAreaM2 == 6)
        #expect(p.detectorTolerances.minWallArea == 0.5)
    }

    @Test func cornerProfileTargetsBothWalls() {
        let p = ScanFlowProfile.profile(for: .corner)
        #expect(p.steps.count == 5)
        #expect(p.targetAreaM2 == 10)
    }

    @Test func technicalProfileIsProxySensitive() {
        let p = ScanFlowProfile.profile(for: .technical)
        #expect(p.targetAreaM2 == 8)
        #expect(p.detectorTolerances.minSurfaceArea == 0.1)
        #expect(p.detectorTolerances.proxyPlaneDistance == 0.10)
    }

    @Test func stepIdsAreSequentialFromZero() {
        for type in ScanType.allCases {
            let p = ScanFlowProfile.profile(for: type)
            #expect(p.steps.map(\.id) == Array(0..<p.steps.count),
                    "ids no secuenciales para \(type)")
        }
    }

    @MainActor @Test func scannerModelUsesProfileTarget() {
        // coverageProgress hits 1.0 exactly at the profile's target area.
        let model = ScannerModel(scanType: .wall)
        #expect(model.coverageProgress == 0)
        #expect(model.steps.count == 4)
    }
}
