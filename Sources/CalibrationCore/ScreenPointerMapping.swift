import CoreGraphics

public struct ScreenPointerMapping: Codable, Equatable {
    public let source: CGRect
    public let picture: CGRect

    public init(screen: CGRect, horizontal: CGFloat, vertical: CGFloat, centered: Bool) {
        source = screen
        let width = screen.width * horizontal
        let height = screen.height * vertical
        picture = CGRect(x: centered ? screen.midX - width / 2 : screen.minX,
                         y: centered ? screen.midY - height / 2 : screen.minY,
                         width: width, height: height)
    }

    public func aligning(source first: CGPoint, to observedFirst: CGPoint,
                         source second: CGPoint, to observedSecond: CGPoint) -> Self? {
        guard second.x > first.x, second.y > first.y else { return nil }
        let scaleX = (observedSecond.x - observedFirst.x) / (second.x - first.x)
        let scaleY = (observedSecond.y - observedFirst.y) / (second.y - first.y)
        guard (0.8...1.2).contains(scaleX / (picture.width / source.width)),
              (0.8...1.2).contains(scaleY / (picture.height / source.height)) else { return nil }
        return Self(source: source, picture: CGRect(
            x: observedFirst.x - (first.x - source.minX) * scaleX,
            y: observedFirst.y - (first.y - source.minY) * scaleY,
            width: source.width * scaleX, height: source.height * scaleY
        ))
    }

    private init(source: CGRect, picture: CGRect) {
        self.source = source
        self.picture = picture
    }

    public func correctedPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: picture.minX + (point.x - source.minX) * picture.width / source.width,
                y: picture.minY + (point.y - source.minY) * picture.height / source.height)
    }

    public func uncorrectedPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: source.minX + (point.x - picture.minX) * source.width / picture.width,
                y: source.minY + (point.y - picture.minY) * source.height / picture.height)
    }
}
