import CoreGraphics
import Foundation
import Vision

public struct PhotoPoints: Sendable {
    public var variant: PatternVariant = .cyan
    public var reference: [CGPoint] = []
    public var referenceSize: CGSize = CGSize(width: 148, height: 98)
    public var chart: [CGPoint] = []
    public var boundary: [CGPoint] = []
    public init() {}
}

public struct PhotoResult: Sendable {
    public let measurement: Measurement
    public let geometry: Geometry
    public let points: PhotoPoints
    public let usedReference: Bool
}

public struct PhotoDetector: Sendable {
    public init() {}

    public func marks(in photo: CGImage) throws -> PhotoPoints {
        let width = Double(photo.width), height = Double(photo.height)
        var found: [String: CGPoint] = [:]

        func read(_ image: CGImage, offset: CGPoint) throws {
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            try VNImageRequestHandler(cgImage: image).perform([request])
            for observation in request.results ?? [] {
                guard let id = observation.payloadStringValue, id.hasPrefix("PC-"), found[id] == nil else { continue }
                let quad = [observation.topLeft, observation.topRight, observation.bottomRight, observation.bottomLeft]
                let map = try? ProjectiveMap(from: CGRect(x: 0, y: 0, width: 1, height: 1).corners, to: quad)
                guard let center = map?(CGPoint(x: 0.5, y: 0.5)) else { continue }
                found[id] = CGPoint(x: (offset.x + center.x*Double(image.width))/width,
                                    y: (offset.y + (1-center.y)*Double(image.height))/height)
            }
        }
        try read(photo, offset: .zero)
        if found.count < 8 {
            let tileW = floor(width*0.56), tileH = floor(height*0.56)
            for fy in [0.0, 0.5, 1.0] {
                for fx in [0.0, 0.5, 1.0] where found.count < 8 {
                    let rect = CGRect(x: floor((width-tileW)*fx), y: floor((height-tileH)*fy),
                                      width: tileW, height: tileH)
                    if let tile = photo.cropping(to: rect) { try read(tile, offset: rect.origin) }
                }
            }
        }
        var points = PhotoPoints()
        let reference = (0..<4).compactMap { found["PC-R\($0)"] }
        points.reference = reference.count == 4 ? reference : []
        for variant in PatternVariant.allCases {
            let markers = (0..<4).compactMap { found[variant.markPrefix + String($0)] ?? (variant == .cyan ? found["PC-P\($0)"] : nil) }
            if markers.count == 4 {
                points.variant = variant
                points.chart = markers
                break
            }
        }
        return points
    }

