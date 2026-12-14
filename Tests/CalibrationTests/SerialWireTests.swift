@testable import CalibrationCore
import Darwin
import Dispatch
import Foundation
import XCTest

final class SerialWireTests: XCTestCase {
    func testFragmentedWireSessionAppliesReadsBackAndRestores() throws {
        var script = deviceIdentity
        script += deviceIdentity
        script += [
            .init("\u{1b}1XIMG\r", [
                "0*0**1280*720\r\n",
                "0*0*fault*1280*720\r\n",
                "Ximg1,+00000*+00000*", "01920*01080\r", "\n"
            ]),
            .init("\u{1b}1,-20*12*1320*928XIMG\r", ["Ximg1,-20*12*", "1320*928\r\n"]),
            .init("\u{1b}1XIMG\r", ["-00020*+00012*01320*", "00928\r\n"])
        ]
        script += deviceIdentity
        script += [
            .init("\u{1b}1XIMG\r", ["-20*12*1320*928\r\n"]),
            .init("\u{1b}1,0*0*1920*1080XIMG\r", ["Ximg1,0*0*1920*1080\r\n"]),
            .init("\u{1b}1XIMG\r", ["0*0*1920*1080\r\n"]),
            .init("\u{1b}1XIMG\r", ["0*0*1920*1080\r\n"])
        ]
        try withSerialWire(script) { scaler in
            let connection = try scaler.connection()
            XCTAssertEqual(connection.identity, "01-23-45-67-89-ab")
            XCTAssertEqual(connection.input, 2)
            XCTAssertEqual(connection.inputRaster, .hd)
            XCTAssertEqual(connection.outputRaster, .hd)
            XCTAssertEqual(connection.frequency, "060.00")
            XCTAssertTrue(connection.hdcpAuthorized)

            var journal: Recovery?
            let target = Geometry(width: 1320, height: 928, horizontal: -20, vertical: 12)
            try scaler.apply(target, expected: connection) { journal = $0 }
            let recovery = try XCTUnwrap(journal)
            let original = Geometry(width: 1920, height: 1080)
            XCTAssertEqual(recovery.original, original)
            try scaler.restore(recovery)
            XCTAssertEqual(try scaler.geometry(), original)
        }
    }

    func testMismatchedWireReadbackRollsBackToJournaledGeometry() throws {
        var script = deviceIdentity + deviceIdentity
        script += [
            .init("\u{1b}1XIMG\r", ["0*0*1920*1080\r\n"]),
            .init("\u{1b}1,0*0*1320*928XIMG\r", ["Ximg1,0*0*1320*928\r\n"]),
            .init("\u{1b}1XIMG\r", ["0*0*1320*929\r\n"])
        ]
        script += deviceIdentity
        script += [
            .init("\u{1b}1XIMG\r", ["0*0*1320*929\r\n"]),
            .init("\u{1b}1,0*0*1920*1080XIMG\r", ["Ximg1,0*0*1920*", "1080\r\n"]),
            .init("\u{1b}1XIMG\r", ["0*0*1920*", "1080\r\n"]),
            .init("\u{1b}1XIMG\r", ["0*0*1920*1080\r\n"])
        ]
        try withSerialWire(script) { scaler in
            let connection = try scaler.connection()
            var journal: Recovery?
            let target = Geometry(width: 1320, height: 928)
            XCTAssertThrowsError(try scaler.apply(target, expected: connection) { journal = $0 }) { error in
                XCTAssertTrue(error.localizedDescription.contains("Previous geometry restored"), error.localizedDescription)
            }
            let original = Geometry(width: 1920, height: 1080)
            XCTAssertEqual(journal?.original, original)
            XCTAssertEqual(try scaler.geometry(), original)
        }
    }

    private var deviceIdentity: [WireStep] {
        [
            .init("N", ["Pno60-16", "99-01\r", "\n"]),
            .init("\u{1b}CH\r", ["Boot complete\r\n", "Iph 01:23:45:", "67:89:AB\r\n"]),
            .init("!", ["2\r\n"]),
            .init("\u{1b}2APIX\r", ["Apix2*19", "20\r\n"]),
            .init("\u{1b}2ALIN\r", ["1080\n"]),
            .init("2*I", ["Vid2 Typ2 Amt0 ", "Vmt0 Hrt067.50 Vrt060.00\r\n"]),
            .init("\u{1b}1RATE\r", ["Rate1*45\r\n"]),
            .init("\u{1b}E2HDCP\r", ["HdcpE2*1\r\n"])
        ]
    }
}

