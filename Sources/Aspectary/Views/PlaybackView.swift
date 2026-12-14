import AVFoundation
import CalibrationCore
import SwiftUI
import UniformTypeIdentifiers

struct PlaybackView: View {
    let liveMeasurement: CalibrationCore.Measurement?
    let squeeze: ScreenSqueeze
    @State private var screenControls = false
    @State private var movie = LocalMovie()
    @State private var horizontal = 100.0
    @State private var vertical = 100.0
    @State private var zoom = 100.0
    @State private var crop = 0.0
    @State private var calibration: CalibrationCore.Measurement?
    @State private var showPattern = false
    @State private var importing = false
    @State private var importCalibration = false
    @State private var error: String?

    private var correction: ManualCorrection {
        ManualCorrection(horizontal: horizontal / 100, vertical: vertical / 100, zoom: zoom / 100)
    }

    private var patternButtonTitle: String {
        guard showPattern else { return "Test Pattern" }
        return movie.title == nil ? "Hide Test Pattern" : "Show Movie"
    }

    private var sourceAspect: Double { showPattern ? 16.0 / 9 : movie.aspect }

    private var pictureAspect: Double {
        let geometry = PlaybackGeometry(viewport: CGSize(width: 1, height: 1), sourceAspect: sourceAspect,
                                        correction: correction, cropPerEdge: 0, measurement: calibration)
        return geometry.aperture.width / geometry.aperture.height
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                if showPattern || movie.title != nil {
                    fittedPicture(in: proxy.size)
                } else {
                    ContentUnavailableView("Open a Local Movie", systemImage: "film",
                                           description: Text("Play a movie file stored on this Mac."))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(.black)
            .clipped()
            .layoutPriority(1)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button("Open Movie…", systemImage: "folder") { openFile(calibration: false) }
                    Button(patternButtonTitle, systemImage: "viewfinder") {
                        movie.player.pause()
                        showPattern.toggle()
                    }
                    Spacer()
                    if let title = movie.title, !showPattern {
                        Text(title).font(.caption).lineLimit(1)
                    }
                    if showPattern || movie.title != nil {
                        Text("\(pictureAspect, format: .number.precision(.fractionLength(2))):1")
                            .font(.caption.monospacedDigit())
                            .accessibilityLabel("Picture aspect ratio")
                    }
                }

                if movie.title != nil, !showPattern { transport }

                HStack(spacing: 14) {
                    adjustment("Horizontal", value: $horizontal, range: 50...150)
                    adjustment("Vertical", value: $vertical, range: 50...150)
                    adjustment("Zoom", value: $zoom, range: 50...150)
                    adjustment("Crop per edge", value: $crop, range: 0...25)
                }

                HStack {
                    Menu("Calibration") {
                        Button("Use Current Measurement") { calibration = liveMeasurement }
                            .disabled(liveMeasurement == nil)
                        Button("Import Calibration…") { openFile(calibration: true) }
                        Button("Remove Calibration") { calibration = nil }.disabled(calibration == nil)
                    }
                    if calibration != nil {
                        Label("Applied", systemImage: "checkmark.circle").font(.caption)
                    }
                    Spacer()
                    Button("Mac Screen Squeeze…", systemImage: "display") { screenControls.toggle() }
                        .popover(isPresented: $screenControls) { ScreenSqueezeControls(squeeze: squeeze) }
                    Button("Reset Framing") {
                        horizontal = 100
                        vertical = 100
                        zoom = 100
                        crop = 0
                        calibration = nil
                    }
                    .disabled(horizontal == 100 && vertical == 100 && zoom == 100 && crop == 0 && calibration == nil)
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(12)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: importCalibration ? [.json] : [.movie]) {
            switch $0 {
            case let .success(url): load(url)
            case let .failure(failure): error = failure.localizedDescription
            }
        }
        .onDisappear { movie.pauseAndCancelOpening() }
    }

    private func fittedPicture(in size: CGSize) -> some View {
        let geometry = PlaybackGeometry(viewport: size, sourceAspect: sourceAspect, correction: correction,
                                        cropPerEdge: crop / 100, measurement: calibration)
        return Color.clear.overlay(alignment: .topLeading) {
            Color.clear.overlay {
                Group {
                    if showPattern {
                        MovingPattern()
                    } else {
                        LocalVideoSurface(player: movie.player)
                    }
                }
                .frame(width: geometry.picture.width, height: geometry.picture.height)
            }
            .frame(width: geometry.aperture.width, height: geometry.aperture.height)
            .clipped()
            .offset(x: geometry.aperture.minX, y: geometry.aperture.minY)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showPattern ? "Moving calibration pattern" : "Movie")
        .accessibilityValue(Text(String(format: "%.2f:1, horizontal %.0f%%, vertical %.0f%%, zoom %.0f%%, crop %.0f%% per edge",
                                        pictureAspect, horizontal, vertical, zoom, crop)))
    }

