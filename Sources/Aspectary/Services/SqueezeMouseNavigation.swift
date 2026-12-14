@preconcurrency import AppKit
import ApplicationServices
import CalibrationCore

@MainActor
final class SqueezeMouseNavigation {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var mapping: ScreenPointerMapping?
    private var hitArea = CGRect.zero
    private var mappedButtons: Set<Int64> = []
    private var activationObserver: NSObjectProtocol?
    private var chromeIsFrontmost = false
    var chromeOffset = 0.0
    var onDisabled: (() -> Void)?
    var suspended = false {
        didSet { if suspended { mappedButtons.removeAll() } }
    }

    var isRunning: Bool { tap != nil }

    func start(mapping: ScreenPointerMapping, hitArea: CGRect) -> Bool {
        stop()
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .leftMouseDragged,
                                    .rightMouseDragged, .otherMouseDragged, .scrollWheel, .mouseMoved]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            MainActor.assumeIsolated {
                Unmanaged<SqueezeMouseNavigation>.fromOpaque(context).takeUnretainedValue()
                    .map(type: type, event: event)
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return false }

        self.mapping = mapping
        self.hitArea = hitArea
        self.tap = tap
        self.source = source
        updateForegroundApplication()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateForegroundApplication() }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else { stop(); return false }
        return true
    }

    private func updateForegroundApplication() {
        chromeIsFrontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.hasPrefix("com.google.Chrome") == true
    }

    func stop() {
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        mapping = nil
        mappedButtons.removeAll()
    }

    private func map(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            mappedButtons.removeAll()
            if type == .tapDisabledByTimeout, let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                if CGEvent.tapIsEnabled(tap: tap) { return }
            }
            Task { @MainActor [weak self] in
                guard self?.tap != nil else { return }
                self?.onDisabled?()
            }
            return
        }
        guard !suspended, let mapping else { return }
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard hitArea.contains(event.location) else { return }
            mappedButtons.insert(button)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            guard mappedButtons.remove(button) != nil else { return }
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            guard mappedButtons.contains(button) else { return }
        case .scrollWheel, .mouseMoved:
            guard hitArea.contains(event.location) else { return }
        default: return
        }
        var visualPoint = event.location
        if chromeIsFrontmost { visualPoint.x += chromeOffset }
        let point = mapping.uncorrectedPoint(visualPoint)
        event.location = CGPoint(x: min(max(point.x, mapping.source.minX), mapping.source.maxX - 1),
                                 y: min(max(point.y, mapping.source.minY), mapping.source.maxY - 1))
    }
}
