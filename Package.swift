// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FocusPanel",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "FocusPanel", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("ScriptingBridge"), .linkedFramework("EventKit"), .linkedFramework("AVFoundation")])]
)
