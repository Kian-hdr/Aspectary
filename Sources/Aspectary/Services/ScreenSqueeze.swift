import AppKit
import CalibrationCore
import Carbon
import QuartzCore

@MainActor @Observable
final class ScreenSqueeze {
    private static let widthKey = "mac-screen-squeeze-width"
    private static let cropKey = "mac-screen-squeeze-crop"
    private static let verticalKey = "mac-screen-squeeze-vertical"
    private static let zoomKey = "mac-screen-squeeze-zoom"
    private static let calibrationKey = "mac-screen-squeeze-calibration"
    private static let localCalibrationKey = "mac-screen-squeeze-local-calibration"
    private static let presetsKey = "mac-screen-squeeze-presets"
    private static let presetSelectionKey = "mac-screen-squeeze-preset-selection"
    static let widthRange = 40.0...120.0
    static let verticalRange = 40.0...120.0
    static let zoomRange = 60.0...100.0
    static let cropRange = 0.0...25.0

    var width: Double {
        didSet {
            if Self.widthRange.contains(width) {
                UserDefaults.standard.set(width, forKey: Self.widthKey)
            }
        }
    }
    var crop: Double {
        didSet {
            if Self.cropRange.contains(crop) { UserDefaults.standard.set(crop, forKey: Self.cropKey) }
        }
    }
    var vertical: Double {
        didSet { if Self.verticalRange.contains(vertical) { UserDefaults.standard.set(vertical, forKey: Self.verticalKey) } }
    }
    var zoom: Double {
        didSet { if Self.zoomRange.contains(zoom) { UserDefaults.standard.set(zoom, forKey: Self.zoomKey) } }
    }
    private(set) var syncedCalibration: ScreenCalibration?
    private var preferMacBook = false
    private(set) var presets: [ScreenSqueezePreset] = []
    private(set) var selectedPresetID = UserDefaults.standard.string(forKey: presetSelectionKey)
    private let calibrationPresetNames =
        UserDefaults.standard.dictionary(forKey: "mac-screen-squeeze-calibration-preset-names") as? [String: String] ?? [:]
    private(set) var appliedVertical = 100.0
    private(set) var appliedZoom = 100.0
    private(set) var appliedWidth: Double?
    private(set) var appliedCrop = 0.0
    private(set) var isInteractionPaused = false
    private(set) var message: String?
    var isOn: Bool { !panels.isEmpty }
    var isPreparing: Bool { isOn && appliedWidth == nil }

    var chromeOffset = UserDefaults.standard.double(forKey: "mac-screen-squeeze-chrome-pointer-offset") {
        didSet {
            UserDefaults.standard.set(chromeOffset, forKey: "mac-screen-squeeze-chrome-pointer-offset")
            mouseNavigation.chromeOffset = chromeOffset
        }
    }

    private var panels: [NSPanel] = []
    private let mouseNavigation = SqueezeMouseNavigation()
    private var pointerMapping: ScreenPointerMapping?
    private var pointerArea = CGRect.zero
    private(set) var mouseNavigationActive = false
    private(set) var mousePermissionRequired = false
    private(set) var canWatchWithoutMapping = false
    private var pendingWatchAction: (@MainActor () -> Void)?

    func watchWithoutMapping() {
        guard canWatchWithoutMapping else { return }
        let action = pendingWatchAction
        start(preview: false, watchOnly: true, onApplied: action)
    }
    private var hasRequestedMousePermission = false
    private(set) var statusCardVisible = false
    private struct SavedPointerAlignment: Codable {
        let displayKey: String
        let baseline: ScreenPointerMapping
        let aligned: ScreenPointerMapping
    }
    private var pointerDisplayKey: String?
    private var pointerBaseline: ScreenPointerMapping?
    private var alignmentPanel: NSPanel?
    private var alignmentTimeout: Task<Void, Never>?

    private func updateMouseSuspension() {
        mouseNavigation.suspended = statusCardVisible || isInteractionPaused || alignmentPanel != nil || appliedWidth == nil
    }

