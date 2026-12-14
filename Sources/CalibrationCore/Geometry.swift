import Foundation

public struct Raster: Codable, Equatable, Sendable {
    public let width: Int
    public let height: Int
    public init(_ width: Int, _ height: Int) {
        self.width = width
        self.height = height
    }
    public static let hd = Raster(1920, 1080)
    public var aspect: Double { Double(width) / Double(height) }
    public var size: CGSize { CGSize(width: width, height: height) }
}

public struct Geometry: Codable, Equatable, Sendable {
    public let width, height, horizontal, vertical: Int
    public init(width: Int, height: Int, horizontal: Int = 0, vertical: Int = 0) {
        self.width = width
        self.height = height
        self.horizontal = horizontal
        self.vertical = vertical
    }
}

public enum CalibrationError: LocalizedError {
    case message(String)
    public var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

public struct ProjectiveMap {
    private let h: [Double]

    public init(from source: [CGPoint], to target: [CGPoint]) throws {
        guard source.count == 4, target.count == 4 else {
            throw CalibrationError.message("Four points are required for perspective correction.")
        }
        var matrix: [[Double]] = []
        for (point, result) in zip(source, target) {
            let (x, y, u, v) = (point.x, point.y, result.x, result.y)
            matrix.append([x, y, 1, 0, 0, 0, -u*x, -u*y, u])
            matrix.append([0, 0, 0, x, y, 1, -v*x, -v*y, v])
        }
        for col in 0..<8 {
            let pivot = (col..<8).max { abs(matrix[$0][col]) < abs(matrix[$1][col]) }!
            guard abs(matrix[pivot][col]) > 1e-9 else {
                throw CalibrationError.message("The selected corners do not define a usable plane.")
            }
            matrix.swapAt(col, pivot)
            let divisor = matrix[col][col]
            matrix[col] = matrix[col].map { $0 / divisor }
            for row in 0..<8 where row != col {
                let scale = matrix[row][col]
                for index in col...8 { matrix[row][index] -= matrix[col][index] * scale }
            }
        }
        h = matrix.map { $0[8] }
    }

    public func callAsFunction(_ point: CGPoint) -> CGPoint {
        let (x, y) = (point.x, point.y)
        let w = h[6]*x + h[7]*y + 1
        return CGPoint(x: (h[0]*x + h[1]*y + h[2])/w, y: (h[3]*x + h[4]*y + h[5])/w)
    }
}

public struct Measurement: Codable, Equatable, Sendable {
    public let stretch, left, right, top, bottom: Double
    public init(stretch: Double, left: Double, right: Double, top: Double, bottom: Double) {
        self.stretch = stretch
        self.left = left
        self.right = right
        self.top = top
        self.bottom = bottom
    }

    public func correctedGeometry(for raster: Raster, letterboxedMovieAspect: Double? = nil) throws -> Geometry {
        guard raster.width >= 320, raster.height >= 240, stretch.isFinite, (0.38...2.6).contains(stretch),
              [left, right, top, bottom].allSatisfy({ (0...0.28).contains($0) }) else {
            throw CalibrationError.message("Stretch or crop is outside the supported range.")
        }
        let shiftX = (left-right)/2
        let shiftY = (top-bottom)/2
        let pixelX = Int((shiftX * Double(raster.width)).rounded())
        let pixelY = Int((shiftY * Double(raster.height)).rounded())
        let availableWidth = 1 - left - right - 0.04 - 1/Double(raster.width)
        let availableHeight = 1 - top - bottom - 0.04 - 1/Double(raster.height)
        let visibleSourceHeight: Double
        if let movie = letterboxedMovieAspect {
            guard movie.isFinite, movie > raster.aspect, movie <= 3.2 else {
                throw CalibrationError.message("Choose a movie ratio wider than the incoming HDMI frame.")
            }
            visibleSourceHeight = raster.aspect/movie
        } else {
            visibleSourceHeight = 1
        }
        let verticalScale = min(availableHeight/visibleSourceHeight, availableWidth*stretch,
                                4320/Double(raster.height), 8192/Double(raster.width)*stretch)
        let horizontalScale = verticalScale / stretch
        return Geometry(width: Int(floor(Double(raster.width) * horizontalScale)),
                        height: Int(floor(Double(raster.height) * verticalScale)),
                        horizontal: pixelX, vertical: pixelY)
    }
}

extension CGPoint {
    func distance(to other: CGPoint) -> Double { hypot(x-other.x, y-other.y) }
}

extension CGRect {
    var corners: [CGPoint] {
        [CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: minY),
         CGPoint(x: maxX, y: maxY), CGPoint(x: minX, y: maxY)]
    }
}

public struct ManualCorrection: Codable, Equatable, Sendable {
    public let horizontal: Double
    public let vertical: Double
    public let zoom: Double

    public init(horizontal: Double, vertical: Double, zoom: Double) {
        self.horizontal = horizontal
        self.vertical = vertical
        self.zoom = zoom
    }

    public init(stretch: Double, zoom: Double) {
        let vertical = min(1,stretch)
        self.init(horizontal: vertical/stretch, vertical: vertical, zoom: zoom)
    }

    public func geometry(for raster: Raster) throws -> Geometry {
        guard raster.width >= 320, raster.height >= 240,
              (0.38...2.6).contains(horizontal), (0.38...2.6).contains(vertical),
              (0.5...1.5).contains(zoom) else {
            throw CalibrationError.message("Use stretch values from 50% to 150% and zoom from 50% to 150%.")
        }
        let width = Double(raster.width)*horizontal
        let height = Double(raster.height)*vertical
        let scale = min(zoom, 8192/width, 4320/height)
        return Geometry(width: Int((width*scale).rounded(.down)), height: Int((height*scale).rounded(.down)))
    }
}