    private func adjustment(_ name: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(name)
                Spacer()
                TextField(name, value: Binding(get: { value.wrappedValue }, set: {
                    if $0.isFinite { value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) }
                }), format: .number.precision(.fractionLength(0...1)))
                    .accessibilityLabel("\(name) percentage")
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit().frame(width: 49)
                Text("%").foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.rounded() }), in: range)
                .accessibilityLabel(name)
        }
        .font(.caption)
    }

    private var transport: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let player = movie.player
            let elapsed = player.currentTime().seconds
            let position = elapsed.isFinite ? min(movie.duration, max(0, elapsed)) : 0
            let playing = player.rate != 0 || player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            HStack {
                Button(playing ? "Pause Movie" : "Play Movie", systemImage: playing ? "pause.fill" : "play.fill") {
                    if playing {
                        player.pause()
                    } else if movie.duration > 0, position >= movie.duration - 0.1 {
                        player.seek(to: .zero) { finished in if finished { Task { @MainActor in player.play() } } }
                    } else {
                        player.play()
                    }
                }
                .labelStyle(.iconOnly)
                if movie.duration > 0 {
                    Slider(value: Binding(get: { position }, set: {
                        player.seek(to: CMTime(seconds: $0, preferredTimescale: 600),
                                    toleranceBefore: .zero, toleranceAfter: .zero)
                    }), in: 0...movie.duration)
                    .accessibilityLabel("Movie position")
                }
                Text(Duration.seconds(position).formatted(.time(pattern: .minuteSecond)))
                    .font(.caption.monospacedDigit())
                if player.currentItem?.status == .failed {
                    Text("This movie could not be played.").font(.caption)
                }
            }
        }
    }

    private func openFile(calibration: Bool) {
        importCalibration = calibration
        importing = true
    }

    private func load(_ url: URL) {
        error = nil
        if importCalibration {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                calibration = try MeasurementReport.read(from: Data(contentsOf: url)).measurement
            } catch {
                self.error = error.localizedDescription
            }
        } else {
            Task {
                do {
                    if try await movie.open(url) { showPattern = false }
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }
    }
}

@MainActor @Observable
private final class LocalMovie {
    let player = AVPlayer()
    var title: String?
    var aspect = 16.0 / 9
    var duration = 0.0
    private var currentFile: ScopedMovieFile?
    private var request = UUID()

    func pauseAndCancelOpening() {
        request = UUID()
        player.pause()
    }

    func open(_ url: URL) async throws -> Bool {
        let generation = UUID()
        request = generation
        guard url.isFileURL else {
            throw CalibrationError.message("Choose a movie file stored on this Mac.")
        }
        let file = ScopedMovieFile(url: url)
        let asset = AVURLAsset(url: url)
        do {
            let (playable, protected, duration) = try await asset.load(.isPlayable, .hasProtectedContent, .duration)
            guard playable, !protected, let video = try await asset.loadTracks(withMediaType: .video).first else {
                throw CalibrationError.message("Choose a playable movie file. Prime Video downloads open in Prime Video.")
            }
            let (size, transform) = try await video.load(.naturalSize, .preferredTransform)
            let displaySize = CGRect(origin: .zero, size: size).applying(transform).size
            guard displaySize.width.isFinite, displaySize.height.isFinite, displaySize.width > 0, displaySize.height > 0 else {
                throw CalibrationError.message("This movie has no usable video dimensions.")
            }
            guard generation == request else { return false }
            player.pause()
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            currentFile = file
            title = url.deletingPathExtension().lastPathComponent
            aspect = displaySize.width / displaySize.height
            self.duration = duration.seconds.isFinite && duration.seconds > 0 ? duration.seconds : 0
            player.play()
            return true
        } catch {
            guard generation == request else { return false }
            throw error
        }
    }
}

private final class ScopedMovieFile {
    let url: URL
    let scoped: Bool

    init(url: URL) {
        self.url = url
        scoped = url.startAccessingSecurityScopedResource()
    }

    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

private struct LocalVideoSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resize
        view.layer = layer
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct MovingPattern: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let gridWidth = size.width / 16
                let gridHeight = size.height / 9
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.09)))
                var grid = Path()
                for line in 1..<16 {
                    let x = Double(line) * gridWidth
                    grid.move(to: CGPoint(x: x, y: 0))
                    grid.addLine(to: CGPoint(x: x, y: size.height))
                }
                for line in 1..<9 {
                    let y = Double(line) * gridHeight
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                context.stroke(grid, with: .color(.white.opacity(0.22)), lineWidth: 1)
                for inset in [0.025, 0.1, 0.2] {
                    context.stroke(Path(CGRect(origin: .zero, size: size)
                        .insetBy(dx: size.width * inset, dy: size.height * inset)),
                                   with: .color(.orange), lineWidth: 2)
                }
                let ellipse = CGRect(x: center.x - 2 * gridWidth, y: center.y - 2 * gridHeight,
                                     width: 4 * gridWidth, height: 4 * gridHeight)
                context.stroke(Path(ellipseIn: ellipse), with: .color(.white), lineWidth: 3)
                let travel = reduceMotion ? 0 : sin(timeline.date.timeIntervalSince(started) * 1.7)
                let marker = CGRect(x: center.x + travel * size.width * 0.42 - gridWidth / 4,
                                    y: center.y - gridHeight / 4, width: gridWidth / 2,
                                    height: gridHeight / 2)
                context.fill(Path(ellipseIn: marker), with: .color(.cyan))
            }
        }
    }
}
