import CoreGraphics
import XCTest
@testable import CalibrationCore

final class ScreenSqueezeGeometryTests: XCTestCase {
    func testCenteredPassMapsBothScreenEdgesToEqualGutters() throws {
        let screen = CGRect(x: 240, y: 40, width: 1800, height: 1169)
        for ratio in [0.60, 0.75, 0.90, 0.95] {
            let layout = ScreenSqueezeGeometry(screen: screen, widthRatio: ratio, centered: true, backingScale: 2)
            let second = try XCTUnwrap(layout.secondPass)
            let inputRight = screen.minX + screen.width * layout.firstRatio
            let outputLeft = second.frame.minX + (screen.minX - second.frame.minX) * second.ratios.width
            let outputRight = second.frame.minX + (inputRight - second.frame.minX) * second.ratios.width

            XCTAssertEqual((outputLeft + outputRight) / 2, screen.midX, accuracy: 0.0001)
            XCTAssertEqual(outputRight - outputLeft, screen.width * ratio, accuracy: 0.0001)
            XCTAssertEqual(layout.leftMatte.width, layout.rightMatte.width, accuracy: 0.5001)
            XCTAssertEqual(second.frame.height, screen.height)
        }
    }

    func testCenteredAxesHaveIndependentScaleAndOrigin() throws {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let layout = ScreenSqueezeGeometry(screen: screen, widthRatio: 0.77, heightRatio: 1.12,
                                           centered: true, backingScale: 2)
        let second = try XCTUnwrap(layout.secondPass)
        XCTAssertEqual(layout.firstPass.ratios.width * second.ratios.width, 0.77, accuracy: 0.0001)
        XCTAssertEqual(layout.firstPass.ratios.height * second.ratios.height, 1.12, accuracy: 0.0001)
        let x = second.frame.minX + (layout.firstPass.frame.minX * (1 - layout.firstPass.ratios.width) - second.frame.minX) * second.ratios.width
        let firstTop = screen.maxY - layout.firstPass.frame.maxY
        let secondTop = screen.maxY - second.frame.maxY
        let y = secondTop + (firstTop * (1 - layout.firstPass.ratios.height) - secondTop) * second.ratios.height
        XCTAssertEqual(x, screen.width * (1 - 0.77) / 2, accuracy: 0.0001)
        XCTAssertEqual(y, screen.height * (1 - 1.12) / 2, accuracy: 0.0001)
    }

    func testCropChangesOnlyTheVisibleAperture() throws {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let original = ScreenSqueezeGeometry(screen: screen, widthRatio: 0.75, centered: true, backingScale: 2)
        let cropped = ScreenSqueezeGeometry(screen: screen, widthRatio: 0.75, centered: true,
                                            cropPerEdge: 0.10, backingScale: 2)
        XCTAssertEqual(cropped.firstRatio, original.firstRatio)
        XCTAssertEqual(try XCTUnwrap(cropped.secondPass).frame, try XCTUnwrap(original.secondPass).frame)
        XCTAssertEqual(cropped.leftMatte.width - original.leftMatte.width, 135)
        XCTAssertEqual(cropped.rightMatte.width - original.rightMatte.width, 135)
        XCTAssertEqual(cropped.topMatte.height, 117)
        XCTAssertEqual(cropped.bottomMatte.height, 117)
        XCTAssertEqual(cropped.topMatte.midX, screen.midX)
        XCTAssertEqual(cropped.bottomMatte.midX, screen.midX)
    }

    func testCalibrationPreservesAsymmetricPositionOnExtendedDisplay() throws {
        let screen = CGRect(x: 1800, y: 89, width: 1920, height: 1080)
        let layout = ScreenSqueezeGeometry(screen: screen, widthRatio: 2006.0 / 3840,
                                           heightRatio: 1504.0 / 2160, centered: true,
                                           offset: CGPoint(x: -12.0 / 3840, y: -16.0 / 2160),
                                           backingScale: 2)
        let second = try XCTUnwrap(layout.secondPass)
        let x = second.frame.minX + (screen.minX - second.frame.minX) * second.ratios.width
        let originFromTop = screen.maxY - second.frame.maxY
        let y = originFromTop * (1 - second.ratios.height)
        XCTAssertEqual(x - screen.minX, 452.5, accuracy: 0.01)
        XCTAssertEqual(y, 156, accuracy: 0.01)
        XCTAssertEqual(layout.firstPass.ratios.width * second.ratios.width * screen.width, 1003, accuracy: 0.01)
        XCTAssertEqual(layout.firstPass.ratios.height * second.ratios.height * screen.height, 752, accuracy: 0.01)
        XCTAssertEqual(second.frame.intersection(screen), screen)
        XCTAssertEqual(layout.rightMatte.width - layout.leftMatte.width, 12, accuracy: 0.01)
        XCTAssertEqual(layout.bottomMatte.height - layout.topMatte.height, 16, accuracy: 0.01)
    }

    func testLeftAlignmentKeepsSinglePass() {
        let screen = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let layout = ScreenSqueezeGeometry(screen: screen, widthRatio: 0.75, centered: false, backingScale: 2)
        XCTAssertNil(layout.secondPass)
        XCTAssertEqual(layout.firstRatio, 0.75)
        XCTAssertEqual(layout.leftMatte.width, 0)
        XCTAssertEqual(layout.rightMatte.minX, 1350)
    }
}
