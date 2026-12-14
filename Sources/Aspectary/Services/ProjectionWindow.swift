import AppKit

@MainActor
final class PatternWindow: NSWindow {
    private let exit: () -> Void
    private let patternView = PatternDrawingView()
    override var canBecomeKey: Bool { true }

    init(screen: NSScreen, drawing: @escaping (CGContext, CGRect) -> Void, exit: @escaping () -> Void) {
        self.exit = exit
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isReleasedWhenClosed = false
        hasShadow = false
        patternView.onDoubleClick = exit
        contentView = patternView
        setDrawing(drawing)
    }

    func setDrawing(_ drawing: @escaping (CGContext, CGRect) -> Void) {
        patternView.drawPattern = drawing
        patternView.needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { exit() }
        else { super.keyDown(with: event) }
    }
}

@MainActor
private final class PatternDrawingView: NSView {
    var drawPattern: ((CGContext, CGRect) -> Void)?
    var onDoubleClick: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?() }
        else { super.mouseDown(with: event) }
    }
    override var isOpaque: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        drawPattern?(context, bounds)
    }
}

extension NSScreen {
    var aspectaryID: CGDirectDisplayID? {
        if #available(macOS 26, *) { return cgDirectDisplayID }
        return (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}
