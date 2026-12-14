import CalibrationCore
import Foundation
import CoreFoundation

/// Local stdio MCP. The app remains the sole owner of live scaler writes.
@MainActor
enum AspectaryMCP {
    typealias Object = [String: Any]

    private static let tools: [Object] = [
        tool("aspectary_status", "Report local capabilities and whether scaler recovery is available."),
        tool("aspectary_measure_photo", "Calculate horizontal correction and centered crop from a local calibration photo. Returns geometry only.", [
            "path": ["type": "string", "description": "Absolute path to the user-selected JPEG, HEIC or PNG"],
            "width": ["type": "integer", "minimum": 320, "maximum": 8192, "default": 1920],
            "height": ["type": "integer", "minimum": 240, "maximum": 4320, "default": 1080],
            "allow_straight_on_estimate": ["type": "boolean", "default": false]
        ], required: ["path"])
    ]

    private static func tool(_ name: String, _ description: String, _ properties: Object = [:],
                             required: [String] = []) -> Object {
        ["name": name, "description": description, "annotations": ["readOnlyHint": true, "openWorldHint": false],
         "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false]]
    }

    static func run() {
        while let line = readLine() {
            guard let request = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? Object else {
                emit(error(NSNull(), -32700, "Invalid JSON"))
                continue
            }
            guard request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else {
                emit(error(request["id"] ?? NSNull(), -32600, "Invalid request"))
                continue
            }
            guard let id = request["id"] else { continue }
            let params = request["params"] as? Object ?? [:]
            let result: Object
            switch method {
            case "initialize":
                let requested = params["protocolVersion"] as? String
                let version = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"].contains(requested)
                    ? requested! : "2025-11-25"
                result = ["protocolVersion": version, "capabilities": ["tools": Object()],
                          "serverInfo": ["name": "aspectary", "version": "0.2.12"]]
            case "ping": result = [:]
            case "tools/list": result = ["tools": tools]
            case "tools/call":
                guard let name = params["name"] as? String,
                      tools.contains(where: { $0["name"] as? String == name }) else {
                    emit(error(id, -32602, "Unknown Aspectary tool"))
                    continue
                }
                do {
                    let data = try call(name, params["arguments"] as? Object ?? [:])
                    let encoded = try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys])
                    result = ["content": [["type": "text", "text": String(decoding: encoded, as: UTF8.self)]],
                              "structuredContent": data]
                } catch {
                    result = ["content": [["type": "text", "text": error.localizedDescription]], "isError": true]
                }
            default:
                emit(error(id, -32601, "Unknown method"))
                continue
            }
            emit(["jsonrpc": "2.0", "id": id, "result": result])
        }
    }

    private static func call(_ tool: String, _ a: Object) throws -> Object {
        switch tool {
        case "aspectary_status":
            let recovery = URL.applicationSupportDirectory.appending(path: "Aspectary/Restore.json")
            return ["offline": true, "screen_capture": false, "scaler_writes": "native_app_only",
                    "serial_ports": SerialTransport.ports().count,
                    "restore_available": FileManager.default.fileExists(atPath: recovery.path)]
        default:
            guard let path = a["path"] as? String, path.hasPrefix("/") else {
                throw CalibrationError.message("Supply the absolute path of a local calibration photo.")
            }
            let width = try number(a, "width", 1920, 320...8192)
            let height = try number(a, "height", 1080, 240...4320)
            guard width.rounded() == width, height.rounded() == height else {
                throw CalibrationError.message("Width and height must be whole pixels.")
            }
            let image = try CalibrationPattern.loadPhoto(URL(fileURLWithPath: path))
            let raster = Raster(Int(width),Int(height))
            return try metrics(PhotoDetector().analyze(image, raster: raster,
                allowApproximation: a["allow_straight_on_estimate"] as? Bool ?? false), raster: raster)
        }
    }

    private static func number(_ a: Object, _ key: String, _ fallback: Double, _ range: ClosedRange<Double>) throws -> Double {
        guard let value = a[key] else { return fallback }
        guard let numeric = value as? NSNumber, CFGetTypeID(numeric) != CFBooleanGetTypeID(),
              range.contains(numeric.doubleValue) else {
            throw CalibrationError.message("Invalid number for \(key).")
        }
        return numeric.doubleValue
    }

    private static func metrics(_ result: PhotoResult, raster: Raster) throws -> Object {
        let report = try MeasurementReport(result: result, raster: raster).json()
        guard let object = try JSONSerialization.jsonObject(with: report) as? Object else {
            throw CalibrationError.message("Could not encode the measurement.")
        }
        return object
    }

    private static func error(_ id: Any, _ code: Int, _ message: String) -> Object {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private static func emit(_ object: Object) {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        FileHandle.standardOutput.write(data + Data([10]))
    }
}
