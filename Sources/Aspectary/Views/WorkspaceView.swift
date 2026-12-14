import AppKit
import CalibrationCore
import SwiftUI
import UniformTypeIdentifiers

private enum WindowSection: Hashable {
    case calibrate
    case manual
    case playback
    case settings
}

struct WorkspaceView: View {
    var launchPhotos: [URL] = []
    @State private var section: WindowSection = .calibrate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var session: ProjectorSession
    let squeeze: ScreenSqueeze
    @State private var accessory: Accessory?
    @State private var pendingPreset: CalibrationProfile?
    @State private var cinemaChoice: Double?
    @State private var approveImportedResult = false
    @State private var importingSettings = false
    @State private var importing = false
    @AppStorage("testing-mode-enabled") private var testingMode = false
    @AppStorage("tv-ratio") private var ratioChoice = "21:9"
    @AppStorage("tv-custom-ratio") private var customAspect = 21.0/9
    @AppStorage("tv-custom-label") private var customLabel = "21:9"
    @State private var editCustomRatio = false
    @State private var overrideHorizontal = 100.0
    @State private var overrideVertical = 100.0
    @State private var linkStretch = false
    @State private var overrideZoom = 100.0
    @AppStorage("manual-ratio") private var manualRatio = "Display"
    @State private var editingManualRatio = false
    @AppStorage("manual-custom-ratio") private var manualCustomAspect = 21.0/9
    @AppStorage("manual-custom-label") private var manualCustomLabel = "21:9"

    private enum Accessory: String, Identifiable {
        case photo, aspect
        var id: String { rawValue }
    }

    private var ratio: (Double, String) {
        switch ratioChoice {
        case "16:9": (16.0/9, "16:9")
        case "2.39:1": (2.39, "2.39:1")
        case "Custom": (customAspect, customLabel)
        default: (21.0/9, "21:9")
        }
    }

