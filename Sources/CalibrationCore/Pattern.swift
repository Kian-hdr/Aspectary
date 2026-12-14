import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO

public enum PatternVariant: Int, CaseIterable, Sendable {
    case cyan, amber, violet

    public var name: String {
        switch self {
        case .cyan: "Cyan"
        case .amber: "Amber"
        case .violet: "Violet"
        }
    }

    var positions: [CGPoint] {
        switch self {
        case .cyan: CGRect(x: 0.24, y: 0.24, width: 0.52, height: 0.52).corners
        case .amber: CGRect(x: 0.35, y: 0.35, width: 0.30, height: 0.30).corners
        case .violet: CGRect(x: 0.32, y: 0.33, width: 0.36, height: 0.34).corners
        }
    }

    var color: CGColor {
        switch self {
        case .cyan: CGColor(red: 0.10, green: 0.78, blue: 0.83, alpha: 1)
        case .amber: CGColor(red: 0.98, green: 0.72, blue: 0.10, alpha: 1)
        case .violet: CGColor(red: 0.67, green: 0.16, blue: 0.93, alpha: 1)
        }
    }

    public var next: Self { Self(rawValue: (rawValue+1) % Self.allCases.count)! }
    var markPrefix: String { "PC-P\(rawValue)-" }
}

public enum CalibrationPattern {
    public static let cardPlane = CGRect(x: 0, y: 0, width: 148, height: 98).corners
    static let context = CIContext()
    static let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

