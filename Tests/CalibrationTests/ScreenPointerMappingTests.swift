import CoreGraphics
import XCTest
@testable import CalibrationCore

final class ScreenPointerMappingTests: XCTestCase {
    func testInverseCoordinatesWithCenteredIndependentAxesOnExtendedDisplay() {
        let mapping = ScreenPointerMapping(screen: CGRect(x: 1800, y: 40, width: 1920, height: 1080),
                                           horizontal: 0.75, vertical: 0.8, centered: true)
        XCTAssertEqual(mapping.uncorrectedPoint(mapping.picture.origin), mapping.source.origin)
        XCTAssertEqual(mapping.uncorrectedPoint(CGPoint(x: mapping.picture.midX, y: mapping.picture.midY)),
                       CGPoint(x: mapping.source.midX, y: mapping.source.midY))
        let upperRight = mapping.uncorrectedPoint(CGPoint(x: mapping.picture.maxX, y: mapping.picture.minY))
        XCTAssertEqual(upperRight.x, mapping.source.maxX, accuracy: 0.001)
        XCTAssertEqual(upperRight.y, mapping.source.minY, accuracy: 0.001)
    }

    func testTwoPointAlignmentCorrectsBothOriginAndScale() throws {
        let baseline = ScreenPointerMapping(screen: CGRect(x: 0, y: 0, width: 1800, height: 1080),
                                            horizontal: 0.75, vertical: 1, centered: true)
        let a = CGPoint(x: 500, y: 300)
        let b = CGPoint(x: 1300, y: 800)
        let actualA = CGPoint(x: 590, y: 305)
        let actualB = CGPoint(x: 1194, y: 803)
        let aligned = try XCTUnwrap(baseline.aligning(source: a, to: actualA, source: b, to: actualB))
        XCTAssertEqual(aligned.uncorrectedPoint(actualA).x, a.x, accuracy: 0.0001)
        XCTAssertEqual(aligned.uncorrectedPoint(actualB).y, b.y, accuracy: 0.0001)
        XCTAssertNil(baseline.aligning(source: a, to: actualB, source: b, to: actualA))
    }

    func testLeftAlignedWidthOnly() {
        let mapping = ScreenPointerMapping(screen: CGRect(x: 0, y: 0, width: 1800, height: 1169),
                                           horizontal: 0.75, vertical: 1, centered: false)
        XCTAssertEqual(mapping.uncorrectedPoint(CGPoint(x: 675, y: 400)), CGPoint(x: 900, y: 400))
    }

    func testSavedAlignmentFollowsPresetRatioAndRespectsAxisChange() throws {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let reference = ScreenPointerMapping(screen: screen, horizontal: 0.75, vertical: 1, centered: true)
        let fitted = try XCTUnwrap(reference.aligning(source: CGPoint(x: 0, y: 0), to: CGPoint(x: 223, y: 1),
                                                       source: CGPoint(x: 1800, y: 1169), to: CGPoint(x: 1570, y: 1170)))
        let preset = ScreenPointerMapping(screen: screen, horizontal: 0.75025, vertical: 0.9, centered: true)
        let mapped = preset.applyingAlignment(measured: fitted, reference: reference)
        XCTAssertEqual(mapped.picture.width, preset.picture.width * 1347 / 1350, accuracy: 0.001)
        XCTAssertEqual(mapped.picture.midX - preset.picture.midX, -3.5, accuracy: 0.001)
        XCTAssertEqual(mapped.picture.origin.y, preset.picture.origin.y, accuracy: 0.001)
        XCTAssertEqual(mapped.picture.height, preset.picture.height, accuracy: 0.001)
    }
}
