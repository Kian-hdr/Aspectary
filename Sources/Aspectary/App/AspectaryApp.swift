import AppKit
import Observation
import SwiftUI
import OSLog

struct AspectaryApp: App {
    @NSApplicationDelegateAdaptor(AspectaryStatusBar.self) private var statusBar
    @State private var session = ProjectorSession()
    @State private var squeeze = ScreenSqueeze()
    private static let menuOnly = CommandLine.arguments.contains("--menu-only")
    private static var filesFromLaunch: [URL] {
        let arguments = CommandLine.arguments
        guard let first = arguments.firstIndex(of: "--import-photo") else { return [] }
        return arguments.suffix(from: first+1).prefix(8).compactMap { path in
            guard path.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: path)
        }
    }

    var body: some Scene {
        Window("Aspectary", id: "calibration") {
            WorkspaceView(launchPhotos: Self.filesFromLaunch, session: session, squeeze: squeeze)
                .frame(minWidth: 560, idealWidth: 690, minHeight: 460, idealHeight: 530)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Toggle("Display Correction", isOn: Binding(get: { squeeze.isOn }, set: squeeze.setEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .help("Turn display correction on or off")
                        .accessibilityLabel("Display Correction")
                    }
                }
                .background(MainDisplayPlacement())
                .background(StatusBarMount(statusBar: statusBar, session: session, squeeze: squeeze,
                                           menuOnly: Self.menuOnly))
                .onDisappear { squeeze.stop() }
        }
        .defaultSize(width: 690, height: 530)
        .windowToolbarStyle(.unified)
        .defaultLaunchBehavior(.presented)
        .commands { ManualCommands() }
    }
}

extension FocusedValues {
    @Entry var resetManualSettings: (() -> Void)?
}

private struct ManualCommands: Commands {
    @FocusedValue(\.resetManualSettings) private var reset

    var body: some Commands {
        CommandMenu("Manual") {
            Button("Reset Manual Settings") { reset?() }
                .disabled(reset == nil)
        }
    }
}

private struct CorrectionMenu: View {
    let session: ProjectorSession
    let squeeze: ScreenSqueeze
    let openMainWindow: () -> Void
    let dismissPanel: () -> Void

