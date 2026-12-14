import CoreGraphics

public struct ScreenCalibration: Codable {
    public let displayKey: String
    public let displayName: String
    public let report: MeasurementReport

    public init(displayKey: String, displayName: String, report: MeasurementReport) {
        self.displayKey = displayKey
        self.displayName = displayName
        self.report = report
    }

    public var widthRatio: Double { Double(report.correction.width) / Double(report.outputRaster.width) }
    public var heightRatio: Double { Double(report.correction.height) / Double(report.outputRaster.height) }
    public var squeezeOnly: CGSize {
        let scale = max(widthRatio, heightRatio)
        return CGSize(width: widthRatio / scale, height: heightRatio / scale)
    }
    public var offset: CGPoint {
        CGPoint(x: Double(report.correction.horizontal) / Double(report.outputRaster.width),
                y: Double(report.correction.vertical) / Double(report.outputRaster.height))
    }
}

public struct ScreenSqueezeGeometry {
    public struct Pass {
        public let frame: CGRect
        public let ratios: CGSize
    }

    public let firstPass: Pass
    public let secondPass: Pass?
    public let leftMatte: CGRect
    public let rightMatte: CGRect
    public let topMatte: CGRect
    public let bottomMatte: CGRect

    public var firstRatio: CGFloat { firstPass.ratios.width }

    public init(screen: CGRect, widthRatio: CGFloat, heightRatio: CGFloat = 1, centered: Bool,
                cropPerEdge: CGFloat = 0, offset: CGPoint = .zero, backingScale: CGFloat) {
        // Model both axes in top-left coordinates, which is where the backdrop filter anchors.
        let x = Self.axis(length: screen.width, ratio: widthRatio, centered: centered, offset: offset.x)
        let y = Self.axis(length: screen.height, ratio: heightRatio, centered: centered, offset: offset.y)
        firstPass = Pass(frame: CGRect(x: screen.minX + x.firstOrigin, y: screen.minY,
                                       width: screen.width - x.firstOrigin, height: screen.height - y.firstOrigin),
                         ratios: CGSize(width: x.firstScale, height: y.firstScale))
        secondPass = x.secondScale == 1 && y.secondScale == 1 ? nil : Pass(
            frame: CGRect(x: screen.minX + x.secondOrigin, y: screen.minY,
                          width: screen.width - x.secondOrigin, height: screen.height - y.secondOrigin),
            ratios: CGSize(width: x.secondScale, height: y.secondScale)
        )

        let nominalLeft = centered ? screen.width * ((1 - widthRatio) / 2 + offset.x) : 0
        let nominalTop = centered ? screen.height * ((1 - heightRatio) / 2 + offset.y) : 0
        let horizontalCrop = screen.width * widthRatio * cropPerEdge
        let verticalCrop = screen.height * heightRatio * cropPerEdge
        // Lanczos may reveal a narrow strip of the original at an interior seam.
        func inset(_ points: CGFloat, correctedAxis: Bool) -> CGFloat {
            let rounded = ceil(max(0, points) * backingScale) / backingScale
            return rounded + (centered && correctedAxis && points > 0 ? 4 / backingScale : 0)
        }
        let leftInset = inset(nominalLeft + horizontalCrop, correctedAxis: widthRatio != 1)
        let rightInset = inset(screen.width - nominalLeft - screen.width * widthRatio + horizontalCrop,
                              correctedAxis: widthRatio != 1)
        let topInset = inset(nominalTop + verticalCrop, correctedAxis: heightRatio != 1)
        let bottomInset = inset(screen.height - nominalTop - screen.height * heightRatio + verticalCrop,
                               correctedAxis: heightRatio != 1)
        let leftEdge = screen.minX + leftInset
        let rightEdge = screen.maxX - rightInset
        leftMatte = CGRect(x: screen.minX, y: screen.minY, width: leftInset, height: screen.height)
        rightMatte = CGRect(x: rightEdge, y: screen.minY, width: rightInset, height: screen.height)
        bottomMatte = CGRect(x: leftEdge, y: screen.minY, width: rightEdge - leftEdge, height: bottomInset)
        topMatte = CGRect(x: leftEdge, y: screen.maxY - topInset, width: rightEdge - leftEdge, height: topInset)
    }

    private static func axis(length: CGFloat, ratio: CGFloat, centered: Bool, offset: CGFloat)
        -> (firstScale: CGFloat, firstOrigin: CGFloat, secondScale: CGFloat, secondOrigin: CGFloat) {
        guard centered, ratio != 1 || offset != 0 else { return (ratio, 0, 1, 0) }
        let expansion: CGFloat = 1.5
        let displacement = ((1 - ratio) / 2 + offset) * length
        if displacement >= 0 { return (ratio / expansion, 0, expansion, displacement / (1 - expansion)) }
        return (ratio / expansion, displacement / (expansion - ratio), expansion, 0)
    }
}
