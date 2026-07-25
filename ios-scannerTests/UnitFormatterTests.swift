import Testing
@testable import ScanToSketchUp

@Suite("Unit formatting")
struct UnitFormatterTests {

    @Test func meters() {
        #expect(UnitFormatter.string(meters: 1.0, unit: .meters) == "1.00 m")
        #expect(UnitFormatter.string(meters: 2.5, unit: .meters) == "2.50 m")
        #expect(UnitFormatter.string(meters: 4.82, unit: .meters) == "4.82 m")
    }

    @Test func centimeters() {
        #expect(UnitFormatter.string(meters: 1.0, unit: .centimeters) == "100 cm")
        #expect(UnitFormatter.string(meters: 0.10, unit: .centimeters) == "10 cm")
        #expect(UnitFormatter.string(meters: 2.5, unit: .centimeters) == "250 cm")
    }

    @Test func feetInches() {
        // 1 inch = 0.0254 m
        #expect(UnitFormatter.string(meters: 0.0254, unit: .feetInches) == "1\"")
        // 1 m ≈ 39.37 in → 3' 3"
        #expect(UnitFormatter.string(meters: 1.0, unit: .feetInches) == "3' 3\"")
        // 2.5 m ≈ 98.4 in → 8' 2"
        #expect(UnitFormatter.string(meters: 2.5, unit: .feetInches) == "8' 2\"")
    }

    @Test func dimensionsPair() {
        #expect(UnitFormatter.dimensions(widthM: 4.0, heightM: 2.5, unit: .meters) == "4.00 m × 2.50 m")
    }
}
