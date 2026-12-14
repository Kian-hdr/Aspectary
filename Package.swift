// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Aspectary",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Aspectary", targets: ["Aspectary"])],
    targets: [
        .target(name: "CalibrationCore"),
        .executableTarget(name: "Aspectary", dependencies: ["CalibrationCore"]),
        .testTarget(name: "CalibrationTests", dependencies: ["CalibrationCore"])
    ]
)
