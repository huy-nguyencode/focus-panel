import Foundation

struct ReleaseVersion {
    let version: String
    let build: Int

    init?(_ info: [String: Any]?) {
        guard let info, info["CFBundleIdentifier"] as? String == "local.personal.Perch",
              let version = info["CFBundleShortVersionString"] as? String, !version.isEmpty,
              let rawBuild = info["CFBundleVersion"] as? String, let build = Int(rawBuild), build > 0 else { return nil }
        self.version = version
        self.build = build
    }

    var label: String { "\(version) (build \(build))" }

    func status(onDisk infoURL: URL) -> String {
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let available = ReleaseVersion(plist as? [String: Any]) else {
            return "Couldn’t read the installed version. Try again after the build finishes."
        }
        if available.build > build {
            return "Version \(available.label) is installed. Quit and reopen Focus Panel to use it."
        }
        if available.build < build {
            return "The installed copy is older than the running app. Its version is \(available.label)."
        }
        return "You’re running the latest build installed at this location."
    }
}