    func alignMouse() {
        guard !isInteractionPaused, let baseline = pointerBaseline,
              let screen = panels.first?.screen else { return }
        cancelAlignment()
        let view = PointerAlignmentView(frame: CGRect(origin: .zero, size: screen.frame.size))
        let panel = Self.makePanel(frame: screen.frame, level: NSWindow.Level.mainMenu.rawValue - 4)
        panel.ignoresMouseEvents = false
        panel.isOpaque = true
        panel.backgroundColor = NSColor(white: 0.08, alpha: 1)
        panel.contentView = view
        alignmentPanel = panel
        updateMouseSuspension()
        let source = baseline.source
        let targets = PointerAlignmentView.targets.map {
            CGPoint(x: source.minX + $0.x * source.width, y: source.minY + $0.y * source.height)
        }
        var observations: [CGPoint] = []
        view.onPoint = { [weak self] point, index in
            guard let self, index == observations.count else { return false }
            let expected = baseline.correctedPoint(targets[index])
            guard abs(point.x - expected.x) <= baseline.picture.width * 0.12,
                  abs(point.y - expected.y) <= baseline.picture.height * 0.12 else { return false }
            observations.append(point)
            guard observations.count == targets.count else { return true }
            let a = CGPoint(x: targets[0].x, y: targets[2].y)
            let b = CGPoint(x: targets[1].x, y: targets[3].y)
            let observedA = CGPoint(x: observations[0].x, y: observations[2].y)
            let observedB = CGPoint(x: observations[1].x, y: observations[3].y)
            guard let aligned = baseline.aligning(source: a, to: observedA, source: b, to: observedB) else {
                observations.removeLast()
                return false
            }
            self.pointerMapping = aligned
            self.cancelAlignment()
            self.refreshMouseNavigation()
            if self.mouseNavigationActive { self.message = "Mouse alignment saved." }
            if let displayKey = self.pointerDisplayKey,
               let data = try? JSONEncoder().encode(SavedPointerAlignment(displayKey: displayKey, baseline: baseline, aligned: aligned)) {
                UserDefaults.standard.set(data, forKey: "mac-screen-squeeze-pointer-alignment")
            }
            return true
        }
        panel.orderFrontRegardless()
        alignmentTimeout = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(25))
            if !Task.isCancelled { self?.cancelAlignment() }
        }
    }

    private func cancelAlignment() {
        alignmentTimeout?.cancel()
        alignmentTimeout = nil
        alignmentPanel?.orderOut(nil)
        alignmentPanel = nil
        updateMouseSuspension()
    }


    func showStatusCard(_ visible: Bool) {
        statusCardVisible = visible
        updateMouseSuspension()
    }

    func openMousePermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func refreshMouseNavigation() {
        guard let pointerMapping else { return }
        mouseNavigation.onDisabled = { [weak self] in
            self?.stop()
            self?.message = "Mouse navigation stopped. Correction was turned off."
        }
        mouseNavigation.chromeOffset = chromeOffset
        mouseNavigationActive = mouseNavigation.start(mapping: pointerMapping, hitArea: pointerArea)
        updateMouseSuspension()
        if mouseNavigationActive { message = nil }
        else {
            stop()
            message = "Mouse navigation could not start. Correction is off."
        }
    }
    private var previewTimer: Task<Void, Never>?
    private var hotKey: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    @ObservationIgnored private var displayObserver: NSObjectProtocol?

    init() {
        let saved = UserDefaults.standard.double(forKey: Self.widthKey)
        width = Self.widthRange.contains(saved) ? saved : 75
        let savedCrop = UserDefaults.standard.double(forKey: Self.cropKey)
        crop = Self.cropRange.contains(savedCrop) ? savedCrop : 0
        let savedVertical = UserDefaults.standard.double(forKey: Self.verticalKey)
        vertical = Self.verticalRange.contains(savedVertical) ? savedVertical : 100
        let savedZoom = UserDefaults.standard.double(forKey: Self.zoomKey)
        zoom = Self.zoomRange.contains(savedZoom) ? savedZoom : 100
        preferMacBook = UserDefaults.standard.bool(forKey: Self.localCalibrationKey)
        if let saved = UserDefaults.standard.data(forKey: Self.calibrationKey) {
            syncedCalibration = try? JSONDecoder().decode(ScreenCalibration.self, from: saved)
        }
        if let data = UserDefaults.standard.data(forKey: Self.presetsKey),
           let saved = try? JSONDecoder().decode([ScreenSqueezePreset].self, from: data) {
            presets = saved.filter(Self.isValidPreset)
        }
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            if !isOn { start(preview: false) }
        } else {
            stop()
        }
    }

    func sync(_ calibration: ScreenCalibration, onMacBook: Bool = false,
              onApplied: @escaping @MainActor () -> Void) {
        let ratios = calibration.squeezeOnly
        guard Self.widthRange.contains(ratios.width * 100),
              Self.verticalRange.contains(ratios.height * 100) else {
            message = "This calibration is outside the supported squeeze range."
            return
        }
        width = ratios.width * 100
        vertical = ratios.height * 100
        setCalibrationTarget(calibration, onMacBook: onMacBook)
        selectPresetID("calibration:" + calibration.displayKey)
        start(preview: false, onApplied: onApplied)
    }

    func clearCalibration() {
        setCalibrationTarget(nil, onMacBook: false)
        selectPresetID(nil)
    }

    func calibratedPreset(_ calibration: ScreenCalibration) -> ScreenSqueezePreset? {
        let ratios = calibration.squeezeOnly
        let fallback = calibration.displayName == "Saved Calibration" ? "Projector Calibration" : calibration.displayName
        let name = calibrationPresetNames[calibration.displayKey] ?? fallback
        let preset = ScreenSqueezePreset(id: "calibration:" + calibration.displayKey, name: name,
                                       width: ratios.width * 100, height: ratios.height * 100, calibration: calibration)
        return Self.isValidPreset(preset) ? preset : nil
    }

    func matchesPreset(_ preset: ScreenSqueezePreset) -> Bool {
        width == preset.width && vertical == preset.height && zoom == preset.zoom && crop == preset.crop
            && syncedCalibration?.displayKey == preset.calibration?.displayKey && preferMacBook == preset.onMacBook
    }

    func canSavePreset(named name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && !presets.contains { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    func savePreset(named name: String) {
        guard canSavePreset(named: name) else { return }
        let preset = ScreenSqueezePreset(id: UUID().uuidString, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                       width: width, height: vertical, zoom: zoom, crop: crop,
                                       calibration: syncedCalibration, onMacBook: preferMacBook)
        let updated = presets + [preset]
        guard Self.isValidPreset(preset), let data = try? JSONEncoder().encode(updated) else { return }
        UserDefaults.standard.set(data, forKey: Self.presetsKey)
        presets = updated
        selectPresetID(preset.id)
    }

    func usePreset(_ preset: ScreenSqueezePreset) {
        guard Self.isValidPreset(preset), !isPreparing else { return }
        let wasOn = isOn
        let watchOnly = wasOn && !mouseNavigationActive
        setCalibrationTarget(preset.calibration, onMacBook: preset.onMacBook)
        width = preset.width
        vertical = preset.height
        zoom = preset.zoom
        crop = preset.crop
        selectPresetID(preset.id)
        message = nil
        if wasOn { start(preview: false, watchOnly: watchOnly) }
    }

    private static func isValidPreset(_ preset: ScreenSqueezePreset) -> Bool {
        widthRange.contains(preset.width) && verticalRange.contains(preset.height)
            && zoomRange.contains(preset.zoom) && cropRange.contains(preset.crop)
    }

    private func setCalibrationTarget(_ calibration: ScreenCalibration?, onMacBook: Bool) {
        syncedCalibration = calibration
        preferMacBook = onMacBook
        UserDefaults.standard.set(onMacBook, forKey: Self.localCalibrationKey)
        UserDefaults.standard.set(calibration.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.calibrationKey)
    }

    private func selectPresetID(_ id: String?) {
        selectedPresetID = id
        UserDefaults.standard.set(id, forKey: Self.presetSelectionKey)
    }

    func start(preview: Bool, watchOnly: Bool = false, onApplied: (@MainActor () -> Void)? = nil) {
        stop()
        message = nil
        mousePermissionRequired = false
        canWatchWithoutMapping = false
        pendingWatchAction = nil
        let requestedWidth = width
        let savedCalibration = syncedCalibration
        let calibratedScreen = savedCalibration.flatMap { calibration in
            NSScreen.screens.first { ProjectorSession.descriptor(for: $0)?.key == calibration.displayKey }
        }
        let target = preferMacBook ? Self.builtInScreen() : calibratedScreen ?? Self.builtInScreen()
        guard let screen = target else {
            message = savedCalibration.map { "\($0.displayName) is unavailable in its calibrated mode." }
                ?? "The built-in display is unavailable."
            return
        }
        let requestedVertical = vertical
        let requestedZoom = zoom
        guard Self.widthRange.contains(requestedWidth), Self.verticalRange.contains(requestedVertical),
              Self.zoomRange.contains(requestedZoom) else {
            message = "Choose a valid width, height, and zoom."
            return
        }
        let screenFrame = screen.frame
        let requestedCrop = Self.cropRange.contains(crop) ? crop : 0
        let scale = requestedZoom / 100
        let applyCentered = true
        let layout = ScreenSqueezeGeometry(screen: screenFrame, widthRatio: requestedWidth / 100 * scale,
                                           heightRatio: requestedVertical / 100 * scale,
                                           centered: applyCentered, cropPerEdge: requestedCrop / 100,
                                           backingScale: screen.backingScaleFactor)
        let firstSampling = CGSize(width: layout.firstPass.frame.width / layout.firstPass.ratios.width,
                                   height: layout.firstPass.frame.height / layout.firstPass.ratios.height)
        guard max(firstSampling.width, firstSampling.height) * screen.backingScaleFactor <= 16_384 else {
            message = "This combination is too large for the display filter. Increase width, height, or zoom."
            return
        }
        guard let firstFilter = Self.makeFilter(layout.firstPass.ratios) else {
            message = "This macOS version does not support the screen filter."
            return
        }
        guard registerRestoreShortcut() else {
            message = "The restore shortcut is unavailable. Check that Control–Option–Command–0 is free."
            return
        }

        if !watchOnly, let displayID = screen.aspectaryID {
            let quartzFrame = CGDisplayBounds(displayID)
            let baseline = ScreenPointerMapping(screen: quartzFrame,
                                                       horizontal: requestedWidth / 100 * scale,
                                                       vertical: requestedVertical / 100 * scale,
                                                       centered: applyCentered)
            self.pointerBaseline = baseline
            self.pointerDisplayKey = ProjectorSession.descriptor(for: screen)?.key
            let saved = UserDefaults.standard.data(forKey: "mac-screen-squeeze-pointer-alignment")
                .flatMap { try? JSONDecoder().decode(SavedPointerAlignment.self, from: $0) }
            self.pointerMapping = saved?.displayKey == self.pointerDisplayKey && saved?.baseline == baseline
                ? saved?.aligned : baseline
            let left = layout.leftMatte.width
            let right = layout.rightMatte.width
            let top = max(layout.topMatte.height, screen.frame.maxY - screen.visibleFrame.maxY)
            let bottom = layout.bottomMatte.height
            self.pointerArea = CGRect(x: quartzFrame.minX + left, y: quartzFrame.minY + top,
                                      width: quartzFrame.width - left - right,
                                      height: quartzFrame.height - top - bottom)
            self.refreshMouseNavigation()
        }
        guard watchOnly || mouseNavigationActive else {
            stop()
            canWatchWithoutMapping = true
            pendingWatchAction = onApplied
            mousePermissionRequired = !AXIsProcessTrusted()
            if mousePermissionRequired {
                if !hasRequestedMousePermission {
                    hasRequestedMousePermission = true
                    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                }
                message = "macOS has not authorized this installed build. Add Aspectary in Accessibility, then try again."
            } else {
                message = "macOS did not start the mouse event tap. Correction is off."
            }
            return
        }

        displayObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }

        // Leave the native menu bar above every panel so it can restore the screen.
        let firstLevel = NSWindow.Level.mainMenu.rawValue - 3
        let confinement = screenFrame
        let firstEffect = addEffect(frame: layout.firstPass.frame, samplingSize: firstSampling,
                                    level: firstLevel, confinedTo: confinement)
        let samplingScale = 1.0
        previewTimer = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            guard Self.configure(firstEffect, filter: firstFilter, samplingScale: samplingScale) else {
                self.reportFilterFailure()
                return
            }

            if let second = layout.secondPass {
                guard let secondFilter = Self.makeFilter(second.ratios) else {
                    self.reportFilterFailure()
                    return
                }
                let secondEffect = self.addEffect(frame: second.frame, samplingSize: second.frame.size,
                                                 level: firstLevel + 1, confinedTo: confinement)
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                guard Self.configure(secondEffect, filter: secondFilter, samplingScale: samplingScale) else {
                    self.reportFilterFailure()
                    return
                }
            }

            self.addMatte(frame: layout.leftMatte, level: firstLevel + 2)
            self.addMatte(frame: layout.rightMatte, level: firstLevel + 2)
            self.addMatte(frame: layout.topMatte, level: firstLevel + 2)
            self.addMatte(frame: layout.bottomMatte, level: firstLevel + 2)
            self.appliedCrop = requestedCrop
            self.appliedVertical = requestedVertical
            self.appliedZoom = requestedZoom
            self.appliedWidth = requestedWidth
            if watchOnly { self.message = "Watch only. Pause correction before using the mouse." }
            self.updateMouseSuspension()
            onApplied?()

            if preview {
                try? await Task.sleep(for: .seconds(15))
                if !Task.isCancelled { self.stop() }
            }
        }
    }

    func toggleInteractionPause() {
        if alignmentPanel != nil { cancelAlignment(); return }
        if isPreparing {
            stop()
            return
        }
        guard isOn else { return }
        if isInteractionPaused {
            for panel in panels { panel.orderFrontRegardless() }
        } else {
            for panel in panels.reversed() { panel.orderOut(nil) }
        }
        isInteractionPaused.toggle()
        updateMouseSuspension()
    }

    func stop() {
        cancelAlignment()
        pointerBaseline = nil
        pointerDisplayKey = nil
        mouseNavigation.stop()
        mouseNavigationActive = false
        pointerMapping = nil
        previewTimer?.cancel()
        previewTimer = nil
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        displayObserver = nil
        for panel in panels.reversed() { panel.orderOut(nil) }
        panels.removeAll()
        appliedWidth = nil
        appliedCrop = 0
        appliedVertical = 100
        appliedZoom = 100
        isInteractionPaused = false

        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let hotKeyHandler { RemoveEventHandler(hotKeyHandler) }
        hotKey = nil
        hotKeyHandler = nil
    }

    private func addEffect(frame: CGRect, samplingSize: CGSize, level: Int,
                           confinedTo bounds: CGRect?) -> NSVisualEffectView {
        // Keep sampling anchored at the conceptual frame, but never put a calibrated
        // overlay window on a neighboring display.
        let panelFrame = bounds.map { frame.intersection($0) } ?? frame
        let effect = NSVisualEffectView(frame: CGRect(x: frame.minX - panelFrame.minX,
                                                       y: frame.maxY - panelFrame.minY - samplingSize.height,
                                                       width: samplingSize.width, height: samplingSize.height))
        effect.material = .hudWindow
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true

        let root = NSView(frame: CGRect(origin: .zero, size: panelFrame.size))
        root.wantsLayer = true
        if bounds != nil { root.layer?.masksToBounds = true }
        root.addSubview(effect)
        let window = Self.makePanel(frame: panelFrame, level: level)
        window.contentView = root
        panels.append(window)
        window.orderFrontRegardless()
        return effect
    }

    private func addMatte(frame: CGRect, level: Int) {
        guard frame.width > 0, frame.height > 0 else { return }
        let panel = Self.makePanel(frame: frame, level: level)
        // An opaque panel can cause WindowServer to skip part of the source backdrop.
        panel.backgroundColor = NSColor(white: 0, alpha: 0.99)
        panels.append(panel)
        panel.orderFrontRegardless()
    }

    private func reportFilterFailure() {
        stop()
        message = "This macOS version did not initialize the screen filter."
    }

    private static func configure(_ effect: NSVisualEffectView, filter: NSObject, samplingScale: Double) -> Bool {
        guard let layer = effect.layer, let backdrop = backdrop(in: layer) else { return false }
        if backdrop.responds(to: NSSelectorFromString("setScale:")) {
            backdrop.setValue(samplingScale, forKey: "scale")
        }
        if backdrop.responds(to: NSSelectorFromString("setAllowsInPlaceFiltering:")) {
            backdrop.setValue(false, forKey: "allowsInPlaceFiltering")
        }
        if backdrop.responds(to: NSSelectorFromString("setDisablesOccludedBackdropBlurs:")) {
            backdrop.setValue(false, forKey: "disablesOccludedBackdropBlurs")
        }
        hideMaterialLayers(around: backdrop, upTo: layer)
        backdrop.filters = [filter]
        return true
    }

    private func registerRestoreShortcut() -> Bool {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let controller = Unmanaged<ScreenSqueeze>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor [weak controller] in controller?.toggleInteractionPause() }
            return noErr
        }, 1, &eventType, context, &hotKeyHandler)

        guard installed == noErr else { return false }
        let id = EventHotKeyID(signature: 0x41737063, id: 1)
        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        let registered = RegisterEventHotKey(UInt32(kVK_ANSI_0), modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
        if registered != noErr {
            stop()
            return false
        }
        return true
    }

    private static func mirrorSource(for id: CGDirectDisplayID) -> CGDirectDisplayID {
        let source = CGDisplayMirrorsDisplay(id)
        return source == kCGNullDirectDisplay ? id : source
    }

    private static func builtInScreen() -> NSScreen? {
        let screens = NSScreen.screens
        if let id = screens.compactMap(\.aspectaryID).first(where: { CGDisplayIsBuiltin($0) != 0 }) {
            let source = mirrorSource(for: id)
            return screens.first { $0.aspectaryID == source } ?? screens.first { $0.aspectaryID == id }
        }

        // AppKit can represent a mirrored pair with just the mirror source screen.
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success,
              let builtIn = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return nil }
        let source = mirrorSource(for: builtIn)
        guard source != builtIn else { return nil }
        return screens.first { $0.aspectaryID == source }
    }

    private static func makePanel(frame: CGRect, level: Int) -> NSPanel {
        let panel = PlaybackOverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: level)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.setFrame(frame, display: false)
        return panel
    }

    private static func makeFilter(_ ratios: CGSize) -> NSObject? {
        let factory = NSSelectorFromString("filterWithType:")
        let keysSelector = NSSelectorFromString("inputKeys")
        guard let filterClass = NSClassFromString("CAFilter") as? NSObject.Type,
              filterClass.responds(to: factory),
              let filter = filterClass.perform(factory, with: "lanczosResize")?.takeUnretainedValue() as? NSObject,
              filter.responds(to: keysSelector),
              let keys = filter.perform(keysSelector)?.takeUnretainedValue() as? [String],
              keys.contains("inputScale"), keys.contains("inputAspectRatio") else { return nil }
        filter.setValue(ratios.height, forKey: "inputScale")
        filter.setValue(ratios.width / ratios.height, forKey: "inputAspectRatio")
        return filter
    }

    private static func backdrop(in layer: CALayer) -> CALayer? {
        if NSStringFromClass(type(of: layer)).contains("CABackdropLayer") { return layer }
        for child in layer.sublayers ?? [] {
            if let result = backdrop(in: child) { return result }
        }
        return nil
    }

    private static func hideMaterialLayers(around backdrop: CALayer, upTo root: CALayer) {
        var current: CALayer? = backdrop
        while let layer = current, layer !== root, let parent = layer.superlayer {
            for sibling in parent.sublayers ?? [] where sibling !== layer { sibling.isHidden = true }
            current = parent
        }
    }
}

// AppKit otherwise moves narrow panels under the menu bar, making the top and
// bottom crop asymmetric. The panel level still keeps the menu bar above it.
private final class PlaybackOverlayPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
