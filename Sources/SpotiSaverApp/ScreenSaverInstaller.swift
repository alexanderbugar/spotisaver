import AppKit
import Foundation
import SpotiSaverCore

@MainActor
enum ScreenSaverInstaller {
    enum InstallState: Equatable {
        case notInstalled
        case installed
        case updateAvailable
    }

    static var bundledSaverURL: URL? {
        // 1. Inside SpotiSaver.app/Contents/Resources/SpotiSaver.saver
        if let res = Bundle.main.url(forResource: "SpotiSaver", withExtension: "saver") {
            return res
        }
        // 2. Sibling .build/SpotiSaver.saver during local development
        let appParent = Bundle.main.bundleURL.deletingLastPathComponent()
        let sibling = appParent.appending(path: "SpotiSaver.saver")
        if FileManager.default.fileExists(atPath: sibling.path) {
            return sibling
        }
        return nil
    }

    static func currentState() -> InstallState {
        let fm = FileManager.default
        let dest = SpotiSaverStorage.installedSaverURL
        guard fm.fileExists(atPath: dest.path) else { return .notInstalled }

        guard let source = bundledSaverURL else { return .installed }
        let srcBinary = source.appending(path: "Contents/MacOS/SpotiSaver")
        let dstBinary = dest.appending(path: "Contents/MacOS/SpotiSaver")

        if let srcDate = try? fm.attributesOfItem(atPath: srcBinary.path)[.modificationDate] as? Date,
           let dstDate = try? fm.attributesOfItem(atPath: dstBinary.path)[.modificationDate] as? Date,
           srcDate > dstDate.addingTimeInterval(2) {
            return .updateAvailable
        }
        return .installed
    }

    static func installOrUpdate() throws {
        guard let source = bundledSaverURL else {
            throw NSError(
                domain: "SpotiSaver",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Couldn’t find SpotiSaver.saver inside the app bundle. Build with `bash Scripts/build` first."]
            )
        }
        let fm = FileManager.default
        try fm.createDirectory(at: SpotiSaverStorage.userScreenSaversDirectory, withIntermediateDirectories: true)
        let dest = SpotiSaverStorage.installedSaverURL

        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try fm.copyItem(at: source, to: dest)
        restartLegacyScreenSaverHost()
    }

    static func restartLegacyScreenSaverHost() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        task.arguments = ["legacyScreenSaver"]
        try? task.run()
    }

    static func openScreenSaverSettings() {
        // macOS 26/27 hosts Screen Saver under Wallpaper settings; fall back to ScreenSaver pane URL.
        let candidates = [
            "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension",
            "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension"
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) {
                return
            }
        }
    }
}
