// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Perch",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "Perch", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("ScriptingBridge"), .linkedFramework("EventKit"), .linkedFramework("AVFoundation")])]
)