    var body: some View {
        let calibration = session.screenCalibration ?? squeeze.syncedCalibration
        let target = calibration.flatMap { session.screen(for: $0) }
        let saved = session.savedScreenCalibrations
        let calibrations = saved + (calibration.map { current in
            saved.contains { $0.displayKey == current.displayKey } ? [] : [current]
        } ?? [])
        VStack(alignment: .leading, spacing: 12) {
            ScreenSqueezeControls(squeeze: squeeze, compact: true, dismissPanel: dismissPanel,
                                  presets: StatusCardPresets(squeeze: squeeze,
                                      calibratedPresets: calibrations.compactMap { squeeze.calibratedPreset($0) },
                                      dismissPanel: dismissPanel))
            VStack(alignment: .leading, spacing: 7) {
                Button(action: { syncCalibration(onMacBook: false) }) {
                    HStack(spacing: 9) {
                        Label("Sync Calibration", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if calibration != nil {
                            Text(target?.localizedName ?? "MacBook")
                                .font(.caption).lineLimit(1).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 23, alignment: .leading)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("Sync Calibration")
                .accessibilityValue(calibration == nil ? "" : target?.localizedName ?? "MacBook")
                .disabled(calibration == nil || squeeze.isPreparing)
                .help(calibration == nil ? "Calibrate a display first" : "Apply the latest display calibration")

                if let target, let id = target.aspectaryID, CGDisplayIsBuiltin(id) == 0 {
                    Button {
                        syncCalibration(onMacBook: true)
                    } label: {
                        Label("Sync on MacBook", systemImage: "laptopcomputer")
                            .frame(maxWidth: .infinity, minHeight: 23, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .disabled(squeeze.isPreparing)
                }

                Button(action: openMainWindow) {
                    Label("Open Aspectary", systemImage: "macwindow")
                        .frame(maxWidth: .infinity, minHeight: 23, alignment: .leading)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .padding(14)
        .frame(width: ScreenSqueezeControls.panelWidth)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func syncCalibration(onMacBook: Bool) {
        guard let calibration = session.screenCalibration ?? squeeze.syncedCalibration else { return }
        squeeze.sync(calibration, onMacBook: onMacBook) {
            if !onMacBook, session.screen(for: calibration) != nil { session.dismissPreviewAfterSync() }
        }
        if squeeze.isOn { dismissPanel() }
    }
}

private struct StatusBarMount: View {
    @Environment(\.openWindow) private var openWindow
    let statusBar: AspectaryStatusBar
    let session: ProjectorSession
    let squeeze: ScreenSqueeze
    let menuOnly: Bool

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onAppear {
                statusBar.install(session: session, squeeze: squeeze, menuOnly: menuOnly) {
                    if NSApp.isHidden { NSApp.unhide(nil) }
                    if let window = NSApp.windows.first(where: { $0.title == "Aspectary" && !($0 is NSPanel) }) {
                        if window.isMiniaturized { window.deminiaturize(nil) }
                        window.makeKeyAndOrderFront(nil)
                    } else {
                        openWindow(id: "calibration")
                    }
                    NSApp.activate()
                }
            }
    }
}

@MainActor
private final class AspectaryStatusBar: NSObject, NSApplicationDelegate {
    private var panel: NSPanel?
    private weak var squeeze: ScreenSqueeze?
    private var outsideClick: Any?
    private var localEvent: Any?
    private var item: NSStatusItem?
    private var presentation = 0

    func install(session: ProjectorSession, squeeze: ScreenSqueeze, menuOnly: Bool,
                 openMainWindow: @escaping () -> Void) {
        guard item == nil else { return }
        self.squeeze = squeeze

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        item.button?.target = self
        item.button?.action = #selector(togglePanel(_:))
        item.button?.toolTip = "Aspectary"
        item.button?.setAccessibilityLabel("Aspectary")
        item.button?.setAccessibilityIdentifier("AspectaryMenuBarButton")

        let controls = CorrectionMenu(session: session, squeeze: squeeze, openMainWindow: { [weak self] in
            self?.closePanel()
            openMainWindow()
        }, dismissPanel: { [weak self] in self?.closePanel() })
        let panel = StatusCardPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        let host = NSHostingView(rootView: controls.onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] size in
            Task { @MainActor in self?.resizeCard(to: size) }
        })
        host.autoresizingMask = [.width, .height]
        background.addSubview(host)
        panel.contentView = background
        self.panel = panel

        updateIcon(squeeze: squeeze)
        if menuOnly {
            DispatchQueue.main.async {
                NSApp.windows.first { $0.title == "Aspectary" && !($0 is NSPanel) }?.orderOut(nil)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func togglePanel(_ sender: NSStatusBarButton) {
        guard let panel, let buttonWindow = sender.window,
              let screen = buttonWindow.screen ?? NSScreen.main else { return }
        if panel.isVisible {
            closePanel()
            return
        }
        guard let host = panel.contentView?.subviews.first else { return }
        let size = host.fittingSize
        let anchor = buttonWindow.convertToScreen(sender.convert(sender.bounds, to: nil))
        let x = min(max(anchor.midX - size.width / 2, screen.frame.minX + 6),
                    screen.frame.maxX - size.width - 6)
        panel.setFrame(NSRect(x: x, y: anchor.minY - size.height - 5,
                              width: size.width, height: size.height), display: true)
        host.frame = NSRect(origin: .zero, size: size)
        panel.makeFirstResponder(nil)
        squeeze?.showStatusCard(true)
        panel.orderFrontRegardless()
        panel.makeKey()

        presentation += 1
        let openedPresentation = presentation
        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        outsideClick = NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { [weak self] _ in
            let location = NSEvent.mouseLocation
            Task { @MainActor in
                guard let self, self.presentation == openedPresentation, !anchor.contains(location),
                      !panel.frame.contains(location) else { return }
                self.closePanel()
            }
        }
        localEvent = NSEvent.addLocalMonitorForEvents(matching: mouseDown.union(.keyDown)) { [weak self] event in
            if event.type == .keyDown {
                if event.keyCode == 53, event.window === panel { self?.closePanel(); return nil }
            } else if event.window !== panel, event.window !== buttonWindow {
                let location = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                if !anchor.contains(location) { self?.closePanel() }
            }
            return event
        }
    }

    private func resizeCard(to size: CGSize) {
        guard let panel, panel.isVisible, size.width > 0, size.height > 0,
              abs(size.height - panel.frame.height) > 1 else { return }
        let top = panel.frame.maxY
        panel.setFrame(NSRect(x: panel.frame.minX, y: top - size.height,
                              width: size.width, height: size.height), display: true)
    }

    private func closePanel() {
        presentation += 1
        panel?.makeFirstResponder(nil)
        panel?.orderOut(nil)
        squeeze?.showStatusCard(false)
        if let outsideClick { NSEvent.removeMonitor(outsideClick) }
        if let localEvent { NSEvent.removeMonitor(localEvent) }
        outsideClick = nil
        localEvent = nil
    }

    private func updateIcon(squeeze: ScreenSqueeze) {
        let active = withObservationTracking {
            squeeze.isOn
        } onChange: { [weak self, weak squeeze] in
            Task { @MainActor in
                guard let squeeze else { return }
                self?.updateIcon(squeeze: squeeze)
            }
        }
        let image = NSImage(systemSymbolName: active ? "display.badge.checkmark" : "display",
                            accessibilityDescription: "Aspectary")
        image?.isTemplate = true
        item?.button?.image = image
    }
}

private final class StatusCardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct MainDisplayPlacement: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { WindowMarker() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class WindowMarker: NSView {
        private var positioned = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard !positioned, let window, let main = NSScreen.screens.first else { return }
            positioned = true
            if window.screen != main {
                let frame = main.visibleFrame
                window.setFrameOrigin(CGPoint(x: frame.midX-window.frame.width/2, y: frame.midY-window.frame.height/2))
            }
            Logger(subsystem: "me.kiankonrad.aspectary", category: "Lifecycle").notice("SwiftUI window presented")
        }
    }
}
