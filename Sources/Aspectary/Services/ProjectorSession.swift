import AppKit
import CalibrationCore
import Foundation
import OSLog

private struct CalibrationSession {
    let display: ProjectorSession.Display
    let raster: Raster
    let connection: ScalerConnection?
    let port: String
    let tvTest: Bool
    let displayRaster: Raster
}

@MainActor
@Observable
final class ProjectorSession {
    struct Display: Identifiable {
        let id: CGDirectDisplayID
        let name: String
        let key: String
        let raster: Raster
        let supportsScaler: Bool

        func matches(_ other: Self) -> Bool {
            id == other.id && key == other.key
        }
    }

    var displays: [Display] = []
    var ports: [String] = []
    var selectedDisplay: CGDirectDisplayID = 0
    var selectedPort = ""
    var selectedDisplaySupportsScaler: Bool {
        displays.first { $0.id == selectedDisplay }?.supportsScaler == true
    }
    var awaitingPhoto: Bool { activeSession != nil && result == nil && !patternVisible }
    var hasMeasuredPreview: Bool {
        result != nil && !resultIsTest && displays.contains {
            $0.id == selectedDisplay && resultDisplay?.matches($0) == true
        }
    }
    var profileName = "My projector"
    var profiles: [CalibrationProfile] = []
    var photo: CGImage?
    var points = PhotoPoints()
    var result: PhotoResult?
    private var resultDisplay: Display?
    var message = ""
    var busy = false
    var patternVisible = false
    var patternVariant: PatternVariant = .cyan
    var testAspectLabel: String?
    var manualPreviewLabel: String?
    private var manualPreviewIsTesting = false
    private var resultIsTest = false
    var rotatePatterns = true
    var patternRotationSuspended = false
    var resultRaster = Raster.hd
    var importedReport: MeasurementReport?
    var portableResult: MeasurementReport? {
        importedReport ?? result.map { MeasurementReport(result: $0, raster: resultRaster, previewOnly: resultIsTest) }
    }
    var cinemaProfile: CalibrationProfile?
    var isCinemaFit = false
    var hasScalerForPattern: Bool { activeSession?.connection != nil }
    var currentPatternIsTest: Bool { activeSession?.tvTest == true }
    var recoveryAvailable = false

    private var activeSession: CalibrationSession?
    private var patternWindow: PatternWindow?
    @ObservationIgnored private var patternRotation: Task<Void, Never>?
    private var previewDisplayKey: String?
    private var lastPreviewLogTime = -Double.infinity
    private var photoGeneration = 0
    private let displayLog = Logger(subsystem: "me.kiankonrad.aspectary", category: "Display")
    private let directory = URL.applicationSupportDirectory.appending(path: "Aspectary", directoryHint: .isDirectory)

    private struct SavedPreview: Codable {
        let correction: ManualCorrection
        let aspect: Double?
        let label: String?
    }

    private var previewFile: URL { directory.appending(path: "Manual_Previews.json") }
    private var defaultFile: URL { directory.appending(path: "Display_Default.json") }
    private var latestPreviewFile: URL { directory.appending(path: "Calibration_Previews.json") }
    private var attemptedDefault: String?
    var currentIsDefault = false
    var hardwareCorrectionActive = false
    private var verifiedCorrectionPort: String?
    private let defaultEnabledKey = "display-default-enabled"

    var selectedCorrectionIsOn: Bool {
        guard selectedPort == verifiedCorrectionPort, hardwareCorrectionActive,
              let display = displays.first(where: { $0.id == selectedDisplay }) else { return false }
        return cinemaProfile?.displayKey == display.key
    }

    var hasCorrectionMenu: Bool {
        selectedDisplaySupportsScaler && !selectedPort.isEmpty && (selectedCorrectionIsOn || savedDefaultForSelectedDisplay != nil)
    }

    var canToggleCorrection: Bool {
        !busy && !patternVisible && selectedDisplaySupportsScaler && !selectedPort.isEmpty &&
        (hardwareCorrectionActive ? selectedCorrectionIsOn && recoveryAvailable : savedDefaultForSelectedDisplay != nil)
    }

    var correctionMenuStatus: String {
        if selectedPort.isEmpty { return "Inline scaler disconnected" }
        if selectedCorrectionIsOn { return "Correction on" }
        if hardwareCorrectionActive { return "Correction is active on another display or adapter." }
        if savedDefaultForSelectedDisplay == nil { return "No saved display correction" }
        return "Correction off"
    }

    private var savedDefaultForSelectedDisplay: CalibrationProfile? {
        guard let display = displays.first(where: { $0.id == selectedDisplay }),
              let saved = try? JSONDecoder().decode(CalibrationProfile.self, from: Data(contentsOf: defaultFile)),
              saved.displayKey == display.key else { return nil }
        return saved
    }

