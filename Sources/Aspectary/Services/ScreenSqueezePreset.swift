import CalibrationCore
import Foundation

struct ScreenSqueezePreset: Codable, Identifiable {
    let id: String
    let name: String
    let width: Double
    let height: Double
    var zoom = 100.0
    var crop = 0.0
    var calibration: ScreenCalibration? = nil
    var onMacBook = false
}
