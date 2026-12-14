import AppKit

@MainActor
final class PointerAlignmentView: NSView {
    static let targets = [CGPoint(x: 0.10, y: 0.48), CGPoint(x: 0.90, y: 0.48),
                          CGPoint(x: 0.50, y: 0.12), CGPoint(x: 0.50, y: 0.88)]
    private var index = 0
    var onPoint: ((CGPoint, Int) -> Bool)?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if let point = event.cgEvent?.location, onPoint?(point, index) == true {
            index = min(index + 1, Self.targets.count - 1)
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.08, alpha: 1).setFill()
        dirtyRect.fill()
        let fraction = Self.targets[index]
        let target = CGPoint(x: bounds.width * fraction.x, y: bounds.height * fraction.y)
        NSColor.white.setStroke()
        let ring = NSBezierPath(ovalIn: CGRect(x: target.x - 20, y: target.y - 20, width: 40, height: 40))
        ring.lineWidth = 2
        ring.stroke()
        NSColor.red.setFill()
        NSBezierPath(ovalIn: CGRect(x: target.x - 10, y: target.y - 10, width: 20, height: 20)).fill()
        let label = "Click the center of the dot  ·  \(index + 1) of 4"
        (label as NSString).draw(at: CGPoint(x: min(max(10, target.x - 110), bounds.width - 245), y: target.y + 32),
                                 withAttributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.white])
    }
}