    public func analyze(_ photo: CGImage, raster: Raster, points overrides: PhotoPoints? = nil, allowApproximation: Bool = false) throws -> PhotoResult {
        var points: PhotoPoints
        if let overrides { points = overrides } else { points = try marks(in: photo) }
        guard points.chart.count == 4 else {
            throw CalibrationError.message("Some markers were hidden. Change the pattern or take a wider, sharper photo.")
        }
        let hasReference = points.reference.count == 4
        let chartOnWall: [CGPoint]
        if hasReference {
            let wall = try ProjectiveMap(from: points.reference, to: CGRect(origin: .zero, size: points.referenceSize).corners)
            chartOnWall = points.chart.map(wall.callAsFunction)
        } else if allowApproximation {
            let xs = points.chart.map(\.x), ys = points.chart.map(\.y)
            guard xs.max()!-xs.min()! >= 0.17, ys.max()!-ys.min()! >= 0.12 else {
                throw CalibrationError.message("Move the phone closer and take a straight-on photo of the whole image.")
            }
            chartOnWall = points.chart.map { CGPoint(x: $0.x*Double(photo.width), y: $0.y*Double(photo.height)) }
        } else {
            throw CalibrationError.message("Include the reference card, or mark the four corners of a blank sheet.")
        }
        let (tl, tr, br, bl) = (chartOnWall[0], chartOnWall[1], chartOnWall[2], chartOnWall[3])
        let chartToPhoto = try ProjectiveMap(from: points.variant.positions, to: points.chart)
        let photoToChart = try ProjectiveMap(from: points.chart, to: points.variant.positions)
        let horizontal = (tl.distance(to: tr) + bl.distance(to: br))/2
        let vertical = (tl.distance(to: bl) + tr.distance(to: br))/2
        func skew(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Double {
            abs(((b.x-a.x)*(c.x-a.x) + (b.y-a.y)*(c.y-a.y)) / (a.distance(to: b)*a.distance(to: c)))
        }
        let oppositeEdgeDifference = max(abs(tl.distance(to: tr)-bl.distance(to: br))/horizontal,
                                         abs(tl.distance(to: bl)-tr.distance(to: br))/vertical)
        guard oppositeEdgeDifference < (hasReference ? 0.035 : 0.024),
              max(skew(tl,tr,bl), skew(br,bl,tr), skew(tr,tl,br), skew(bl,br,tl)) < 0.04 else {
            throw CalibrationError.message(hasReference
                ? "The frame has keystone or the card is out of plane. Square the projector to the surface and retake the photo."
                : "Take a straight-on photo from the center of the screen, or include the reference card.")

        }

        let insets: [Double]
        if points.boundary.count == 4 {
            let corners = points.boundary.map(photoToChart.callAsFunction)
            let a = corners[0], b = corners[1], c = corners[2], d = corners[3]
            guard max(abs(a.x-d.x), abs(b.x-c.x), abs(a.y-b.y), abs(d.y-c.y)) < 0.035 else {
                throw CalibrationError.message("The visible edges are uneven. Check the selected corners or square the projector to the surface.")
            }
            insets = [max(a.x,d.x), 1-min(b.x,c.x), max(a.y,b.y), 1-min(d.y,c.y)]
        } else {
            insets = try findEdges(photo: photo, projection: chartToPhoto)
            let rect = CGRect(x: insets[0], y: insets[2], width: 1-insets[0]-insets[1], height: 1-insets[2]-insets[3])
            points.boundary = rect.corners.map(chartToPhoto.callAsFunction)
        }
        guard insets.allSatisfy({ (-0.04...0.285).contains($0) }),
              points.boundary.allSatisfy({ (0.006...0.994).contains($0.x) && (0.006...0.994).contains($0.y) }) else {
            throw CalibrationError.message("The photo cuts off the projection or the crop is too large. Include all four visible edges.")
        }
        let measurement = Measurement(stretch: horizontal / vertical / raster.aspect *
            (points.variant.positions[3].y - points.variant.positions[0].y) /
            (points.variant.positions[1].x - points.variant.positions[0].x),
                                      left: max(0,insets[0]), right: max(0,insets[1]),
                                      top: max(0,insets[2]), bottom: max(0,insets[3]))
        return PhotoResult(measurement: measurement, geometry: try measurement.correctedGeometry(for: raster), points: points, usedReference: hasReference)
    }

    private func findEdges(photo: CGImage, projection: ProjectiveMap) throws -> [Double] {
        let pixels = CalibrationPattern.bitmap(width: photo.width, height: photo.height)
        pixels.draw(photo, in: CGRect(x: 0, y: 0, width: photo.width, height: photo.height))
        let rgba = pixels.data!.assumingMemoryBound(to: UInt8.self)

        func sample(_ point: CGPoint) -> (sum: Double, red: Double, green: Double)? {
            guard (0..<1).contains(point.x), (0..<1).contains(point.y) else { return nil }
            let index = (Int(point.y*Double(photo.height))*photo.width+Int(point.x*Double(photo.width)))*4
            let (r,g,b) = (Double(rgba[index]), Double(rgba[index+1]), Double(rgba[index+2]))
            let sum = r+g+b
            guard sum >= 20 else { return nil }
            return (sum, r/sum, g/sum)
        }

        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            return sorted[sorted.count/2]
        }

        let fieldSamples = [0.361, 0.409, 0.47, 0.55, 0.604, 0.627].flatMap { x in
            [0.376, 0.419, 0.456, 0.554, 0.588, 0.624].compactMap { y in
                sample(projection(CGPoint(x: x,y: y)))
            }
        }
        guard fieldSamples.count >= 14 else {
            throw CalibrationError.message("The chart is too dark to measure. Switch pattern colors or take a brighter photo.")
        }
        // Normalize the phone's RGB channels from the chart itself. Display color
        // profiles and camera processing can turn our violet into almost pure blue.
        let brightness = median(fieldSamples.map(\.sum))
        let red = median(fieldSamples.map(\.red))
        let green = median(fieldSamples.map(\.green))
        let colorSpread = median(fieldSamples.map { hypot($0.red-red,$0.green-green) })
        let tolerance = min(0.22, max(0.11, colorSpread*4))
        func isField(_ point: CGPoint) -> Bool {
            guard let value = sample(point), value.sum >= max(24, brightness*0.64) else { return false }
            return hypot(value.red-red,value.green-green) <= tolerance
        }

        return try (0..<4).map { edge in
            let bands = [0.305, 0.332, 0.366, 0.402, 0.437, 0.470, 0.535, 0.568, 0.612, 0.647, 0.685]
            let samples: [Double] = bands.compactMap { band in
                let start = -48
                let hits = (start...295).map { step -> Bool in
                    let inset = Double(step)/1000
                    let source: CGPoint
                    switch edge {
                    case 0: source = CGPoint(x: inset, y: band)
                    case 1: source = CGPoint(x: 1-inset, y: band)
                    case 2: source = CGPoint(x: band, y: inset)
                    default: source = CGPoint(x: band, y: 1-inset)
                    }
                    return isField(projection(source))
                }
                var best: (index: Int, score: Int)?
                for index in 9..<(hits.count-9) {
                    guard hits[index], !hits[index-1] else { continue }
                    let before = hits[(index-9)..<index].filter { !$0 }.count
                    let after = hits[index..<(index+9)].filter { $0 }.count
                    guard before >= 6, after >= 7 else { continue }
                    let score = before+after
                    if best == nil || score > best!.score { best = (index,score) }
                    if score == 18 { break }
                }
                if let best { return Double(start+best.index)/1000 }
                return nil
            }
            guard samples.count >= 5 else {
                throw CalibrationError.message("Could not see all four frame edges. Try a different pattern or mark the visible corners.")
            }
            let middle = median(samples)
            let agreeing = samples.filter { abs($0-middle) < 0.021 }
            guard agreeing.count >= max(5, (samples.count+1)/2) else {
                throw CalibrationError.message("The frame edge varies across the photo. Take a straight-on photo or mark the visible corners.")
            }
            return median(agreeing)
        }
    }

}

/// Portable values. No media bytes, local paths, or device identifiers.
public struct MeasurementReport: Codable, Sendable {
    public let format: Int
    public let outputRaster: Raster
    public let measurement: Measurement
    public let correction: Geometry
    public let usedReference: Bool
    public let previewOnly: Bool?

    public init(result: PhotoResult, raster: Raster, previewOnly: Bool? = nil) {
        format = 1
        outputRaster = raster
        measurement = result.measurement
        correction = result.geometry
        usedReference = result.usedReference
        self.previewOnly = previewOnly
    }

    public static func read(from data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let report = try decoder.decode(Self.self, from: data)
        guard report.format == 1,
              (320...8192).contains(report.outputRaster.width),
              (240...4320).contains(report.outputRaster.height),
              try report.measurement.correctedGeometry(for: report.outputRaster) == report.correction else {
            throw CalibrationError.message("The measurement file does not match its stored correction.")
        }
        return report
    }

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try encoder.encode(self)
    }
}
