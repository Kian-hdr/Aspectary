import CalibrationCore
import Darwin
import Foundation

enum FillframeBridge {
    static let name = "me.kiankonrad.aspectary"
    private static var profileURL: URL {
        URL.applicationSupportDirectory.appending(path: "Aspectary/Fillframe_Live.json")
    }

    static func publish(_ report: MeasurementReport?) throws {
        if report?.previewOnly == true {
            throw CalibrationError.message("Export a real calibration before sending it to Fillframe.")
        }
        let url = profileURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let data = try report?.json() ?? Data("null".utf8)
        try data.write(to: url, options: .atomic)
    }

    static func register(id: String, testing: Bool) throws {
        guard id.wholeMatch(of: /[a-p]{32}/) != nil else {
            throw CalibrationError.message("Supply a 32-character Fillframe extension ID from Chrome.")
        }
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        let directory = URL.applicationSupportDirectory
            .appending(path: testing ? "Google/ChromeForTesting/NativeMessagingHosts" : "Google/Chrome/NativeMessagingHosts")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name + ".json")
        let manifest: [String: Any] = [
            "name": name, "description": "Aspectary calibration for linked Fillframe tabs",
            "path": executable, "type": "stdio", "allowed_origins": ["chrome-extension://\(id)/"]
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys, .prettyPrinted])
        if FileManager.default.fileExists(atPath: url.path) {
            guard try Data(contentsOf: url) == data else {
                throw CalibrationError.message("A different Aspectary bridge is already registered. Remove its manifest before pairing another extension.")
            }
        } else {
            try data.write(to: url, options: .withoutOverwriting)
        }
        print(url.path)
    }

    static func run() {
        // Chrome owns the pipe. Stop promptly when the linked port closes.
        signal(SIGPIPE, SIG_IGN)
        var input = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        var last: Data?
        repeat {
            let data = (try? Data(contentsOf: profileURL)) ?? Data("null".utf8)
            if data != last {
                guard data.count <= 65_536 else { return }
                guard let report = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
                      let message = try? JSONSerialization.data(withJSONObject: ["kind": "aspectary-profile", "report": report]) else {
                    return
                }
                var size = UInt32(message.count)
                var envelope = withUnsafeBytes(of: &size) { Data($0) }
                envelope.append(message)
                do { try FileHandle.standardOutput.write(contentsOf: envelope) }
                catch { return }
                last = data
            }
        } while poll(&input, 1, 300) == 0
    }
}