    var body: some View {
        TabView(selection: $section) {
            Tab("Calibrate", systemImage: "viewfinder", value: WindowSection.calibrate) { calibrate }
            Tab("Manual", systemImage: "slider.horizontal.3", value: WindowSection.manual) { manualAlignment }
            Tab("Playback", systemImage: "play.rectangle", value: WindowSection.playback) {
                PlaybackView(liveMeasurement: session.alignmentMeasurement, squeeze: squeeze)
            }
            Tab("Settings", systemImage: "gear", value: WindowSection.settings) { settings }
        }
        .navigationTitle("Aspectary")
        .onAppear {
            guard !session.displays.isEmpty else { return }
            let scalerDisplays = session.displays.filter(\.supportsScaler).count
            if !launchPhotos.isEmpty, scalerDisplays <= 1 {
                if testingMode { startTest(importing: launchPhotos) }
                else { session.showPattern(importing: launchPhotos) }
            } else if !testingMode, scalerDisplays == 1, session.applySavedDefaultIfConnected() {
                return
            } else if !testingMode, scalerDisplays == 1, session.selectedDisplaySupportsScaler, session.ports.count == 1,
                      session.profiles.isEmpty, !session.recoveryAvailable {
                session.showPattern()
            }
        }
        .onChange(of: section) { old, new in
            if old == .manual && new != .manual && session.manualPreviewLabel != nil { session.cancel() }
            if new == .manual {
                if session.patternVisible && session.manualPreviewLabel == nil { session.cancel() }
                if let saved = session.savedManualPreview() {
                    overrideHorizontal = saved.correction.horizontal*100
                    overrideVertical = saved.correction.vertical*100
                    overrideZoom = saved.correction.zoom*100
                    if let aspect = saved.aspect, let label = saved.label {
                        if label == "16:9" || label == "21:9" { manualRatio = label }
                        else { manualRatio = "Custom"; manualCustomAspect = aspect; manualCustomLabel = label }
                    } else { manualRatio = "Display" }
                }
            }
        }
        .onChange(of: testingMode) {
            if !testingMode { session.leaveTestingMode() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            session.displayDidChange()
            if !testingMode { session.applySavedDefaultIfConnected() }
        }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
            if session.rotatePatterns, session.patternVisible, session.photo == nil, session.manualPreviewLabel == nil,
               !session.busy, !importing, accessory == nil {
                session.changePattern()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            session.refresh()
        }
        .onExitCommand { if session.patternVisible { session.leavePatternWindow() } }
        .sheet(item: $accessory) { item in
            VStack(spacing: 0) {
                HStack {
                    Text(item == .aspect ? "Custom aspect ratio" : "Photo details").font(.headline)
                    Spacer()
                    Button("Done") { accessory = nil }.keyboardShortcut(.cancelAction)
                }.padding(16)
                Divider()
                switch item {
                case .aspect:
                    RatioEditor(original: editingManualRatio ? manualCustomLabel : customLabel) { width, height in
                        if editingManualRatio {
                            manualCustomAspect = Double(width)/Double(height)
                            manualCustomLabel = "\(width):\(height)"
                            manualRatio = "Custom"
                        } else {
                            customAspect = Double(width)/Double(height)
                            customLabel = "\(width):\(height)"
                            ratioChoice = "Custom"
                        }
                        accessory = nil
                    }.frame(width: 400)
                case .photo: PhotoReview(session: session).frame(width: 620)
                }
            }
        }
        .alert("Use this preset?", isPresented: Binding(get: { pendingPreset != nil }, set: {
            if !$0 { pendingPreset = nil }
        }), presenting: pendingPreset) { profile in
            Button("Apply Preset") {
                session.useProfile(profile, confirmedPlacement: true)
                section = .calibrate
            }
            Button("Cancel", role: .cancel) {}
        } message: { profile in
            Text("Confirm that the projector and its placement match “\(profile.name)”.")
        }
        .confirmationDialog("Apply imported result?", isPresented: $approveImportedResult, titleVisibility: .visible) {
            Button("Apply Result") { session.applyImportedResult() }
        } message: {
            Text("Confirm that the projector, placement, and display mode match the original measurement.")
        }
        .confirmationDialog("Use Cinema Fit?", isPresented: Binding(get: { cinemaChoice != nil }, set: {
            if !$0 { cinemaChoice = nil }
        }), titleVisibility: .visible, presenting: cinemaChoice) { ratio in
            Button("Use Cinema Fit") { session.setCinemaFit(ratio) }
        } message: { _ in
            Text("Use this for a wide movie with bars inside the video. Return to Full Frame if subtitles or picture are missing.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: importingSettings ? [.json] : [.jpeg, .heic, .png],
                      allowsMultipleSelection: !importingSettings) { result in
            do {
                let urls = try result.get()
                if importingSettings, let url = urls.first {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    session.importPresets(url)
                } else {
                    session.importPhotos(urls)
                }
            } catch { session.message = error.localizedDescription }
        }
    }

    private var calibrate: some View {
        ScrollView {
            VStack(spacing: 14) {
                if session.displays.count > 1 {
                    Picker("Display", selection: $session.selectedDisplay) {
                        ForEach(Array(session.displays.enumerated()), id: \.element.id) { index, display in
                            let duplicateName = session.displays.contains { $0.id != display.id && $0.name == display.name }
                            Text(duplicateName ? "\(display.name) (Display \(index + 1))" : display.name)
                                .tag(display.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    .accessibilityLabel("Calibration display")
                    .disabled(session.busy || session.patternVisible || session.awaitingPhoto)
                } else {
                    Label(session.displays.first?.name ?? "No display available", systemImage: "display")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Image(systemName: session.result != nil ? "checkmark.circle" : session.patternVisible ? "camera.viewfinder" : "viewfinder")
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(session.result == nil ? Color.accentColor : Color.green)
                    .accessibilityHidden(true)
                Text(heading).font(.largeTitle.weight(.semibold))
                Text(instructions)
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    .frame(maxWidth: 445)
                if !session.patternVisible, !session.busy, !session.displays.isEmpty, testingMode {
                    ratioControl
                }
                primary
                if session.patternVisible && session.result == nil && !session.busy && session.manualPreviewLabel == nil {
                    HStack(spacing: 16) {
                        Button("Change Pattern") { session.changePattern() }.buttonStyle(.link)
                        if session.photo != nil {
                            Button("Help with Photo") { accessory = .photo }.buttonStyle(.link)
                        }
                    }
                }
                if session.result != nil {
                    if session.hasMeasuredPreview && !testingMode && session.manualPreviewLabel == nil {
                        Button("Save Preview Settings") { session.saveCalibrationPreview() }.buttonStyle(.link)
                    }
                    if !session.message.isEmpty {
                        Text(session.message).font(.callout).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).frame(maxWidth: 415)
                    }
                    if session.photo != nil {
                        Button("View Measurement") { accessory = .photo }.buttonStyle(.link)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 370)
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: heading)
    }

    private var ratioControl: some View {
        HStack(spacing: 10) {
            Picker("Test ratio", selection: $ratioChoice) {
                Text("16:9").tag("16:9")
                Text("21:9").tag("21:9")
                Text("2.39:1 Scope").tag("2.39:1")
                Text("Custom").tag("Custom")
            }.fixedSize()
            if ratioChoice == "Custom" { Button(customLabel + "…") { editingManualRatio = false; accessory = .aspect } }
        }
        .onChange(of: ratioChoice) {
            if ratioChoice == "Custom", !editCustomRatio {
                editCustomRatio = true
                editingManualRatio = false
                accessory = .aspect
            } else if ratioChoice != "Custom" {
                editCustomRatio = false
            }
        }
    }

    private var heading: String {
        if let preview = session.manualPreviewLabel { return preview }
        if session.busy { return session.photo == nil ? "Opening calibration" : "Measuring your photo" }
        if session.result != nil {
            return session.patternVisible ? "Corrected \(session.testAspectLabel.map { $0 + " " } ?? "")preview" : "Calibration ready"
        }
        if session.patternVisible { return session.photo == nil ? "Take one photo" : "Try another photo" }
        if session.awaitingPhoto { return "Import your photo" }
        return testingMode && !session.displays.isEmpty ? "Test your display" : "Calibrate your display"
    }

    private var instructions: String {
        if session.manualPreviewLabel != nil { return "Check the complete border and the center square on the external display." }
        if session.busy { return "Keep the display connected." }
        if session.result != nil {
            return session.patternVisible ? "The corrected pattern is displayed full-screen." : "The measurement is ready."
        }
        if session.patternVisible {
            if !session.message.isEmpty { return session.message }
            return session.hasScalerForPattern
                ? "Take a 1× photo of the whole pattern with the reference card flat beside it."
                : "Photograph the full pattern straight on, then import one or more photos."
        }
        if !session.message.isEmpty { return session.message }
        if session.awaitingPhoto { return "Choose the photo you took of the full calibration pattern." }
        if session.displays.isEmpty { return "Connect or wake a display to begin." }
        return testingMode
            ? "Choose an aspect ratio for this test."
            : "Show the pattern, photograph the screen you want to correct, then double-click the pattern or press Esc to import your photo."
    }

    @ViewBuilder private var primary: some View {
        if session.manualPreviewLabel != nil {
            prominent("Close Preview", symbol: "xmark") { session.cancel() }
        } else if session.busy {
            ProgressView().controlSize(.small)
        } else if session.result == nil && (session.patternVisible || session.awaitingPhoto) {
            prominent("Import Photo…", symbol: "photo") { importingSettings = false; importing = true }
            if session.awaitingPhoto {
                Button("Show Pattern Again") { session.showPattern() }.buttonStyle(.link)
                Button("Cancel Calibration") { session.cancel() }.buttonStyle(.link)
            }
        } else if session.patternVisible {
            if testingMode { prominent("Done", symbol: "checkmark") { session.cancel() } }
            else { prominent("Show Desktop", symbol: "display") { session.showDesktop() } }
        } else if session.result != nil, session.cinemaProfile != nil, !session.currentIsDefault, !testingMode {
            prominent("Save as Display Default", symbol: "checkmark") { session.saveCurrentDisplayDefault() }
        } else if !session.displays.isEmpty {
            if testingMode {
                prominent("Show TV Test", symbol: "display") { startTest() }
            } else {
                prominent("Show Calibration Image", symbol: "viewfinder") { session.showPattern() }
            }
        }
    }

    private func startTest(importing photos: [URL] = []) {
        guard testingMode else { return }
        session.showPattern(tvTest: true, aspect: ratio.0, label: ratio.1, importing: photos)
    }

    @ViewBuilder private func prominent(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        if #available(macOS 26, *) {
            Button(title, systemImage: symbol, action: action)
                .buttonStyle(.glassProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        } else {
            Button(title, systemImage: symbol, action: action)
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
        }
    }

    private var manualCorrection: ManualCorrection {
        ManualCorrection(horizontal: overrideHorizontal/100, vertical: overrideVertical/100, zoom: overrideZoom/100)
    }

    private var manualAspect: (Double?, String?) {
        switch manualRatio {
        case "16:9": (16.0/9, "16:9")
        case "21:9", "CinemaScope": (21.0/9, "21:9")
        case "Custom": (manualCustomAspect, manualCustomLabel)
        default: (nil, nil)
        }
    }

    private struct ManualPreviewInput: Equatable {
        let correction: ManualCorrection
        let aspect: Double?
        let label: String?
    }

    private func resetManualSettings() {
        linkStretch = false
        overrideHorizontal = 100
        overrideVertical = 100
        overrideZoom = 100
        manualRatio = "Display"
    }

    private var manualAlignment: some View {
        let preview = ManualPreviewInput(correction: manualCorrection, aspect: manualAspect.0, label: manualAspect.1)
        return Form {
            Section("HDMI Output") {
                DisplayCorrectionToggle(session: session)
                Text(session.correctionMenuStatus).font(.caption).foregroundStyle(.secondary)
            }
            Section("Preview") {
                Picker("Preview aspect ratio", selection: $manualRatio) {
                    ForEach(["Display", "16:9", "21:9", "Custom"], id: \.self) { Text($0) }
                }
                if manualRatio == "Custom" {
                    Button("Edit \(manualCustomLabel)…") { editingManualRatio = true; accessory = .aspect }
                }
                FramingGuide(correction: preview.correction, aspect: preview.aspect ?? 16.0/9)
                    .frame(height: 145)
                    .accessibilityLabel("Centered framing preview")
                if session.manualPreviewLabel != nil {
                    Button("Close Preview") { session.cancel() }
                } else {
                    Button("Show on Display") {
                        session.showManualPreview(preview.correction, aspect: preview.aspect, label: preview.label)
                    }
                    .disabled(session.displays.isEmpty || session.patternVisible || session.busy)
                }
            }
            Section("Alignment") {
                sliderField("Horizontal Stretch (%)", value: Binding(get: { overrideHorizontal }, set: {
                    overrideHorizontal = $0
                    if linkStretch { overrideVertical = $0 }
                }), range: 50...150)
                sliderField("Vertical Stretch (%)", value: Binding(get: { overrideVertical }, set: {
                    overrideVertical = $0
                    if linkStretch { overrideHorizontal = $0 }
                }), range: 50...150)
                Toggle("Link Stretch", isOn: $linkStretch)
                sliderField("Zoom (%)", value: $overrideZoom, range: 50...150)
                Button("Reset Manual Settings", action: resetManualSettings)
                if let measured = session.alignmentMeasurement {
                    Button("Use Measured Values") {
                        let width = min(1,measured.stretch)/measured.stretch
                        let height = min(1,measured.stretch)
                        linkStretch = false
                        overrideHorizontal = min(150,max(50,width*100))
                        overrideVertical = min(150,max(50,height*100))
                        if let fitted = try? measured.correctedGeometry(for: .hd),
                           let base = try? ManualCorrection(stretch: measured.stretch, zoom: 1).geometry(for: .hd) {
                            overrideZoom = min(150,max(50,100*Double(fitted.width)/Double(base.width)))
                        }
                    }
                }
                if session.selectedDisplaySupportsScaler && !session.selectedPort.isEmpty {
                    Button("Apply as Display Default") {
                        if session.manualPreviewLabel != nil { session.cancel() }
                        session.applyManualOverride(preview.correction)
                    }.disabled(session.displays.isEmpty || session.busy ||
                               (session.patternVisible && session.manualPreviewLabel == nil))
                } else {
                    Button("Save Preview Settings") {
                        session.saveManualPreview(preview.correction, aspect: preview.aspect, label: preview.label)
                    }.disabled(session.displays.isEmpty || session.busy ||
                               (session.patternVisible && session.manualPreviewLabel == nil))
                    Text("Preview settings apply to Aspectary. Use a scaler to apply them to other players.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !session.message.isEmpty { Text(session.message).foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
        .focusedSceneValue(\.resetManualSettings, resetManualSettings)
        .onAppear { if manualRatio == "CinemaScope" { manualRatio = "21:9" } }
        .onChange(of: preview) {
            guard session.manualPreviewLabel != nil, section == .manual else { return }
            session.showManualPreview(preview.correction, aspect: preview.aspect, label: preview.label)
        }
    }

    private func sliderField(_ label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        LabeledContent(label) {
            HStack(spacing: 10) {
                Slider(value: value, in: range).labelsHidden().accessibilityLabel(label)
                TextField(label, value: value, format: .number.precision(.fractionLength(0...1)))
                    .labelsHidden().monospacedDigit().frame(width: 62)
            }
            .frame(maxWidth: 265)
        }
    }

    private var settings: some View {
        Form {
            Section("Display") {
                Picker("Display", selection: $session.selectedDisplay) {
                    if session.displays.isEmpty { Text("No display available").tag(CGDirectDisplayID(0)) }
                    ForEach(session.displays) { display in Text(display.name).tag(display.id) }
                }
                .disabled(session.patternVisible || session.busy)
                Picker("Scaler", selection: $session.selectedPort) {
                    Text("Preview only").tag("")
                    ForEach(session.ports, id: \.self) { port in Text(URL(fileURLWithPath: port).lastPathComponent).tag(port) }
                }
                .disabled(session.patternVisible || session.busy)
                Toggle("Rotate calibration patterns", isOn: $session.rotatePatterns)
                if let zoomSettings = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Zoom") {
                    Link("macOS Screen Zoom Settings…", destination: zoomSettings)
                }
                Button("Refresh Displays and Adapters") { session.refresh() }
                    .disabled(session.busy || session.patternVisible)
                if session.patternVisible { Button("Close Pattern") { session.cancel() } }
            }
            Section("Testing") {
                Toggle("Testing Mode", isOn: $testingMode).disabled(session.busy)
                if testingMode {
                    ratioControl
                    Button("Show TV Test") {
                        section = .calibrate
                        startTest()
                    }.disabled(session.displays.isEmpty || session.patternVisible || session.busy)
                    Button("Show Alignment Preview") {
                        section = .calibrate
                        session.showAlignmentPreview(aspect: ratio.0, label: ratio.1, testing: true)
                    }.disabled(session.displays.isEmpty || session.patternVisible || session.busy)
                }
            }
            Section("Presets") {
                TextField("Preset name", text: $session.profileName)
                ForEach(session.profiles) { profile in
                    Button(profile.name) { pendingPreset = profile }
                        .disabled(!session.selectedDisplaySupportsScaler || session.selectedPort.isEmpty || session.patternVisible || session.busy)
                }
                Button("Save Current as Preset") { session.saveExistingPreset() }
                    .disabled(!session.selectedDisplaySupportsScaler || session.selectedPort.isEmpty || session.patternVisible || session.busy)
                Button("Import Presets or Result…") { importingSettings = true; importing = true }
                    .disabled(session.patternVisible || session.busy)
                Button("Export Presets…") { session.exportPresets() }.disabled(session.profiles.isEmpty)
                if let imported = session.importedReport {
                    LabeledContent("Imported correction", value: "\(imported.correction.width) × \(imported.correction.height) px")
                    if imported.usedReference && imported.previewOnly != true {
                        Button("Apply Imported Result…") { approveImportedResult = true }
                            .disabled(session.patternVisible || session.selectedPort.isEmpty || !session.selectedDisplaySupportsScaler)
                    }
                }
            }
            if session.cinemaProfile?.measurement != nil {
                Section("Cinema Fit") {
                    Button("Full Frame") { session.setCinemaFit(nil) }.disabled(!session.isCinemaFit)
                    Button("2.35:1 CinemaScope") { cinemaChoice = 2.35 }
                    Button("2.39:1 Scope") { cinemaChoice = 2.39 }
                    Button("21:9") { cinemaChoice = 21.0/9 }
                }
                .disabled(session.patternVisible || session.selectedPort.isEmpty)
            }
            Section("Files and recovery") {
                if session.hasCorrectionMenu {
                    DisplayCorrectionToggle(session: session)
                }
                Button("Export Calibration Image…") { session.exportPattern() }
                Button("Save Reference Card…") { session.selectCardLocation() }
                if session.portableResult != nil {
                    Button("Copy Result as JSON") { session.copyResult() }
                    Button("Send Correction to Fillframe") { session.sendFillframeCorrection(enabled: true) }
                    Button("Export Result…") { session.exportResult() }
                }
                Button("Turn Off Fillframe Correction") { session.sendFillframeCorrection(enabled: false) }
                Button("Restore Previous Settings") { session.restore() }.disabled(!session.recoveryAvailable || session.busy)
            }
            AboutAspectaryView()
            if !session.message.isEmpty { Text(session.message).foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
    }
}
