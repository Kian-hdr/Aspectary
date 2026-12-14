import CalibrationCore
import SwiftUI

struct PhotoReview: View {
    @Bindable var session: ProjectorSession
    @State private var edit: PhotoEdit?
    @State private var edits: [CGPoint] = []
    @State private var referenceFormat = "Aspectary card"

    private enum PhotoEdit: String, CaseIterable, Identifiable {
        case reference = "Reference markers"
        case chart = "Projected markers"
        case boundary = "Visible frame"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let result = session.result {
                SolutionSummary(result: result)
            } else if !session.message.isEmpty {
                Text(session.message).foregroundStyle(.secondary)
            }
            if session.photo == nil && session.result == nil {
                ContentUnavailableView("No photo available", systemImage: "photo",
                                       description: Text("Close this window and import a calibration photo."))
                    .frame(height: 220)
            }
            if let photo = session.photo {
                if let edit {
                    if edit == .reference {
                        Picker("Reference", selection: $referenceFormat) {
                            ForEach(["Aspectary card", "A4 paper", "US Letter paper"], id: \.self) { Text($0) }
                        }.fixedSize()
                    }
                    Text("Click \(edit == .reference && referenceFormat != "Aspectary card" ? "paper corners (portrait)" : edit.rawValue.lowercased()) clockwise from top left (\(edits.count)/4).")
                    Button("Cancel Marking") { self.edit = nil; edits = [] }
                }
                PhotoOverlay(photo: photo, points: session.points, edits: edits, editing: edit != nil) { point in
                    guard let edit else { return }
                    edits.append(point)
                    guard edits.count == 4 else { return }
                    switch edit {
                    case .reference:
                        session.points.reference = edits
                        switch referenceFormat {
                        case "A4 paper": session.points.referenceSize = CGSize(width: 210, height: 297)
                        case "US Letter paper": session.points.referenceSize = CGSize(width: 8.5, height: 11)
                        default: session.points.referenceSize = CGSize(width: 148, height: 98)
                        }
                    case .chart:
                        session.points.chart = edits
                        session.points.variant = session.patternVariant
                    case .boundary: session.points.boundary = edits
                    }
                    self.edit = nil
                    edits = []
                }
                if edit == nil && session.result == nil {
                    HStack {
                        Menu("Mark Corners", systemImage: "scope") {
                            ForEach(PhotoEdit.allCases) { option in Button(option.rawValue) { edit = option; edits = [] } }
                        }
                        Button("Use Marked Corners") { session.analyze(manual: true) }.buttonStyle(.borderedProminent)
                            .disabled(session.busy || session.points.chart.count != 4 ||
                                      (session.hasScalerForPattern && session.points.reference.count != 4))
                    }
                }
            }
        }
        .padding(18)
    }
}

private struct PhotoOverlay: View {
    let photo: CGImage
    let points: PhotoPoints
    let edits: [CGPoint]
    let editing: Bool
    let onPick: (CGPoint) -> Void

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / CGFloat(photo.width), proxy.size.height / CGFloat(photo.height))
            let fit = CGSize(width: CGFloat(photo.width)*scale, height: CGFloat(photo.height)*scale)
            ZStack {
                Image(decorative: photo, scale: 1).resizable()
                Canvas { context, size in
                    let groups: [([CGPoint], Color)] = [(points.boundary,.green), (points.reference,.yellow),
                                                       (points.chart,.orange), (edits,.white)]
                    for (items,color) in groups where !items.isEmpty {
                        let locations = items.map { CGPoint(x: $0.x*size.width, y: $0.y*size.height) }
                        if locations.count == 4 {
                            var path = Path()
                            path.addLines(locations)
                            path.closeSubpath()
                            context.stroke(path, with: .color(color), lineWidth: 2)
                        }
                        for location in locations {
                            context.stroke(Path(ellipseIn: CGRect(x: location.x-5, y: location.y-5, width: 10, height: 10)),
                                           with: .color(color), lineWidth: 2)
                        }
                    }
                }
            }
            .frame(width: fit.width, height: fit.height)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                if editing && fit.width > 0 && fit.height > 0 {
                    onPick(CGPoint(x: location.x/fit.width, y: location.y/fit.height))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("Calibration photo with detected corners")
        }
        .frame(height: 290)
    }
}

private struct SolutionSummary: View {
    let result: PhotoResult
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
            GridRow {
                Text(result.measurement.stretch >= 1 ? "Horizontal stretch" : "Vertical stretch")
                let relative = result.measurement.stretch
                Text(((relative >= 1 ? relative : 1/relative)-1).formatted(.percent.precision(.fractionLength(1))))
            }
            GridRow {
                Text("Crop per edge")
                Text("\(percent(result.measurement.left))/\(percent(result.measurement.right)) left/right · \(percent(result.measurement.top))/\(percent(result.measurement.bottom)) top/bottom")
            }
            GridRow {
                Text("Corrected image")
                Text("\(result.geometry.width) × \(result.geometry.height) px")
            }
        }
        .monospacedDigit()
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(1)))
    }
}
