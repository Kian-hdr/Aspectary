import Foundation

public struct PresetArchive: Codable, Sendable {
    public let format: Int
    public let presets: [CalibrationProfile]

    public init(presets: [CalibrationProfile]) {
        format = 1
        self.presets = presets
    }

    public static func read(from url: URL) throws -> PresetArchive {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard (1...262_144).contains(size) else {
            throw CalibrationError.message("The preset file is empty or too large.")
        }
        let archive = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try archive.validate()
        return archive
    }

    public func write(to url: URL) throws {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public func merged(with existing: [CalibrationProfile]) -> [CalibrationProfile] {
        var result = existing
        for preset in presets {
            var name = preset.name
            var suffix = 2
            while let collision = result.first(where: { $0.id.caseInsensitiveCompare(name) == .orderedSame }),
                  collision.geometry != preset.geometry || collision.connection != preset.connection || collision.displayKey != preset.displayKey || collision.measurement != preset.measurement {
                name = "\(preset.name.prefix(72)) (\(suffix))"
                suffix += 1
            }
            if !result.contains(where: { $0.id.caseInsensitiveCompare(name) == .orderedSame }) {
                result.append(CalibrationProfile(name: name, connection: preset.connection,
                                                 displayKey: preset.displayKey, geometry: preset.geometry, measurement: preset.measurement))
            }
        }
        return result
    }

    private func validate() throws {
        guard format == 1, (1...100).contains(presets.count) else {
            throw CalibrationError.message("This file does not contain supported Aspectary presets.")
        }
        for preset in presets {
            let c = preset.connection, g = preset.geometry, r = c.outputRaster
            guard (1...80).contains(preset.name.count), !preset.name.contains(where: \.isNewline),
                  !preset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  preset.displayKey.count <= 256,
                  c.identity.wholeMatch(of: /[0-9a-fA-F]{2}(-[0-9a-fA-F]{2}){5}/) != nil,
                  (1...4).contains(c.input), (10...76).contains(c.outputRate),
                  (320...8192).contains(r.width), (240...4320).contains(r.height),
                  (320...8192).contains(c.inputRaster.width), (240...4320).contains(c.inputRaster.height),
                  let frequency = Double(c.frequency), (20...240).contains(frequency),
                  (10...8192).contains(g.width), (10...4320).contains(g.height),
                  (-4096...4096).contains(g.horizontal), (-2160...2160).contains(g.vertical) else {
                throw CalibrationError.message("The preset file contains unsupported geometry or connection details.")
            }
            if let measurement = preset.measurement { _ = try measurement.correctedGeometry(for: r) }
        }
    }
}
