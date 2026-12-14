import CalibrationCore
import CoreGraphics
import XCTest

final class ManualPreviewTests: XCTestCase {
    func testCustomPreviewRasterGuardsInvalidRatiosAndKeepsExtremeRatios() {
        let compact = Raster(320, 240)
        XCTAssertEqual(CalibrationPattern.testRaster(on: compact, aspect: .nan), compact)
        XCTAssertEqual(CalibrationPattern.testRaster(on: compact, aspect: 0), compact)
        XCTAssertEqual(CalibrationPattern.testRaster(on: compact, aspect: 6), Raster(1440, 240))
        XCTAssertEqual(CalibrationPattern.testRaster(on: compact, aspect: 0.35).aspect, 0.35, accuracy: 0.001)
    }

    func testRepeatedAspectAndZoomChangesDrawInTheSameContext() throws {
        let raster = Raster(640, 360)
        let drawingContext = CalibrationPattern.bitmap(width: raster.width, height: raster.height)
        for frame in 0...90 {
            let aspect = 0.35 + (6 - 0.35)*Double(frame)/90
            let target = CalibrationPattern.testRaster(on: raster, aspect: aspect)
            let stretch = 0.4 + Double(frame)/50
            let zoom = 0.5 + Double(frame)/90
            let geometry = try ManualCorrection(stretch: stretch, zoom: zoom).geometry(for: target)
            CalibrationPattern.drawAlignmentPreview(in: drawingContext,
                                                     canvas: CGRect(origin: .zero, size: raster.size),
                                                     target: target, geometry: geometry)
        }
        let image = try XCTUnwrap(drawingContext.makeImage())
        XCTAssertEqual(image.width, 640)
        XCTAssertEqual(image.height, 360)
    }
}
