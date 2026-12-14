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

    public func applyingAlignment(measured: Self, reference: Self) -> Self {
        guard source == reference.source, source == measured.source else { return self }
        if self == reference { return measured }

        func adjustedAxis(center: CGFloat, length: CGFloat, sourceLength: CGFloat,
                          referenceCenter: CGFloat, referenceLength: CGFloat,
                          measuredCenter: CGFloat, measuredLength: CGFloat) -> (CGFloat, CGFloat) {
            let samePass = (length < sourceLength && referenceLength < sourceLength)
                || (length > sourceLength && referenceLength > sourceLength)
                || (length == sourceLength && referenceLength == sourceLength)
            guard samePass, referenceLength > 0 else { return (center - length / 2, length) }
            let adjustedLength = length * (measuredLength / referenceLength)
            return (center + measuredCenter - referenceCenter - adjustedLength / 2, adjustedLength)
        }

        let x = adjustedAxis(center: picture.midX, length: picture.width, sourceLength: source.width,
                             referenceCenter: reference.picture.midX, referenceLength: reference.picture.width,
                             measuredCenter: measured.picture.midX, measuredLength: measured.picture.width)
        let y = adjustedAxis(center: picture.midY, length: picture.height, sourceLength: source.height,
                             referenceCenter: reference.picture.midY, referenceLength: reference.picture.height,
                             measuredCenter: measured.picture.midY, measuredLength: measured.picture.height)
        return Self(source: source, picture: CGRect(x: x.0, y: y.0, width: x.1, height: y.1))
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
