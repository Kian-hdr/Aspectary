import Foundation

public struct PlaybackGeometry {
    public let aperture: CGRect
    public let picture: CGRect

    public init(viewport: CGSize, sourceAspect: Double, correction: ManualCorrection,
                cropPerEdge: Double, measurement: Measurement?) {
        let calibration = measurement.flatMap { try? $0.correctedGeometry(for: .hd) }
        let sourceHeight = min(viewport.height, viewport.width / sourceAspect)
        let width = sourceHeight * sourceAspect * correction.horizontal * correction.zoom
            * Double(calibration?.width ?? Raster.hd.width) / Double(Raster.hd.width)
        let height = sourceHeight * correction.vertical * correction.zoom
            * Double(calibration?.height ?? Raster.hd.height) / Double(Raster.hd.height)
        let centerX = viewport.width * (0.5 + Double(calibration?.horizontal ?? 0) / Double(Raster.hd.width))
        let centerY = viewport.height * (0.5 + Double(calibration?.vertical ?? 0) / Double(Raster.hd.height))
        let scale = 1 / (1 - 2 * cropPerEdge)
        aperture = CGRect(x: centerX - width / 2, y: centerY - height / 2, width: width, height: height)
        picture = CGRect(x: centerX - width * scale / 2, y: centerY - height * scale / 2,
                         width: width * scale, height: height * scale)
    }
}
