import Darwin
import Foundation

public protocol SISTransport {
    func exchange(_ command: String, accepting: (String) -> Bool) throws -> String
}

/// Wired Extron REMOTE port. One process owns the USB-to-RS-232 TTY at a time.
public final class SerialTransport: SISTransport {
    private let fd: Int32
    private var previous: termios
    private var buffer: [UInt8] = []

    public static func ports() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? [])
            .filter { $0.hasPrefix("cu.usbserial") || $0.hasPrefix("cu.usbmodem") }
            .sorted().map { "/dev/" + $0 }
    }

    public convenience init(path: String) throws {
        guard Self.ports().contains(path) else { throw CalibrationError.message("Connect and select the USB-to-RS-232 adapter.") }
        try self.init(configuring: path)
    }

    // Keep USB discovery enforced at the public entry point. Tests can exercise
    // this same termios setup and byte transport on a local pseudo-terminal.
    init(configuring path: String) throws {
        let handle = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
        guard handle >= 0 else { throw CalibrationError.message("Could not open the selected serial port.") }
        var settings = termios()
        guard ioctl(handle, TIOCEXCL) == 0, tcgetattr(handle, &settings) == 0 else {
            Darwin.close(handle)
            throw CalibrationError.message("The serial port is busy or could not be configured.")
        }
        previous = settings
        cfmakeraw(&settings)
        cfsetspeed(&settings, speed_t(B9600))
        settings.c_cflag |= tcflag_t(CLOCAL | CREAD)
        settings.c_cflag &= ~tcflag_t(CRTSCTS)
        guard tcsetattr(handle, TCSANOW, &settings) == 0 else {
            Darwin.close(handle)
            throw CalibrationError.message("Could not set the serial port to 9600 baud.")
        }
        tcflush(handle, TCIFLUSH)
        fd = handle
    }

    deinit {
        _ = tcsetattr(fd, TCSANOW, &previous)
        Darwin.close(fd)
    }

    public func exchange(_ command: String, accepting: (String) -> Bool) throws -> String {
        let bytes = Array(command.utf8)
        let count = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        guard count == bytes.count else { throw CalibrationError.message("The scaler connection was lost while sending a command.") }
        let deadline = ProcessInfo.processInfo.systemUptime + 1.3
        while ProcessInfo.processInfo.systemUptime < deadline {
            while let end = buffer.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                let line = String(decoding: buffer[..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                buffer.removeFirst(end+1)
                if accepting(line) { return line }
                if line.wholeMatch(of: /E[0-9]{2}/) != nil {
                    throw CalibrationError.message("The scaler rejected a command (\(line)).")
                }
            }
            var pollFD = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pollFD, 1, 60)
            if ready == 0 { continue }
            guard ready > 0, (pollFD.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) == 0 else {
                throw CalibrationError.message("The scaler serial connection was interrupted.")
            }
            var chunk = [UInt8](repeating: 0, count: 512)
            let size = Darwin.read(fd, &chunk, chunk.count)
            if size > 0 { buffer.append(contentsOf: chunk.prefix(size)) }
            if buffer.count > 8192 { buffer.removeAll(keepingCapacity: true) }
        }
        throw CalibrationError.message("The scaler did not answer. Check the REMOTE cable and retry.")
    }
}

public struct ScalerConnection: Codable, Equatable, Sendable {
    public let identity: String
    public let input: Int
    public let inputRaster: Raster
    public let outputRate: Int
    public let frequency: String
    public let outputRaster: Raster
    public let hdcpAuthorized: Bool
}

public struct Recovery: Codable, Equatable, Sendable {
    public let connection: ScalerConnection
    public let original: Geometry
}

public struct CalibrationProfile: Codable, Equatable, Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let connection: ScalerConnection
    public let displayKey: String
    public let geometry: Geometry
    public let measurement: Measurement?
    public init(name: String, connection: ScalerConnection, displayKey: String, geometry: Geometry,
                measurement: Measurement? = nil) {
        self.name = name
        self.connection = connection
        self.displayKey = displayKey
        self.geometry = geometry
        self.measurement = measurement
    }
}

public struct ExtronScaler {
    private let transport: any SISTransport
    private let escape = "\u{1b}"
    public init(_ transport: any SISTransport) { self.transport = transport }

    private func get(_ command: String, tag: String = "", valid: (String) -> Bool) throws -> String {
        func untag(_ line: String) -> String {
            guard !tag.isEmpty, line.hasPrefix(tag) else { return line }
            return String(line.dropFirst(tag.count))
        }
        return untag(try transport.exchange(command, accepting: { valid(untag($0)) }))
    }

    private func number(_ command: String, tag: String = "", limits: ClosedRange<Int>) throws -> Int {
        Int(try get(command, tag: tag) { Int($0).map(limits.contains) ?? false })!
    }

