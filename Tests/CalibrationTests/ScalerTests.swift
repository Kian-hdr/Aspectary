import CalibrationCore
import XCTest

private final class MockExtron: SISTransport {
    var setting = Geometry(width: 1920, height: 1080)
    var writes = 0
    var disconnectOnWrite = false
    var wrongReadbackOnce = false
    var disconnected = false
    var rate = "45"
    var address = "01-23-45-67-89-AB"

    func exchange(_ command: String, accepting: (String) -> Bool) throws -> String {
        if disconnected { throw CalibrationError.message("Disconnected") }
        let reply: String
        switch command {
        case "N": reply = "60-1699-01"
        case "\u{1b}CH\r": reply = address
        case "!": reply = "2"
        case "\u{1b}2APIX\r": reply = "1920"
        case "\u{1b}2ALIN\r": reply = "1080"
        case "2*I": reply = "Vid2 Typ2 Amt0 Vmt0 Hrt067.50 Vrt060.00"
        case "\u{1b}1RATE\r": reply = rate
        case "\u{1b}E2HDCP\r": reply = "1"
        case "\u{1b}1XIMG\r":
            if wrongReadbackOnce && writes == 1 {
                wrongReadbackOnce = false
                reply = "+00000*+00000*01000*00999"
            } else {
                reply = String(format: "%+06d*%+06d*%05d*%05d",
                               setting.horizontal, setting.vertical, setting.width, setting.height)
            }
        default:
            guard command.hasPrefix("\u{1b}1,"), command.hasSuffix("XIMG\r") else {
                throw CalibrationError.message("Unexpected command: \(command)")
            }
            let values = command.dropFirst(3).dropLast(5).split(separator: "*").compactMap { Int($0) }
            guard values.count == 4 else { throw CalibrationError.message("Malformed command") }
            writes += 1
            setting = Geometry(width: values[2], height: values[3], horizontal: values[0], vertical: values[1])
            if disconnectOnWrite {
                disconnected = true
                throw CalibrationError.message("Disconnected after device write")
            }
            reply = "Ximg1,"+values.map(String.init).joined(separator: "*")
        }
        guard accepting(reply) else { throw CalibrationError.message("Reply did not match: \(reply)") }
        return reply
    }
}

final class ScalerTests: XCTestCase {
    func testApplyReadBackAndRestore() throws {
        let device = MockExtron(), original = device.setting
        let scaler = ExtronScaler(device)
        let connection = try scaler.connection()
        let target = Geometry(width: 1320, height: 928)
        var backup: Recovery?
        try scaler.apply(target, expected: connection) {
            XCTAssertEqual(device.setting, original)
            backup = $0
        }
        XCTAssertEqual(device.setting, target)
        XCTAssertEqual(try scaler.geometry(), target)
        try scaler.restore(XCTUnwrap(backup))
        XCTAssertEqual(device.setting, original)
        try scaler.restore(XCTUnwrap(backup))
        XCTAssertEqual(device.writes, 2)
    }

    func testWrongReadBackRollsBack() throws {
        let device = MockExtron(), original = device.setting
        device.wrongReadbackOnce = true
        let scaler = ExtronScaler(device)
        let connection = try scaler.connection()
        XCTAssertThrowsError(try scaler.apply(Geometry(width: 1320, height: 928), expected: connection) { _ in })
        XCTAssertEqual(device.setting, original)
        XCTAssertEqual(device.writes, 2)
    }

    func testDisconnectRetainsRestoreAndRefusesDifferentUnit() throws {
        let device = MockExtron(), original = device.setting
        device.disconnectOnWrite = true
        let scaler = ExtronScaler(device)
        let connection = try scaler.connection()
        var journal: Recovery?
        XCTAssertThrowsError(try scaler.apply(Geometry(width: 1320, height: 928), expected: connection) { journal = $0 })
        let saved = try XCTUnwrap(journal)
        device.disconnected = false
        device.disconnectOnWrite = false
        device.address = "01-23-45-67-89-CD"
        XCTAssertThrowsError(try scaler.restore(saved))
        XCTAssertEqual(device.writes, 1)
        device.address = "01-23-45-67-89-AB"
        try scaler.restore(saved)
        XCTAssertEqual(device.setting, original)
    }

    func testPresetPortableArchiveAndIdempotentImport() throws {
        let scaler = ExtronScaler(MockExtron())
        let connection = try scaler.connection()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "Presets.json")
        let first = CalibrationProfile(name: "Living room", connection: connection, displayKey: "display",
                                       geometry: Geometry(width: 1320, height: 928))
        let other = CalibrationProfile(name: "Living room", connection: connection, displayKey: "other",
                                       geometry: Geometry(width: 1430, height: 1000))
        try PresetArchive(presets: [first]).write(to: url)
        let imported = try PresetArchive.read(from: url)
        XCTAssertEqual(imported.presets, [first])
        let merged = imported.merged(with: [other])
        XCTAssertEqual(merged.map(\.name), ["Living room", "Living room (2)"])
        XCTAssertEqual(imported.merged(with: merged), merged)
        let malformed = CalibrationProfile(name: "Invalid", connection: connection, displayKey: "display",
                                           geometry: Geometry(width: -2, height: 928))
        XCTAssertThrowsError(try PresetArchive(presets: [malformed]).write(to: url))
        XCTAssertEqual(try PresetArchive.read(from: url).presets, [first])
    }

    func testModeDriftAndJournalFailurePreventWrite() throws {
        let device = MockExtron()
        let scaler = ExtronScaler(device)
        let connection = try scaler.connection()
        let target = Geometry(width: 1320, height: 928)
        device.rate = "34"
        XCTAssertThrowsError(try scaler.apply(target, expected: connection) { _ in XCTFail("Unexpected journal write") })
        device.rate = "45"
        XCTAssertThrowsError(try scaler.apply(target, expected: connection) { _ in throw CalibrationError.message("Disk full") })
        XCTAssertEqual(device.writes, 0)
    }
}
