// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FanCurve",
    platforms: [.macOS(.v14)],
    targets: [
        // IOKit access to the System Management Controller (C, for the exact struct layout).
        .target(name: "CSMC", linkerSettings: [.linkedFramework("IOKit")]),
        // Sensors, fans, curve, shared config/status.
        .target(name: "FanCurveCore", dependencies: ["CSMC"]),
        // Root daemon that drives the fans.
        .executableTarget(name: "fancurved", dependencies: ["FanCurveCore"]),
        // Menu bar app.
        .executableTarget(name: "FanCurveBar", dependencies: ["FanCurveCore"],
                          linkerSettings: [.linkedFramework("AppKit")]),
        // Read-only diagnostic that dumps fan keys and temperature sensors.
        .executableTarget(name: "smcprobe", dependencies: ["FanCurveCore"]),
        .testTarget(name: "FanCurveCoreTests", dependencies: ["FanCurveCore"]),
    ]
)