    public func connection() throws -> ScalerConnection {
        _ = try get("N", tag: "Pno") {
            ["60-1699-01", "60-1699-02", "60-1699-03", "60-1699-11",
             "60-1699-12", "60-1699-13", "60-1699-14"].contains($0)
        }
        let address = try get(escape+"CH\r", tag: "Iph ") {
            $0.wholeMatch(of: /[0-9A-Fa-f]{2}([-:][0-9A-Fa-f]{2}){5}/) != nil
        }.lowercased().replacingOccurrences(of: ":", with: "-")
        let input = try number("!", limits: 1...4)
        let activeWidth = try number(escape+"\(input)APIX\r", tag: "Apix\(input)*", limits: 320...8192)
        let activeHeight = try number(escape+"\(input)ALIN\r", tag: "Alin\(input)*", limits: 240...4320)
        let info = try get("\(input)*I") { $0.contains("Vrt") && $0.contains("Typ") }
        guard info.contains("Typ2"), let frequency = info.components(separatedBy: "Vrt").last,
              let hz = Double(frequency.trimmingCharacters(in: .whitespaces)), hz > 0 else {
            throw CalibrationError.message("Select the Extron HDMI input that is connected to the Mac.")
        }
        let rate = try number(escape+"1RATE\r", tag: "Rate1*", limits: 10...205)
        let hdcp = try number(escape+"E\(input)HDCP\r", tag: "HdcpE\(input)*", limits: 0...1)
        guard let raster = Self.outputRaster(rate) else {
            throw CalibrationError.message("Use a standard progressive Extron output mode such as 1080p or 720p.")
        }
        return ScalerConnection(identity: address, input: input, inputRaster: Raster(activeWidth, activeHeight),
                                outputRate: rate, frequency: frequency, outputRaster: raster, hdcpAuthorized: hdcp == 1)
    }

    private static func outputRaster(_ code: Int) -> Raster? {
        switch code {
        case 10...23:
            [Raster(640,480), Raster(800,600), Raster(1024,768), Raster(1280,768), Raster(1280,800),
             Raster(1280,1024), Raster(1360,768), Raster(1366,768), Raster(1440,900), Raster(1400,1050),
             Raster(1600,900), Raster(1680,1050), Raster(1600,1200), Raster(1920,1200)][code-10]
        case 29...34: Raster(1280,720)
        case 38...45: .hd
        case 46...53: Raster(2048,1080)
        case 54: Raster(2048,1200)
        case 55: Raster(2048,1536)
        case 56: Raster(2560,1080)
        case 57: Raster(2560,1440)
        case 58: Raster(2560,1600)
        case 59...66: Raster(3840,2160)
        case 69...76: Raster(4096,2160)
        default: nil
        }
    }

    private func decode(_ response: String) -> Geometry? {
        let pieces = response.split(separator: "*", omittingEmptySubsequences: false)
        guard pieces.count == 4 else { return nil }
        let fields = pieces.compactMap { Int($0) }
        guard fields.count == 4, (-4096...4096).contains(fields[0]), (-2160...2160).contains(fields[1]),
              (10...8192).contains(fields[2]), (10...4320).contains(fields[3]) else { return nil }
        return Geometry(width: fields[2], height: fields[3], horizontal: fields[0], vertical: fields[1])
    }

    public func geometry() throws -> Geometry {
        let response = try get(escape+"1XIMG\r", tag: "Ximg1,") { decode($0) != nil }
        return decode(response)!
    }

    private func write(_ g: Geometry) throws {
        let value = "\(g.horizontal)*\(g.vertical)*\(g.width)*\(g.height)"
        _ = try get(escape+"1,"+value+"XIMG\r", tag: "Ximg1,") { decode($0) == g }
        guard try geometry() == g else { throw CalibrationError.message("The scaler returned different geometry after the write.") }
    }

    public func apply(_ target: Geometry, expected: ScalerConnection, log: (Recovery) throws -> Void) throws {
        guard try connection() == expected else {
            throw CalibrationError.message("The scaler or signal mode changed. Close the test pattern and reconnect before applying.")
        }
        let previous = try geometry()
        if target == previous { return }
        let recovery = Recovery(connection: expected, original: previous)
        try log(recovery)
        do { try write(target) }
        catch let applicationError {
            do { try restore(recovery) }
            catch {
                throw CalibrationError.message("Update interrupted. Reconnect the original scaler and choose Restore. \(error.localizedDescription)")
            }
            throw CalibrationError.message("Update could not be verified. Previous geometry restored. \(applicationError.localizedDescription)")
        }
    }

    public func restore(_ recovery: Recovery) throws {
        guard try connection() == recovery.connection else {
            throw CalibrationError.message("Reconnect the original scaler and signal mode before restoring.")
        }
        if try geometry() != recovery.original { try write(recovery.original) }
    }
}
