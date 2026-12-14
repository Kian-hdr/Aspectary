import CalibrationCore
import XCTest
import ImageIO
import UniformTypeIdentifiers

final class PhotoTests: XCTestCase {
    func testCameraEndToEnd() throws {
        let fixtures: [CalibrationPattern.Simulation] = [
            .init(stretch: 1, cropX: 0, cropY: 0, perspective: 0),
            .init(stretch: 1.25, cropX: 0, cropY: 0, perspective: 0.2),
            .init(stretch: 1, cropX: 0.08, cropY: 0.05, perspective: 0.3),
            .init(),
            .init(stretch: 1.37, cropX: 0.13, cropY: 0.10, perspective: 0.95),
            .init(stretch: 0.8, cropX: 0.03, cropY: 0.1, perspective: 0.8)
        ]
        for fixture in fixtures {
            let solution = try PhotoDetector().analyze(CalibrationPattern.simulatedPhoto(fixture), raster: .hd)
            let m = solution.measurement
            let g = solution.geometry
            print("Stretch \(fixture.stretch) → \(m.stretch). Crop X \(fixture.cropX) → \(m.left), \(m.right). Crop Y \(fixture.cropY) → \(m.top), \(m.bottom). Output \(g.width) × \(g.height).")
            XCTAssertEqual(m.stretch, fixture.stretch, accuracy: 0.01)
            XCTAssertEqual(m.left, fixture.cropX, accuracy: 0.01)
            XCTAssertEqual(m.right, fixture.cropX, accuracy: 0.01)
            XCTAssertEqual(m.top, fixture.cropY, accuracy: 0.01)
            XCTAssertEqual(m.bottom, fixture.cropY, accuracy: 0.01)
            XCTAssertEqual(Double(g.width)/1920 / (Double(g.height)/1080) * fixture.stretch, 1, accuracy: 0.01)
            XCTAssertLessThan(Double(g.width)/1920, 1-2*fixture.cropX)
            XCTAssertLessThan(Double(g.height)/1080, 1-2*fixture.cropY)
        }
    }

    func testPhotoFileFormatsAndManualBoundary() throws {
        let fixture = CalibrationPattern.Simulation()
        let image = CalibrationPattern.simulatedPhoto(fixture)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        for format in [UTType.jpeg, UTType.heic] {
            let path = directory.appending(path: "Fixture." + (format.preferredFilenameExtension ?? "image"))
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(path as CFURL, format.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.81] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            let imported = try CalibrationPattern.loadPhoto(path)
            let detector = PhotoDetector()
            let measured = try detector.analyze(imported, raster: .hd)
            XCTAssertEqual(measured.measurement.stretch, fixture.stretch, accuracy: 0.01)
            let manual = try detector.analyze(imported, raster: .hd, points: measured.points)
            XCTAssertEqual(manual.measurement.left, fixture.cropX, accuracy: 0.01)
            XCTAssertEqual(manual.measurement.bottom, fixture.cropY, accuracy: 0.01)
        }
    }

    func testAlternatePatternsDeepCropAndVerticalStretch() throws {
        let cases: [(PatternVariant, CalibrationPattern.Simulation)] = [
            (.amber, .init(stretch: 1.21, cropX: 0.23, cropY: 0.23, perspective: 0.30)),
            (.violet, .init(stretch: 0.79, cropX: 0.09, cropY: 0.12, perspective: 0.20)),
            (.cyan, .init(stretch: 1.25, cropX: 0.09, cropY: 0.08, perspective: 0.35, shift: 0.054))
        ]
        for (variant, truth) in cases {
            let result = try PhotoDetector().analyze(CalibrationPattern.simulatedPhoto(truth, variant: variant), raster: .hd)
            XCTAssertEqual(result.points.variant, variant)
            XCTAssertEqual(result.measurement.stretch, truth.stretch, accuracy: 0.01)
            XCTAssertEqual(result.measurement.left, truth.cropX+truth.shift, accuracy: 0.01)
            XCTAssertEqual(result.measurement.right, truth.cropX-truth.shift, accuracy: 0.01)
            XCTAssertEqual(result.measurement.top, truth.cropY, accuracy: 0.01)
            XCTAssertEqual(result.measurement.bottom, truth.cropY, accuracy: 0.01)
            let g = result.geometry
            XCTAssertEqual(Double(g.horizontal)/1920, truth.shift, accuracy: 0.01)
            let width = Double(g.width)/1920
            XCTAssertGreaterThan(0.5 + Double(g.horizontal)/1920 - width/2, truth.cropX+truth.shift)
            XCTAssertLessThan(0.5 + Double(g.horizontal)/1920 + width/2, 1-truth.cropX+truth.shift)
        }
    }

