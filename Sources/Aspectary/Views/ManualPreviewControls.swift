import CalibrationCore
import SwiftUI

struct FramingGuide: View {
    let correction: ManualCorrection
    let aspect: Double

    var body: some View {
        Canvas { context, size in
            let height = min(size.height-12, (size.width-12)/aspect)
            guard height > 0 else { return }
            let width = aspect*height
            let target = CGRect(x: (size.width-width)/2, y: (size.height-height)/2, width: width, height: height)
            let raster = CalibrationPattern.testRaster(on: .hd, aspect: aspect)
            guard let geometry = try? correction.geometry(for: raster) else { return }
            let frameWidth = width*Double(geometry.width)/Double(raster.width)
            let frameHeight = height*Double(geometry.height)/Double(raster.height)
            let output = CGRect(x: target.midX-frameWidth/2, y: target.midY-frameHeight/2, width: frameWidth, height: frameHeight)
            context.stroke(Path(target), with: .color(.orange), lineWidth: 2)
            var projection = context
            projection.clip(to: Path(target))
            projection.fill(Path(output), with: .color(.cyan.opacity(0.26)))
            projection.stroke(Path(output), with: .color(.cyan), lineWidth: 2)
            let side = min(width,height)*0.23
            let circleWidth = side*frameWidth/width, circleHeight = side*frameHeight/height
            let circle = CGRect(x: target.midX-circleWidth/2, y: target.midY-circleHeight/2,
                                width: circleWidth, height: circleHeight)
            projection.stroke(Path(ellipseIn: circle), with: .color(.accentColor), lineWidth: 1.5)
        }
    }
}

struct RatioEditor: View {
    let save: (Int,Int) -> Void
    @State private var width: String
    @State private var height: String

    init(original: String, save: @escaping (Int,Int) -> Void) {
        let parts = original.split(separator: ":")
        _width = State(initialValue: parts.first.map(String.init) ?? "21")
        _height = State(initialValue: parts.last.map(String.init) ?? "9")
        self.save = save
    }

    private var ratio: (Int,Int)? {
        guard let w = Int(width), let h = Int(height), (1...999).contains(w), (1...999).contains(h),
              (0.35...6).contains(Double(w)/Double(h)) else { return nil }
        return (w,h)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                TextField("Width", text: $width).frame(width: 80).accessibilityLabel("Aspect width")
                Text("∶").foregroundStyle(.secondary)
                TextField("Height", text: $height).frame(width: 80).accessibilityLabel("Aspect height")
            }
            Button("Use Ratio") {
                if let ratio { save(ratio.0,ratio.1) }
            }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(ratio == nil)
        }.padding(20)
    }
}
