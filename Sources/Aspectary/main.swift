import ApplicationServices
import CalibrationCore
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case let origin? where origin.wholeMatch(of: /chrome-extension:\/\/[a-p]{32}\//) != nil:
    FillframeBridge.run()
case "--register-fillframe":
    do {
        guard arguments.count == 2 || (arguments.count == 3 && arguments[2] == "--testing") else {
            throw CalibrationError.message("Usage: --register-fillframe EXTENSION_ID [--testing]")
        }
        try FillframeBridge.register(id: arguments[1], testing: arguments.count == 3)
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
case "--mouse-diagnostics":
    guard arguments.count == 2 else { exit(2) }
    let mask = CGEventMask(1) << CGEventType.leftMouseDown.rawValue
    let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                options: .defaultTap, eventsOfInterest: mask,
                                callback: { _, _, event, _ in Unmanaged.passUnretained(event) }, userInfo: nil)
    let result = """
    Accessibility: \(AXIsProcessTrusted())
    Input monitoring: \(CGPreflightListenEventAccess())
    Event posting: \(CGPreflightPostEventAccess())
    Active mouse tap created: \(tap != nil)
    """
    if let tap { CFMachPortInvalidate(tap) }
    do {
        try Data(result.utf8).write(to: URL(fileURLWithPath: arguments[1]), options: .withoutOverwriting)
    } catch { exit(1) }
case "--mcp":
    AspectaryMCP.run()
case "--reference-card":
    do {
        guard arguments.count == 2 else { throw CalibrationError.message("Supply a PDF output path.") }
        let file = URL(fileURLWithPath: arguments[1])
        guard !FileManager.default.fileExists(atPath: file.path) else {
            throw CalibrationError.message("A file already exists at the selected path.")
        }
        try CalibrationPattern.saveCard(to: file)
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
default:
    AspectaryApp.main()
}
