import CalibrationCore
import XCTest

final class PlaybackGeometryTests: XCTestCase {
    func testHorizontalCompressionAndCropKeepTheirOwnScale() {
        let geometry = PlaybackGeometry(
            viewport: CGSize(width: 960, height: 600), sourceAspect: 16.0 / 9,
            correction: ManualCorrection(horizontal: 0.8, vertical: 1, zoom: 1),
            cropPerEdge: 0.125, measurement: nil
        )

        XCTAssertEqual(geometry.aperture, CGRect(x: 96, y: 30, width: 768, height: 540))
        XCTAssertEqual(geometry.picture, CGRect(x: -32, y: -60, width: 1024, height: 720))
    }

    func testZoomOutPreservesTheSqueezeAndSourceCrop() {
        let geometry = PlaybackGeometry(
            viewport: CGSize(width: 960, height: 600), sourceAspect: 16.0 / 9,
            correction: ManualCorrection(horizontal: 0.8, vertical: 1, zoom: 0.75),
            cropPerEdge: 0.125, measurement: nil
        )

        XCTAssertEqual(geometry.aperture, CGRect(x: 192, y: 97.5, width: 576, height: 405))
        XCTAssertEqual(geometry.picture, CGRect(x: 96, y: 30, width: 768, height: 540))
    }

    func testMeasuredOffsetScalesWithTheViewport() throws {
        let measurement = Measurement(stretch: 1.25, left: 0.08, right: 0.02, top: 0.02, bottom: 0.06)
        let recorded = try measurement.correctedGeometry(for: .hd)
        let geometry = PlaybackGeometry(
            viewport: CGSize(width: 960, height: 540), sourceAspect: 16.0 / 9,
            correction: ManualCorrection(horizontal: 1, vertical: 1, zoom: 1),
            cropPerEdge: 0, measurement: measurement
        )

        XCTAssertEqual(geometry.picture, geometry.aperture)
        XCTAssertEqual(geometry.picture.width, Double(recorded.width) / 2, accuracy: 0.01)
        XCTAssertEqual(geometry.picture.height, Double(recorded.height) / 2, accuracy: 0.01)
        XCTAssertEqual(geometry.picture.midX - 480, Double(recorded.horizontal) / 2, accuracy: 0.01)
        XCTAssertEqual(geometry.picture.midY - 270, Double(recorded.vertical) / 2, accuracy: 0.01)
    }
}