    func testStraightOnPreviewAndPortableReport() throws {
        let raster = Raster.hd
        let image = CalibrationPattern.simulatedPhoto(.init(perspective: 0, includeCard: false))
        let result = try PhotoDetector().analyze(image, raster: raster, allowApproximation: true)
        XCTAssertFalse(result.usedReference)
        XCTAssertEqual(result.measurement.stretch, 1.25, accuracy: 0.025)
        let report = try MeasurementReport(result: result, raster: raster).json()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: report) as? [String: Any])
        XCTAssertEqual(object["format"] as? Int, 1)
        XCTAssertNotNil(object["output_raster"])
        XCTAssertNotNil(object["correction"])
        XCTAssertNil(object["device"])
        let imported = try MeasurementReport.read(from: report)
        XCTAssertEqual(imported.correction, result.geometry)
        XCTAssertEqual(imported.measurement, result.measurement)
    }

    func testScopeContentFitsSafeAreaAndTVTestUsesSelectedRatio() throws {
        let raster = Raster.hd
        let scope = 2.39
        let measurement = CalibrationCore.Measurement(stretch: scope / raster.aspect, left: 0.06, right: 0.09,
                                                      top: 0.07, bottom: 0.04)
        let safe = try measurement.correctedGeometry(for: raster)
        let cinema = try measurement.correctedGeometry(for: raster, letterboxedMovieAspect: scope)
        let fraction = raster.aspect / scope
        XCTAssertGreaterThan(cinema.width, safe.width)
        XCTAssertLessThanOrEqual(Double(cinema.height)*fraction, Double(raster.height)*(1-0.07-0.04-0.04))
        XCTAssertEqual(cinema.horizontal, safe.horizontal)
        let physicalContentRatio = Double(cinema.width)*measurement.stretch/(Double(cinema.height)*fraction)
        XCTAssertEqual(physicalContentRatio, scope, accuracy: 0.005)
        XCTAssertThrowsError(try measurement.correctedGeometry(for: raster, letterboxedMovieAspect: 1.33))

        let display = Raster(3840,2160)
        for desired in [16.0/9,21.0/9,2.39,29.0/9] {
            let target = CalibrationPattern.testRaster(on: display, aspect: desired)
            XCTAssertEqual(target.aspect, desired, accuracy: 0.002)
            let chart = CalibrationPattern.displayChart(display, variant: .cyan, test: true, targetRaster: target)
            XCTAssertEqual(chart.width, display.width)
            XCTAssertEqual(chart.height, display.height)
        }
    }

    func testNativeTVPatternRecoversItsWiderRatio() throws {
        let display = Raster.hd
        let target = CalibrationPattern.testRaster(on: display, aspect: 21.0/9)
        let chart = CalibrationPattern.displayChart(display, variant: .amber, test: true, targetRaster: target)
        let result = try PhotoDetector().analyze(chart, raster: target, allowApproximation: true)
        XCTAssertEqual(result.measurement.stretch, 1.25, accuracy: 0.018)
        XCTAssertEqual(result.measurement.left, 0.08, accuracy: 0.012)
        XCTAssertEqual(result.measurement.top, 0.05, accuracy: 0.012)
        let correctedRatio = Double(result.geometry.width)/Double(result.geometry.height)*1.25
        XCTAssertEqual(correctedRatio, target.aspect, accuracy: 0.03)
        if let path = ProcessInfo.processInfo.environment["ASPECTARY_FIXTURE_PATH"] {
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, chart, nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
        }
    }

    func testManualStretchAxesAreIndependent() throws {
        let horizontal = try ManualCorrection(horizontal: 0.8, vertical: 1, zoom: 1).geometry(for: .hd)
        let vertical = try ManualCorrection(horizontal: 1, vertical: 0.8, zoom: 1).geometry(for: .hd)
        XCTAssertEqual(horizontal, Geometry(width: 1536, height: 1080))
        XCTAssertEqual(vertical, Geometry(width: 1920, height: 864))
        let linked = ManualCorrection(horizontal: 1.1, vertical: 1.1, zoom: 0.9)
        XCTAssertEqual(try JSONDecoder().decode(ManualCorrection.self, from: JSONEncoder().encode(linked)), linked)
    }

    func testManualZoomScalesBothAxesAndKeepsCenter() throws {
        let base = try ManualCorrection(stretch: 1.25, zoom: 1).geometry(for: .hd)
        let zoomed = try ManualCorrection(stretch: 1.25, zoom: 1.25).geometry(for: .hd)
        XCTAssertEqual(Double(zoomed.width)/Double(base.width), 1.25, accuracy: 0.001)
        XCTAssertEqual(Double(zoomed.height)/Double(base.height), 1.25, accuracy: 0.001)
        XCTAssertEqual(zoomed.horizontal, 0)
        XCTAssertEqual(zoomed.vertical, 0)
        XCTAssertThrowsError(try ManualCorrection(stretch: 0, zoom: 1).geometry(for: .hd))
    }

    func testRejectsUnsupportedPhotos() {
        for fixture in [CalibrationPattern.Simulation(keystone: 0.19), .init(includeCard: false)] {
            XCTAssertThrowsError(try PhotoDetector().analyze(CalibrationPattern.simulatedPhoto(fixture), raster: .hd))
        }
    }
}