    func toggleHardwareCorrection() {
        guard canToggleCorrection else { return }
        if hardwareCorrectionActive { restore(clearDefault: false, suspendDefault: true) }
        else { applySavedDefaultIfConnected(force: true) }
    }

    private var recoveryPath: URL { directory.appending(path: "Restore.json") }
    private var profilePath: URL { directory.appending(path: "Profiles.json") }

    init() {
        profiles = (try? JSONDecoder().decode([CalibrationProfile].self, from: Data(contentsOf: profilePath))) ?? []
        refresh()
    }

    func refresh() {
        displays = NSScreen.screens.compactMap { screen in
            guard let id = screen.aspectaryID, CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay else { return nil }
            return Self.descriptor(for: screen)
        }
        if !displays.contains(where: { $0.id == selectedDisplay }) { selectedDisplay = displays.first(where: \.supportsScaler)?.id ?? displays.first?.id ?? 0 }
        ports = SerialTransport.ports()
        if !ports.contains(selectedPort) { selectedPort = ports.count == 1 ? ports[0] : "" }
        recoveryAvailable = FileManager.default.fileExists(atPath: recoveryPath.path)
    }

    static func descriptor(for screen: NSScreen) -> Display? {
        guard let id = screen.aspectaryID else { return nil }
        let mode = CGDisplayCopyDisplayMode(id)
        let backing = screen.convertRectToBacking(CGRect(origin: .zero, size: screen.frame.size))
        let width = mode?.pixelWidth ?? Int(backing.width.rounded())
        let height = mode?.pixelHeight ?? Int(backing.height.rounded())
        guard width >= 320, height >= 240 else { return nil }
        let key = "\(CGDisplayVendorNumber(id)):\(CGDisplayModelNumber(id)):\(CGDisplaySerialNumber(id)):\(width)x\(height)@\(mode?.refreshRate ?? 0):\(CGDisplayRotation(id))"
        let mirrored = CGDisplayIsInMirrorSet(id) != 0
        let name = mirrored ? "\(screen.localizedName) (Mirrored)" : screen.localizedName
        return Display(id: id, name: name, key: key + mirrorSuffix(for: id), raster: Raster(width, height),
                       supportsScaler: CGDisplayIsBuiltin(id) == 0 && !mirrored)
    }