    public static func bitmap(width: Int, height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: width * 4, space: rgb,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    private static func marks(prefix: String, centers: [CGPoint], side: CGFloat, in ctx: CGContext) {
        ctx.interpolationQuality = .none
        for (id, center) in centers.enumerated() {
            let filter = CIFilter(name: "CIQRCodeGenerator", parameters: [
                "inputMessage": Data("\(prefix)\(id)".utf8),
                "inputCorrectionLevel": "M"
            ])!
            let code = filter.outputImage!
            let image = context.createCGImage(code, from: code.extent)!
            let rect = CGRect(x: center.x-side/2, y: center.y-side/2, width: side, height: side)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(rect.insetBy(dx: -side*0.14, dy: -side*0.14))
            ctx.draw(image, in: rect)
        }
    }

    public static func chart(_ raster: Raster, variant: PatternVariant = .cyan) -> CGImage {
        let (w, h) = (CGFloat(raster.width), CGFloat(raster.height))
        let ctx = bitmap(width: raster.width, height: raster.height)
        ctx.setFillColor(variant.color)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        drawCropRulers(in: ctx, width: w, height: h)
        marks(prefix: variant.markPrefix, centers: variant.positions.map { CGPoint(x: $0.x*w, y: (1-$0.y)*h) },
              side: min(w,h)*(variant == .cyan ? 0.18 : 0.12), in: ctx)
        let s = min(w,h)*0.23
        ctx.setLineWidth(max(3, s*0.02))
        ctx.setStrokeColor(CGColor(gray: 0.04, alpha: 1))
        let square = CGRect(x: (w-s)/2, y: (h-s)/2, width: s, height: s)
        ctx.stroke(square)
        ctx.strokeEllipse(in: square.insetBy(dx: s*0.12, dy: s*0.12))
        return ctx.makeImage()!
    }

    private static func drawCropRulers(in ctx: CGContext, width: CGFloat, height: CGFloat) {
        let ink = CGColor(red: 0.07, green: 0.13, blue: 0.22, alpha: 0.75)
        ctx.setStrokeColor(ink)
        for index in 1...99 {
            let fraction = Double(index)/100
            let x = width*fraction, y = height*fraction
            let major = index.isMultiple(of: 5)
            let length = min(width,height)*(major ? 0.035 : 0.013)
            ctx.setLineWidth(major ? 2.4 : 1.2)
            ctx.move(to: CGPoint(x: x, y: height/2-length))
            ctx.addLine(to: CGPoint(x: x, y: height/2+length))
            ctx.move(to: CGPoint(x: width/2-length, y: y))
            ctx.addLine(to: CGPoint(x: width/2+length, y: y))
            ctx.strokePath()
            if major && index != 50 {
                let distance = min(index,100-index)
                drawText("\(distance)%", x: x, y: height/2+length+9, size: min(width,height)*0.016, color: ink, context: ctx)
                drawText("\(distance)%", x: width/2-length-min(width,height)*0.022, y: y-5,
                         size: min(width,height)*0.016, color: ink, context: ctx)
            }
        }
        ctx.setStrokeColor(CGColor(red: 0.06, green: 0.12, blue: 0.20, alpha: 0.26))
        ctx.setLineWidth(1.1)
        for index in 1...9 {
            let f = Double(index)/10
            ctx.move(to: CGPoint(x: width*f, y: 0))
            ctx.addLine(to: CGPoint(x: width*f, y: height))
            ctx.move(to: CGPoint(x: 0, y: height*f))
            ctx.addLine(to: CGPoint(x: width, y: height*f))
        }
        ctx.strokePath()
    }

    private static func drawText(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, color: CGColor,
                                 context: CGContext) {
        let font = CTFontCreateWithName("Menlo" as CFString, size, nil)
        let styled = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ])
        let line = CTLineCreateWithAttributedString(styled)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.textPosition = CGPoint(x: x-width/2, y: y)
        CTLineDraw(line, context)
    }

    public static func testRaster(on display: Raster, aspect: Double) -> Raster {
        guard (0.35...6).contains(aspect) else { return display }
        let fittedWidth = min(Double(display.width), Double(display.height) * aspect)
        let width = Int(max(fittedWidth, 320, 240 * aspect).rounded(.up))
        let height = Int((Double(width) / aspect).rounded())
        return Raster(width, height)
    }

    /// Draws the fixed aperture and live corrected frame in the existing display context.
    public static func drawAlignmentPreview(in ctx: CGContext, canvas: CGRect, target: Raster, geometry: Geometry) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: canvas)
        ctx.setFillColor(CGColor(red: 0.20, green: 0.30, blue: 0.44, alpha: 1))
        ctx.fill(canvas)

        let height = min(canvas.height, canvas.width/target.aspect)
        let width = height*target.aspect
        let aperture = CGRect(x: canvas.midX-width/2, y: canvas.midY-height/2, width: width, height: height)
        let sx = Double(geometry.width)/Double(target.width)
        let sy = Double(geometry.height)/Double(target.height)
        let frame = CGRect(x: canvas.midX-width*sx/2+Double(geometry.horizontal)*width/Double(target.width),
                           y: canvas.midY-height*sy/2-Double(geometry.vertical)*height/Double(target.height),
                           width: width*sx, height: height*sy)
        let lineWidth = max(2, canvas.height*0.003)
        let ink = CGColor(red: 0.05, green: 0.15, blue: 0.28, alpha: 1)
        let border = CGColor(red: 0.02, green: 0.37, blue: 0.52, alpha: 1)
        let highlight = CGColor(red: 1, green: 0.72, blue: 0.10, alpha: 1)

        ctx.setFillColor(CGColor(red: 0.48, green: 0.61, blue: 0.75, alpha: 1))
        ctx.fill(aperture)
        ctx.saveGState()
        ctx.clip(to: frame)
        ctx.setFillColor(CGColor(red: 0.86, green: 0.94, blue: 0.99, alpha: 1))
        ctx.fill(frame)

        // Grid and edge ticks reveal changes even when the outer border is clipped by zoom.
        ctx.setStrokeColor(CGColor(red: 0.29, green: 0.45, blue: 0.59, alpha: 0.65))
        ctx.setLineWidth(max(1, lineWidth*0.35))
        for index in 1..<10 {
            let fraction = Double(index)/10
            let x = frame.minX+frame.width*fraction
            let y = frame.minY+frame.height*fraction
            ctx.move(to: CGPoint(x: x, y: frame.minY))
            ctx.addLine(to: CGPoint(x: x, y: frame.maxY))
            ctx.move(to: CGPoint(x: frame.minX, y: y))
            ctx.addLine(to: CGPoint(x: frame.maxX, y: y))
        }
        ctx.strokePath()

        let tickLength = min(frame.width,frame.height)*0.04
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(max(1, lineWidth*0.55))
        for index in 1..<20 {
            let fraction = Double(index)/20
            let x = frame.minX+frame.width*fraction
            let y = frame.minY+frame.height*fraction
            let length = tickLength*(index.isMultiple(of: 2) ? 1 : 0.55)
            ctx.move(to: CGPoint(x: x, y: frame.minY))
            ctx.addLine(to: CGPoint(x: x, y: frame.minY+length))
            ctx.move(to: CGPoint(x: x, y: frame.maxY))
            ctx.addLine(to: CGPoint(x: x, y: frame.maxY-length))
            ctx.move(to: CGPoint(x: frame.minX, y: y))
            ctx.addLine(to: CGPoint(x: frame.minX+length, y: y))
            ctx.move(to: CGPoint(x: frame.maxX, y: y))
            ctx.addLine(to: CGPoint(x: frame.maxX-length, y: y))
        }
        ctx.strokePath()

        let side = min(width,height)*0.39
        let square = CGRect(x: frame.midX-side*sx/2, y: frame.midY-side*sy/2, width: side*sx, height: side*sy)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(square)
        ctx.setFillColor(ink)
        let columns = 6
        let tileW = square.width/Double(columns)
        let tileH = square.height/Double(columns)
        for row in 0..<columns {
            for col in stride(from: row%2, to: columns, by: 2) {
                ctx.fill(CGRect(x: square.minX+Double(col)*tileW, y: square.minY+Double(row)*tileH,
                                width: tileW, height: tileH))
            }
        }
        ctx.setStrokeColor(border)
        ctx.setLineWidth(lineWidth)
        ctx.stroke(square)
        let circle = square.insetBy(dx: square.width*0.1, dy: square.height*0.1)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(lineWidth*3)
        ctx.strokeEllipse(in: circle)
        ctx.setStrokeColor(highlight)
        ctx.setLineWidth(lineWidth*1.5)
        ctx.strokeEllipse(in: circle)

        ctx.setStrokeColor(border)
        ctx.setLineWidth(lineWidth*2)
        ctx.stroke(frame.insetBy(dx: lineWidth, dy: lineWidth))
        let corner = min(frame.width,frame.height)*0.09
        let cornerInset = lineWidth*2
        ctx.setLineWidth(lineWidth*2.5)
        for (x, dx) in [(frame.minX+cornerInset,corner),(frame.maxX-cornerInset,-corner)] {
            for (y, dy) in [(frame.minY+cornerInset,corner),(frame.maxY-cornerInset,-corner)] {
                ctx.move(to: CGPoint(x: x+dx, y: y))
                ctx.addLine(to: CGPoint(x: x, y: y))
                ctx.addLine(to: CGPoint(x: x, y: y+dy))
            }
        }
        ctx.strokePath()
        ctx.restoreGState()

        // A dashed amber line marks the fixed aperture above the solid live border.
        let reference = aperture.insetBy(dx: lineWidth*1.5, dy: lineWidth*1.5)
        ctx.setLineDash(phase: 0, lengths: [lineWidth*4,lineWidth*2])
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(lineWidth*2)
        ctx.stroke(reference)
        ctx.setStrokeColor(highlight)
        ctx.setLineWidth(lineWidth)
        ctx.stroke(reference)
    }

    private static let cardAspect = 210.0/148
    private static func drawCard(in ctx: CGContext, rect: CGRect) {
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(rect)
        marks(prefix: "PC-R", centers: cardPlane.map {
            CGPoint(x: rect.midX + ($0.x-74)*rect.width/210,
                    y: rect.midY + (49-$0.y)*rect.width/210)
        }, side: rect.width*41/210, in: ctx)
    }

    public static func saveCard(to url: URL) throws {
        let width = 210 * 72.0 / 25.4, height = width / cardAspect
        var page = CGRect(x: 0, y: 0, width: width, height: height)
        guard let context = CGContext(url as CFURL, mediaBox: &page, nil) else {
            throw CalibrationError.message("Could not open the PDF location.")
        }
        context.beginPDFPage(nil)
        drawCard(in: context, rect: page)
        context.endPDFPage()
        context.closePDF()
    }

    public static func saveChart(to url: URL, variant: PatternVariant, raster: Raster = .hd) throws {
        guard let writer = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw CalibrationError.message("Could not open the PNG destination.")
        }
        CGImageDestinationAddImage(writer, chart(raster, variant: variant), nil)
        guard CGImageDestinationFinalize(writer) else { throw CalibrationError.message("Could not save the calibration image.") }
    }

    public static func loadPhoto(_ url: URL) throws -> CGImage {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 2400] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw CalibrationError.message("Could not read the photo. Import a JPEG, HEIC, or PNG.")
        }
        return image
    }

    public struct Simulation: Sendable {
        public var stretch: Double
        public var cropX: Double
        public var cropY: Double
        public var perspective: Double
        public var shift: Double
        public var keystone: Double
        public var includeCard: Bool
        public init(stretch: Double = 1.25, cropX: Double = 0.08, cropY: Double = 0.05,
                    perspective: Double = 0.55, shift: Double = 0, keystone: Double = 0,
                    includeCard: Bool = true) {
            self.stretch = stretch
            self.cropX = cropX
            self.cropY = cropY
            self.perspective = perspective
            self.shift = shift
            self.keystone = keystone
            self.includeCard = includeCard
        }
    }

    public static func displayChart(_ raster: Raster, variant: PatternVariant,
                                    corrected: Geometry? = nil, test: Bool = false, targetRaster: Raster? = nil) -> CGImage {
        if !test, corrected == nil { return chart(raster, variant: variant) }
        let demo = Simulation()
        let target = targetRaster ?? raster
        let ctx = bitmap(width: raster.width, height: raster.height)
        let canvas = CGRect(origin: .zero, size: raster.size)
        ctx.setFillColor(CGColor(gray: 0.025, alpha: 1))
        ctx.fill(canvas)
        let targetAspect = target.aspect * (test ? demo.stretch : 1)
        let width = min(canvas.width * (test ? 0.94 : 1), canvas.height * (test ? 0.94 : 1) * targetAspect)
        let height = width / targetAspect
        let aperture = CGRect(x: canvas.midX-width/2, y: canvas.midY-height/2, width: width, height: height)
        let visible = aperture.insetBy(dx: test ? width*demo.cropX : 0, dy: test ? height*demo.cropY : 0)
        ctx.clip(to: visible)
        let x = Double(corrected?.width ?? target.width)/Double(target.width)
        let y = Double(corrected?.height ?? target.height)/Double(target.height)
        let frame = aperture.insetBy(dx: width*(1-x)/2, dy: height*(1-y)/2).offsetBy(
            dx: width*Double(corrected?.horizontal ?? 0)/Double(target.width),
            dy: -height*Double(corrected?.vertical ?? 0)/Double(target.height))
        ctx.interpolationQuality = .none
        ctx.draw(chart(target, variant: variant), in: frame)
        if corrected != nil {
            ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
            ctx.setLineWidth(3)
            ctx.stroke(frame.insetBy(dx: 5, dy: 5))
        }
        return ctx.makeImage()!
    }

    public static func simulatedPhoto(_ simulation: Simulation, raster: Raster = .hd, variant: PatternVariant = .cyan) -> CGImage {
        let width = 2200, height = 1450
        let ctx = bitmap(width: width, height: height)
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.setFillColor(CGColor(red: 0.13, green: 0.14, blue: 0.16, alpha: 1))
        ctx.fill(canvas)
        let aspect = raster.aspect * simulation.stretch
        let imageWidth = 1350.0
        let image = CGRect(x: 100, y: 725-imageWidth/aspect/2, width: imageWidth, height: imageWidth/aspect)
        let cut = image.insetBy(dx: image.width*simulation.cropX, dy: image.height*simulation.cropY)
            .offsetBy(dx: image.width*simulation.shift, dy: 0)
        ctx.saveGState()
        ctx.clip(to: cut)
        ctx.interpolationQuality = .none
        let chartImage = chart(raster, variant: variant)
        if abs(simulation.keystone) > 0.001 {
            let n = CGFloat(raster.width)*simulation.keystone/2
            let warped = CIImage(cgImage: chartImage).applyingFilter("CIPerspectiveTransform", parameters: [
                "inputTopLeft": CIVector(x: n, y: CGFloat(raster.height)),
                "inputTopRight": CIVector(x: CGFloat(raster.width)-n, y: CGFloat(raster.height)),
                "inputBottomRight": CIVector(x: CGFloat(raster.width), y: 0),
                "inputBottomLeft": CIVector(x: 0, y: 0)
            ])
            if let warpedImage = context.createCGImage(warped, from: warped.extent) {
                ctx.draw(warpedImage, in: image)
            }
        } else {
            ctx.draw(chartImage, in: image)
        }
        ctx.restoreGState()
        if simulation.includeCard {
            drawCard(in: ctx, rect: CGRect(x: 1515, y: 535, width: 600, height: 600/cardAspect))
        }
        let p = simulation.perspective
        if p == 0 { return ctx.makeImage()! }
        let photographed = CIImage(cgImage: ctx.makeImage()!).applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(x: 22+190*p, y: 1410-180*p),
            "inputTopRight": CIVector(x: 2170-65*p, y: 1420-20*p),
            "inputBottomRight": CIVector(x: 2180-175*p, y: 37+132*p),
            "inputBottomLeft": CIVector(x: 32+22*p, y: 49+5*p)
        ])
        return context.createCGImage(photographed, from: canvas)!
    }
}