private struct WireStep: Sendable {
    let command: String
    let fragments: [String]

    init(_ command: String, _ fragments: [String]) {
        self.command = command
        self.fragments = fragments
    }
}

private final class WireCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Void, Error>?
    let signal = DispatchSemaphore(value: 0)

    func finish(_ value: Result<Void, Error>) {
        lock.withLock { result = value }
        signal.signal()
    }

    func read() -> Result<Void, Error>? { lock.withLock { result } }
}

private func withSerialWire(_ script: [WireStep], test: (ExtronScaler) throws -> Void) throws {
    let master = posix_openpt(O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC)
    guard master >= 0 else { throw WireError("Could not open pseudo-terminal master: \(errno)") }
    defer { _ = Darwin.close(master) }
    guard grantpt(master) == 0, unlockpt(master) == 0 else {
        throw WireError("Could not grant and unlock pseudo-terminal: \(errno)")
    }
    var terminalName = [CChar](repeating: 0, count: 256)
    guard ptsname_r(master, &terminalName, terminalName.count) == 0 else {
        throw WireError("Could not resolve pseudo-terminal slave path")
    }
    let path = terminalName.withUnsafeBufferPointer { pointer in
        String(cString: pointer.baseAddress!)
    }
    XCTAssertFalse(SerialTransport.ports().contains(path))
    XCTAssertThrowsError(try SerialTransport(path: path))

    let transport = try SerialTransport(configuring: path)
    let completed = WireCompletion()
    DispatchQueue.global(qos: .userInitiated).async {
        let outcome = Result {
            for step in script {
                try readWireCommand(step.command, master: master)
                for fragment in step.fragments {
                    let bytes = Array(fragment.utf8)
                    let sent = bytes.withUnsafeBytes { Darwin.write(master, $0.baseAddress, $0.count) }
                    guard sent == bytes.count else { throw WireError("Could not send wire reply fragment: \(errno)") }
                    // A distinct kernel write and short separation exercise partial reads.
                    usleep(700)
                }
            }
        }
        completed.finish(outcome)
    }

    let result = Result { try test(ExtronScaler(transport)) }
    let finish = completed.signal.wait(timeout: .now() + 2.5)
    guard finish == .success, let peer = completed.read() else {
        throw WireError("Pseudo-terminal peer did not finish its bounded script")
    }
    try peer.get()
    try result.get()
}

private func readWireCommand(_ command: String, master: Int32) throws {
    let expected = Array(command.utf8)
    var request: [UInt8] = []
    let deadline = ProcessInfo.processInfo.systemUptime+1.8
    while request.count < expected.count, ProcessInfo.processInfo.systemUptime < deadline {
        var descriptor = pollfd(fd: master, events: Int16(POLLIN), revents: 0)
        let ready = poll(&descriptor, 1, 50)
        if ready == 0 || (ready < 0 && errno == EINTR) { continue }
        guard ready > 0, (descriptor.revents & Int16(POLLIN)) != 0 else {
            throw WireError("Pseudo-terminal connection closed while waiting for \(command.debugDescription)")
        }
        var bytes = [UInt8](repeating: 0, count: expected.count-request.count)
        let received = Darwin.read(master, &bytes, bytes.count)
        if received < 0 && (errno == EAGAIN || errno == EINTR) { continue }
        guard received > 0 else { throw WireError("Pseudo-terminal did not receive command bytes") }
        request.append(contentsOf: bytes.prefix(received))
    }
    guard request == expected else {
        let observed = String(decoding: request, as: UTF8.self)
        throw WireError("Expected \(command.debugDescription) but received \(observed.debugDescription)")
    }
}

private struct WireError: LocalizedError {
    let errorDescription: String?
    init(_ detail: String) { errorDescription = detail }
}