    private static func mirrorSuffix(for id: CGDirectDisplayID) -> String {
        guard CGDisplayIsInMirrorSet(id) != 0 else { return "" }
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return "|mirror" }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return "|mirror" }
        let destinations = ids.prefix(Int(count)).filter { CGDisplayMirrorsDisplay($0) == id }.map {
            "\(CGDisplayVendorNumber($0)):\(CGDisplayModelNumber($0)):\(CGDisplaySerialNumber($0))"
        }.sorted()
        return "|mirror:" + destinations.joined(separator: ",")
    }

    var screenCalibration: ScreenCalibration? {
        guard !busy else { return nil }
        let display = displays.first { $0.id == selectedDisplay }
        if let display, let result, !resultIsTest, resultDisplay?.matches(display) == true {
            let report = MeasurementReport(result: result, raster: resultRaster, previewOnly: false)
            return ScreenCalibration(displayKey: display.key, displayName: display.name, report: report)
        }
        let saved = savedScreenCalibrations
        if let display, let calibration = saved.first(where: {
            $0.displayKey == display.key && $0.report.outputRaster == display.raster
        }) { return calibration }
        return saved.count == 1 ? saved.first : nil
    }

    var savedScreenCalibrations: [ScreenCalibration] {
        let stored = (try? JSONDecoder().decode([String: MeasurementReport].self,
                                               from: Data(contentsOf: latestPreviewFile))) ?? [:]
        return stored.keys.sorted().enumerated().compactMap { index, key in
            guard let report = stored[key], report.previewOnly != true,
                  (try? report.measurement.correctedGeometry(for: report.outputRaster)) == report.correction else {
                return nil
            }
            let displayName = displays.first { $0.key == key }?.name
            let fallback = stored.count == 1 ? "Saved Calibration" : "Saved Calibration \(index + 1)"
            return ScreenCalibration(displayKey: key, displayName: displayName ?? fallback, report: report)
        }
    }

    func screen(for calibration: ScreenCalibration) -> NSScreen? {
        NSScreen.screens.first { Self.descriptor(for: $0)?.key == calibration.displayKey }
    }

    func dismissPreviewAfterSync() {
        if patternVisible { closePattern() }
        activeSession = nil
        message = "Calibration synced from the menu bar."
    }

    func displayDidChange() {
        let target = activeSession?.display
        let previewKey = previewDisplayKey
        refresh()
        let targetMissing = target.map { target in !displays.contains(where: target.matches) } ?? false
        let previewMissing = previewKey.map { key in !displays.contains { $0.key == key } } ?? false
        if targetMissing || previewMissing {
            closePattern()
            activeSession = nil
            photoGeneration += 1
            message = "Display disconnected or changed. MacBook playback remains available."
        }
    }

    func selectCardLocation() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Aspectary_Reference_Card.pdf"
        panel.allowedContentTypes = [.pdf]
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do { try CalibrationPattern.saveCard(to: url); self.message = "Reference card saved." }
            catch { self.message = error.localizedDescription }
        }
    }

    func showPattern(tvTest: Bool = false, aspect: Double = 21.0/9, label: String = "21:9",
                     importing photos: [URL] = []) {
        guard !busy, let display = displays.first(where: { $0.id == selectedDisplay }) else { return }
        let port = tvTest || !display.supportsScaler ? "" : selectedPort
        let journal = recoveryPath
        busy = true
        message = ""
        result = nil
        resultIsTest = false
        currentIsDefault = false
        importedReport = nil
        photo = nil
        points = PhotoPoints()
        activeSession = nil
        Task { [self] in
            do {
                let setup = try await Task.detached { () throws -> (Raster, ScalerConnection?) in
                    guard !port.isEmpty else { return (display.raster, nil) }
                    let scaler = ExtronScaler(try SerialTransport(path: port))
                    let connection = try scaler.connection()
                    let raster = connection.outputRaster
                    guard abs(connection.inputRaster.aspect / raster.aspect - 1) <= 0.008 else {
                        throw CalibrationError.message("In Displays, select a Mac HDMI resolution with the same shape as the scaler output. The current scaler output is \(raster.width) × \(raster.height).")
                    }
                    let baseline = Geometry(width: raster.width, height: raster.height)
                    try scaler.apply(baseline, expected: connection) { backup in
                        try Self.retainOriginal(backup, at: journal)
                    }
                    return (raster, connection)
                }.value
                refresh()
                guard displays.contains(where: { $0.id == display.id && $0.key == display.key }),
                      let screen = NSScreen.screens.first(where: { $0.aspectaryID == display.id }) else {
                    throw CalibrationError.message("The selected display changed. Reconnect it and choose Restore if needed.")
                }
                let measurementRaster = tvTest ? CalibrationPattern.testRaster(on: display.raster, aspect: aspect) : setup.0
                activeSession = CalibrationSession(display: display, raster: measurementRaster,
                                                   connection: setup.1, port: port, tvTest: tvTest, displayRaster: display.raster)
                let chart = CalibrationPattern.displayChart(tvTest ? display.raster : setup.0,
                                                            variant: patternVariant, test: tvTest, targetRaster: measurementRaster)
                present(chart: chart, on: screen)
                startPatternRotationIfNeeded()
                testAspectLabel = tvTest ? label : nil
                let modeLabel = tvTest ? "Test \(label)" : "Calibration"
                displayLog.notice("\(modeLabel, privacy: .public) pattern displayed. Pattern raster: \(measurementRaster.width, privacy: .public) × \(measurementRaster.height, privacy: .public).")
                message = ""
                if !photos.isEmpty {
                    busy = false
                    importPhotos(photos)
                    return
                }
            } catch { message = error.localizedDescription }
            refresh()
            busy = false
        }
    }

    func changePattern() {
        guard !busy, let session = activeSession,
              let display = displays.first(where: session.display.matches),
              let screen = NSScreen.screens.first(where: { $0.aspectaryID == display.id }) else { return }
        patternVariant = patternVariant.next
        result = nil
        photo = nil
        points = PhotoPoints()
        points.variant = patternVariant
        message = ""
        present(chart: CalibrationPattern.displayChart(session.tvTest ? session.displayRaster : session.raster, variant: patternVariant,
                                                       test: session.tvTest, targetRaster: session.raster), on: screen)
        startPatternRotationIfNeeded()
    }

    private func startPatternRotationIfNeeded() {
        guard patternRotation == nil else { return }
        patternRotation = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) }
                catch { return }
                guard let self, self.patternVisible else { return }
                if self.rotatePatterns, !self.patternRotationSuspended, !self.busy,
                   self.photo == nil, self.result == nil, self.manualPreviewLabel == nil {
                    self.changePattern()
                }
            }
        }
    }

    func exportPattern() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Aspectary_Calibration_\(patternVariant.name).png"
        panel.allowedContentTypes = [.png]
        let variant = patternVariant
        let raster = activeSession?.raster ?? displays.first(where: { $0.id == selectedDisplay })?.raster ?? .hd
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do { try CalibrationPattern.saveChart(to: url, variant: variant, raster: raster) }
            catch { self.message = error.localizedDescription }
        }
    }

    func exportResult() {
        guard let report = portableResult else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Aspectary_Measurement.json"
        panel.allowedContentTypes = [.json]
        panel.begin { code in
            guard code == .OK, let url = panel.url else { return }
            do { try report.json().write(to: url, options: .atomic) }
            catch { self.message = error.localizedDescription }
        }
    }

    func sendFillframeCorrection(enabled: Bool) {
        guard !enabled || portableResult != nil else { return }
        do {
            try FillframeBridge.publish(enabled ? portableResult : nil)
            message = enabled ? "Correction sent to linked Fillframe tabs." : "Fillframe correction turned off."
        } catch { message = error.localizedDescription }
    }

    func copyResult() {
        guard let report = portableResult else { return }
        do {
            let json = try report.json()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(String(decoding: json, as: UTF8.self), forType: .string)
            message = "Measurement copied as JSON."
        } catch { message = error.localizedDescription }
    }

    func importPhotos(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        do {
            let images = try urls.prefix(8).compactMap { url -> CGImage? in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if urls.count > 1 { return try? CalibrationPattern.loadPhoto(url) }
                return try CalibrationPattern.loadPhoto(url)
            }
            guard let first = images.first else { throw CalibrationError.message("None of the selected photos could be read.") }
            photo = first
            points = PhotoPoints()
            result = nil
            importedReport = nil
            analyze(additionalPhotos: Array(images.dropFirst()))
        } catch { message = error.localizedDescription }
    }

    func analyze(manual: Bool = false, additionalPhotos: [CGImage] = []) {
        guard let photo, !busy else { return }
        let session = activeSession
        let raster = session?.raster ?? .hd
        let allowApproximation = session?.connection == nil
        let currentPoints = points
        photoGeneration += 1
        let generation = photoGeneration
        busy = true
        message = "Measuring photo…"
        Task {
            let analysis = await Task.detached { () -> (CGImage, PhotoPoints?, Result<PhotoResult, Error>) in
                let detector = PhotoDetector()
                var bestPreview: (CGImage, PhotoPoints?, Result<PhotoResult, Error>)?
                var firstFailure: (CGImage, PhotoPoints?, Result<PhotoResult, Error>)?
                for candidate in [photo] + additionalPhotos {
                    var detected: PhotoPoints?
                    do {
                        let marks = manual ? currentPoints : try detector.marks(in: candidate)
                        detected = marks
                        let result = try detector.analyze(candidate, raster: raster, points: marks,
                                                          allowApproximation: allowApproximation)
                        if result.usedReference { return (candidate, detected, .success(result)) }
                        if bestPreview == nil { bestPreview = (candidate, detected, .success(result)) }
                    } catch {
                        if firstFailure == nil || (detected?.chart.count ?? 0) > (firstFailure?.1?.chart.count ?? 0) {
                            firstFailure = (candidate, detected, .failure(error))
                        }
                    }
                }
                return bestPreview ?? firstFailure ?? (photo, nil, .failure(CalibrationError.message("Could not measure a photo.")))
            }.value
            guard generation == photoGeneration else {
                busy = false
                if session?.connection != nil, recoveryAvailable, !patternVisible { restore(clearDefault: false) }
                return
            }
            self.photo = analysis.0
            if let marks = analysis.1 { points = marks }
            switch analysis.2 {
            case .success(let measured):
                result = measured
                resultDisplay = session?.display
                resultIsTest = session?.tvTest == true
                resultRaster = raster
                points = measured.points
                if let session, let connection = session.connection,
                   displays.contains(where: session.display.matches) {
                    await apply(measured.geometry, expected: connection, port: session.port, display: session.display.key,
                                measurement: measured.measurement)
                } else if let session,
                          let display = displays.first(where: session.display.matches),
                          let screen = NSScreen.screens.first(where: { $0.aspectaryID == display.id }) {
                    present(chart: CalibrationPattern.displayChart(session.tvTest ? session.displayRaster : session.raster,
                                                                  variant: measured.points.variant, corrected: measured.geometry,
                                                                  test: session.tvTest, targetRaster: session.raster), on: screen)
                    displayLog.notice("Corrected chart displayed. Output box: \(measured.geometry.width, privacy: .public) × \(measured.geometry.height, privacy: .public). Reference card: \(measured.usedReference, privacy: .public).")
                    message = measured.usedReference
                        ? "Check that the center is square and the white frame is visible."
                        : "Straight-on estimate. The TV is showing Aspectary’s corrected preview."
                } else {
                    closePattern()
                    message = "Measurement ready. Connect a supported HDMI scaler to apply it to playback."
                }
            case .failure(let error): message = error.localizedDescription
            }
            busy = false
        }
    }

    private func apply(_ geometry: Geometry, expected: ScalerConnection, port: String, display: String,
                       saveProfile: Bool = true, profileToActivate: CalibrationProfile? = nil, usingCinema: Bool = false,
                       measurement: CalibrationCore.Measurement? = nil, saveAsDefault: Bool = false) async {
        let journal = recoveryPath
        do {
            let correctionChangesOutput = try await Task.detached {
                try ExtronScaler(SerialTransport(path: port)).apply(geometry, expected: expected) { backup in
                    try Self.retainOriginal(backup, at: journal)
                }
                guard let backup = try? JSONDecoder().decode(Recovery.self, from: Data(contentsOf: journal)),
                      backup.connection == expected else {
                    throw CalibrationError.message("The scaler already has this geometry, but Aspectary has no original geometry to restore. Make a different adjustment to establish a restore point.")
                }
                return backup.original != geometry
            }.value
            if saveProfile {
                cinemaProfile = try saveCurrent(geometry: geometry, connection: expected, displayKey: display,
                                                measurement: measurement)
            } else if let profileToActivate {
                cinemaProfile = profileToActivate
            }
            hardwareCorrectionActive = correctionChangesOutput
            verifiedCorrectionPort = correctionChangesOutput ? port : nil
            isCinemaFit = usingCinema && correctionChangesOutput
            closePattern()
            activeSession = nil
            message = correctionChangesOutput
                ? "Correction applied and read back. Move your player to the projector and enter full screen."
                : "The output matches the original geometry. Display Correction is off."
            if saveAsDefault && correctionChangesOutput { saveCurrentDisplayDefault() }
            if usingCinema {
                message = "Cinema Fit applied. Use Full Frame for other titles or if subtitles are cut off."
            }
            if !expected.hdcpAuthorized { message += " HDCP authorization is off at the Extron input." }
        } catch {
            message = error.localizedDescription
        }
        refresh()
    }

    @discardableResult
    private func saveCurrent(geometry: CalibrationCore.Geometry, connection: ScalerConnection, displayKey: String,
                             measurement: CalibrationCore.Measurement? = nil) throws -> CalibrationProfile {
        let cleanName = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = cleanName.isEmpty ? "My projector" : String(cleanName.prefix(80))
        let profile = CalibrationProfile(name: name, connection: connection, displayKey: displayKey, geometry: geometry, measurement: measurement)
        var updated = profiles.filter { $0.id.caseInsensitiveCompare(profile.id) != .orderedSame }
        updated.append(profile)
        try Self.save(updated, at: profilePath)
        profiles = updated
        return profile
    }

    func saveExistingPreset() {
        guard !busy, !patternVisible, selectedDisplaySupportsScaler, !selectedPort.isEmpty,
              let display = displays.first(where: { $0.id == selectedDisplay }) else { return }
        let port = selectedPort
        busy = true
        Task {
            defer { busy = false }
            do {
                let live = try await Task.detached {
                    let scaler = ExtronScaler(try SerialTransport(path: port))
                    return (try scaler.connection(), try scaler.geometry())
                }.value
                guard displays.contains(where: { $0.id == display.id && $0.key == display.key }) else {
                    throw CalibrationError.message("The selected display changed. Connect it and try again.")
                }
                try saveCurrent(geometry: live.1, connection: live.0, displayKey: display.key)
                message = "Current scaler geometry saved as a preset."
            } catch { message = error.localizedDescription }
        }
    }

    func exportPresets() {
        guard !profiles.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Aspectary_Presets.json"
        panel.allowedContentTypes = [.json]
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do {
                try PresetArchive(presets: self.profiles).write(to: url)
                self.message = "Presets exported."
            } catch { self.message = error.localizedDescription }
        }
    }

    func importPresets(_ url: URL) {
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard (1...262_144).contains(size) else { throw CalibrationError.message("The JSON file is empty or too large.") }
            let data = try Data(contentsOf: url)
            if let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], object["measurement"] != nil {
                importedReport = try MeasurementReport.read(from: data)
                message = "Measurement imported. Use it only on the same projector and placement."
                return
            }
            let archive = try PresetArchive.read(from: url)
            let merged = archive.merged(with: profiles)
            try Self.save(merged, at: profilePath)
            profiles = merged
            message = "Presets imported. Select one in Use Saved Preset to apply it."
        } catch { message = "Could not import presets. " + error.localizedDescription }
    }

    func useProfile(_ profile: CalibrationProfile, confirmedPlacement: Bool) {
        guard confirmedPlacement, !busy, !patternVisible,
              let display = displays.first(where: { $0.id == selectedDisplay }), !selectedPort.isEmpty else { return }
        let port = selectedPort
        busy = true
        Task {
            defer { busy = false }
            do {
                let current = try await Task.detached {
                    try ExtronScaler(SerialTransport(path: port)).connection()
                }.value
                guard current.outputRate == profile.connection.outputRate,
                      current.outputRaster == profile.connection.outputRaster,
                      abs(current.inputRaster.aspect / profile.connection.inputRaster.aspect - 1) <= 0.008,
                      displays.contains(where: { $0.id == display.id && $0.key == display.key }) else {
                    throw CalibrationError.message("The current signal mode does not match this preset. Use the preset’s HDMI mode or recalibrate.")
                }
                let activated = CalibrationProfile(name: profile.name, connection: current, displayKey: display.key,
                                                    geometry: profile.geometry, measurement: profile.measurement)
                await apply(profile.geometry, expected: current, port: port, display: display.key,
                            saveProfile: false, profileToActivate: activated)
            } catch { message = error.localizedDescription }
        }
    }

    func applyImportedResult() {
        guard !busy, !patternVisible, let report = importedReport, report.usedReference, report.previewOnly != true,
              !selectedPort.isEmpty, let display = displays.first(where: { $0.id == selectedDisplay }) else { return }
        let port = selectedPort
        busy = true
        Task {
            defer { busy = false }
            do {
                let connection = try await Task.detached {
                    try ExtronScaler(SerialTransport(path: port)).connection()
                }.value
                guard connection.outputRaster == report.outputRaster,
                      abs(connection.inputRaster.aspect/connection.outputRaster.aspect-1) <= 0.008,
                      displays.contains(where: { $0.id == display.id && $0.key == display.key }) else {
                    throw CalibrationError.message("The active scaler mode does not match the imported measurement.")
                }
                await apply(report.correction, expected: connection, port: port, display: display.key,
                            measurement: report.measurement)
            } catch { message = error.localizedDescription }
        }
    }

    func setCinemaFit(_ movieAspect: Double?) {
        guard !busy, !patternVisible, let profile = cinemaProfile, let measurement = profile.measurement,
              !selectedPort.isEmpty, let display = displays.first(where: { $0.id == selectedDisplay }),
              display.key == profile.displayKey else { return }
        let port = selectedPort
        do {
            let geometry: CalibrationCore.Geometry
            if let movieAspect {
                geometry = try measurement.correctedGeometry(for: profile.connection.outputRaster,
                                                               letterboxedMovieAspect: movieAspect)
            } else { geometry = profile.geometry }
            busy = true
            Task {
                await apply(geometry, expected: profile.connection, port: port, display: display.key,
                            saveProfile: false, usingCinema: movieAspect != nil)
                busy = false
            }
        } catch { message = error.localizedDescription }
    }

    func restore(clearDefault: Bool = true, suspendDefault: Bool = false) {
        closePattern()
        activeSession = nil
        guard !busy else { return }
        guard recoveryAvailable else { message = "Nothing to restore."; return }
        let port = selectedPort, journal = recoveryPath
        guard !port.isEmpty else {
            message = "Reconnect and select the original serial adapter, then choose Restore."
            return
        }
        busy = true
        Task {
            do {
                try await Task.detached {
                    let original = try JSONDecoder().decode(Recovery.self, from: Data(contentsOf: journal))
                    try ExtronScaler(SerialTransport(path: port)).restore(original)
                    try FileManager.default.removeItem(at: journal)
                }.value
                if clearDefault {
                    if FileManager.default.fileExists(atPath: defaultFile.path) {
                        try FileManager.default.removeItem(at: defaultFile)
                    }
                    currentIsDefault = false
                    attemptedDefault = nil
                }
                if clearDefault || suspendDefault {
                    UserDefaults.standard.set(false, forKey: defaultEnabledKey)
                    currentIsDefault = false
                }
                hardwareCorrectionActive = false
                verifiedCorrectionPort = nil
                cinemaProfile = nil
                isCinemaFit = false
                message = "Original scaler geometry restored and verified."
            } catch { message = error.localizedDescription }
            refresh()
            busy = false
        }
    }

    func saveManualPreview(_ correction: ManualCorrection, aspect: Double?, label: String?) {
        guard let display = displays.first(where: { $0.id == selectedDisplay }) else { return }
        do {
            _ = try correction.geometry(for: display.raster)
            var stored = (try? JSONDecoder().decode([String: SavedPreview].self, from: Data(contentsOf: previewFile))) ?? [:]
            stored[display.key] = SavedPreview(correction: correction, aspect: aspect, label: label)
            try Self.save(stored, at: previewFile)
            cancel()
            message = "Preview settings saved for this display. Other apps keep their normal output."
        } catch { message = error.localizedDescription }
    }

    func savedManualPreview() -> (correction: ManualCorrection, aspect: Double?, label: String?)? {
        guard let display = displays.first(where: { $0.id == selectedDisplay }),
              let saved = try? JSONDecoder().decode([String: SavedPreview].self, from: Data(contentsOf: previewFile)),
              let preview = saved[display.key] else { return nil }
        return (preview.correction, preview.aspect, preview.label)
    }

    func showDesktop() {
        guard !busy, result != nil else { return }
        let hasScaler = hardwareCorrectionActive
        closePattern()
        activeSession = nil
        message = hasScaler
            ? "Desktop visible. Scaler correction remains active."
            : "Use Sync Calibration in the menu bar to apply the measured squeeze."
    }

    func saveCalibrationPreview() {
        guard hasMeasuredPreview, let report = portableResult,
              let display = displays.first(where: { $0.id == selectedDisplay }) else { return }
        do {
            var saved = (try? JSONDecoder().decode([String: MeasurementReport].self, from: Data(contentsOf: latestPreviewFile))) ?? [:]
            saved[display.key] = report
            try Self.save(saved, at: latestPreviewFile)
            closePattern()
            activeSession = nil
            message = "Preview settings saved for this display. Other apps keep their normal output."
        } catch { message = error.localizedDescription }
    }

    func saveCurrentDisplayDefault() {
        guard let profile = cinemaProfile,
              displays.contains(where: { $0.id == selectedDisplay && $0.key == profile.displayKey }) else { return }
        do {
            try Self.save(profile, at: defaultFile)
            currentIsDefault = true
            UserDefaults.standard.set(true, forKey: defaultEnabledKey)
            attemptedDefault = profile.displayKey
            message = "Display default saved. The scaler keeps this correction after Aspectary closes."
        } catch {
            message = "Scaler correction is active. Could not save the default. " + error.localizedDescription
        }
    }

    @discardableResult
    func applySavedDefaultIfConnected(force: Bool = false) -> Bool {
        let enabled = UserDefaults.standard.object(forKey: defaultEnabledKey) as? Bool ?? true
        guard !busy, !patternVisible, selectedDisplaySupportsScaler, !selectedPort.isEmpty,
              let saved = savedDefaultForSelectedDisplay,
              force || (enabled && attemptedDefault != saved.displayKey) else { return false }
        let port = selectedPort
        busy = true
        Task {
            await apply(saved.geometry, expected: saved.connection, port: port, display: saved.displayKey,
                        saveProfile: false, profileToActivate: saved, saveAsDefault: true)
            busy = false
        }
        return true
    }

    var alignmentMeasurement: CalibrationCore.Measurement? {
        if let importedReport, importedReport.usedReference { return importedReport.measurement }
        if !resultIsTest, let result { return result.measurement }
        if let measured = cinemaProfile?.measurement { return measured }
        if let display = displays.first(where: { $0.id == selectedDisplay }),
           let saved = try? JSONDecoder().decode([String: MeasurementReport].self, from: Data(contentsOf: latestPreviewFile)) {
            return saved[display.key]?.measurement
        }
        return nil
    }

    func showAlignmentPreview(_ measurement: CalibrationCore.Measurement? = nil,
                              aspect: Double? = nil, label: String? = nil, testing: Bool = false) {
        let correction = measurement ?? alignmentMeasurement ??
            CalibrationCore.Measurement(stretch: 1, left: 0, right: 0, top: 0, bottom: 0)
        showPreview(aspect: aspect, label: label, testing: testing) {
            try correction.correctedGeometry(for: $0)
        }
    }

    func showManualPreview(_ correction: ManualCorrection, aspect: Double?, label: String?) {
        showPreview(aspect: aspect, label: label, testing: false) {
            try correction.geometry(for: $0)
        }
    }

    private func showPreview(aspect: Double?, label: String?, testing: Bool,
                             geometry: (Raster) throws -> CalibrationCore.Geometry) {
        guard !busy, !patternVisible || manualPreviewLabel != nil,
              let display = displays.first(where: { $0.id == selectedDisplay }),
              let screen = NSScreen.screens.first(where: { $0.aspectaryID == display.id }) else { return }
        if let aspect, !(0.35...6).contains(aspect) {
            message = "Choose an aspect ratio between 0.35:1 and 6:1."
            return
        }
        let target = aspect.map { CalibrationPattern.testRaster(on: display.raster, aspect: $0) } ?? display.raster
        do {
            let box = try geometry(target)
            let existingPreview = manualPreviewLabel != nil && previewDisplayKey == display.key
            present(on: screen) { context, bounds in
                CalibrationPattern.drawAlignmentPreview(in: context, canvas: bounds, target: target, geometry: box)
            }
            previewDisplayKey = display.key
            manualPreviewLabel = label.map { "\($0) alignment preview" } ?? "Alignment preview"
            manualPreviewIsTesting = testing
            message = ""
            let now = ProcessInfo.processInfo.systemUptime
            if !existingPreview || now - lastPreviewLogTime >= 0.25 {
                displayLog.notice("Manual alignment preview displayed. Output box: \(box.width, privacy: .public) × \(box.height, privacy: .public).")
                lastPreviewLogTime = now
            }
        } catch { message = error.localizedDescription }
    }

    func applyManualAlignment(_ measurement: CalibrationCore.Measurement) {
        applyManualGeometry({ try measurement.correctedGeometry(for: $0) }, measurement: measurement)
    }

    func applyManualOverride(_ correction: ManualCorrection) {
        applyManualGeometry({ try correction.geometry(for: $0) }, saveAsDefault: true)
    }

    private func applyManualGeometry(_ geometry: @escaping (Raster) throws -> CalibrationCore.Geometry,
                                     measurement: CalibrationCore.Measurement? = nil, saveAsDefault: Bool = false) {
        guard !busy, !patternVisible, selectedDisplaySupportsScaler, !selectedPort.isEmpty,
              let display = displays.first(where: { $0.id == selectedDisplay }) else { return }
        let port = selectedPort
        busy = true
        Task {
            defer { busy = false }
            do {
                let connection = try await Task.detached {
                    try ExtronScaler(SerialTransport(path: port)).connection()
                }.value
                guard abs(connection.inputRaster.aspect/connection.outputRaster.aspect-1) <= 0.008,
                      displays.contains(where: { $0.id == display.id && $0.key == display.key }) else {
                    throw CalibrationError.message("The active display or scaler mode does not match this alignment.")
                }
                let box = try geometry(connection.outputRaster)
                await apply(box, expected: connection, port: port, display: display.key, measurement: measurement,
                            saveAsDefault: saveAsDefault)
            } catch { message = error.localizedDescription }
        }
    }

    func leaveTestingMode() {
        if activeSession?.tvTest == true || manualPreviewIsTesting { cancel() }
        if resultIsTest {
            result = nil
            resultIsTest = false
            photo = nil
            points = PhotoPoints()
            message = ""
        }
    }

    func cancel() {
        let hadLiveScaler = activeSession?.connection != nil
        closePattern()
        activeSession = nil
        photoGeneration += 1
        if hadLiveScaler, !busy, recoveryAvailable { restore(clearDefault: false) }
    }

    private func present(chart: CGImage, on screen: NSScreen) {
        present(on: screen) { context, bounds in
            context.interpolationQuality = .none
            context.draw(chart, in: bounds)
        }
    }

    func leavePatternWindow() {
        if let activeSession, activeSession.connection == nil,
           !activeSession.tvTest, manualPreviewLabel == nil {
            if result != nil { showDesktop() }
            else { closePattern() }
        } else {
            cancel()
        }
    }

    private func present(on screen: NSScreen, drawing: @escaping (CGContext, CGRect) -> Void) {
        if let patternWindow, patternWindow.frame == screen.frame {
            patternWindow.setDrawing(drawing)
        } else {
            closePattern()
            let window = PatternWindow(screen: screen, drawing: drawing) { [weak self] in self?.leavePatternWindow() }
            patternWindow = window
            if screen.aspectaryID == CGMainDisplayID() { window.makeKeyAndOrderFront(nil) }
            else { window.orderFrontRegardless() }
        }
        patternVisible = true
    }

    private func closePattern() {
        patternRotation?.cancel()
        patternRotation = nil
        patternWindow?.orderOut(nil)
        patternWindow = nil
        patternVisible = false
        testAspectLabel = nil
        manualPreviewLabel = nil
        manualPreviewIsTesting = false
        previewDisplayKey = nil
    }

    private nonisolated static func retainOriginal(_ backup: Recovery, at path: URL) throws {
        if FileManager.default.fileExists(atPath: path.path) {
            let existing = try JSONDecoder().decode(Recovery.self, from: Data(contentsOf: path))
            guard existing.connection == backup.connection else {
                throw CalibrationError.message("A different scaler session has pending recovery. Restore that session before changing this one.")
            }
            return
        }
        try save(backup, at: path)
    }

    private nonisolated static func save<T: Encodable>(_ value: T, at path: URL) throws {
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: path, options: .atomic)
    }
}
