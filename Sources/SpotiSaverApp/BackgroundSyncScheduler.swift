import Darwin
import Foundation
import SpotiSaverCore

/// Manages a zero-idle-RAM `launchd` LaunchAgent that runs `SpotiSaver --sync` infrequently
/// (daily or weekly) and exits immediately after refreshing artwork.
@MainActor
enum BackgroundSyncScheduler {
    static let label = "local.bugar.spotisaver.sync"

    static var launchAgentsDirectory: URL {
        SpotiSaverStorage.realHomeDirectory
            .appending(path: "Library/LaunchAgents", directoryHint: .isDirectory)
    }

    static var plistURL: URL {
        launchAgentsDirectory.appending(path: "\(label).plist")
    }

    static func apply(schedule: BackgroundRefreshSchedule) throws {
        unloadIfLoaded()

        guard let interval = schedule.intervalSeconds else {
            try? FileManager.default.removeItem(at: plistURL)
            return
        }

        guard let executablePath = Bundle.main.executableURL?.path else {
            throw NSError(
                domain: "SpotiSaver",
                code: 10,
                userInfo: [NSLocalizedDescriptionKey: "Couldn’t locate the SpotiSaver executable to register background refresh."]
            )
        }

        try FileManager.default.createDirectory(at: launchAgentsDirectory, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executablePath, "--sync"],
            "StartInterval": interval,
            "RunAtLoad": false,
            "ProcessType": "Background",
            "LowPriorityIO": true,
            "LowPriorityBackgroundIO": true,
            "Nice": 10
        ]

        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: plistURL, options: .atomic)

        let status = runLaunchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
        if status != 0 {
            throw NSError(
                domain: "SpotiSaver",
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "Couldn’t register the background refresh schedule with launchd (exit \(status))."]
            )
        }
    }

    static func unloadIfLoaded() {
        _ = runLaunchctl(["bootout", "gui/\(getuid())/\(label)"])
    }

    private static func runLaunchctl(_ arguments: [String]) -> Int32 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = arguments
        task.standardOutput = Pipe()
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus
        } catch {
            return -1
        }
    }

    /// Runs a single headless sync with no UI or Dock icon, then exits.
    static func runHeadlessSync(force: Bool) async -> Int32 {
        let config = SpotiSaverConfig.load()

        if !force {
            guard let interval = config.backgroundRefresh.intervalSeconds else {
                return 0
            }
            let existing = ArtworkManifest.load()
            if !existing.items.isEmpty {
                let age = Date().timeIntervalSince(existing.updatedAt)
                if age < Double(interval) * 0.85 {
                    return 0
                }
            }
        }

        // Never block a background launchd job on an interactive Keychain dialog.
        guard KeychainTokenStore.load(allowUI: false) != nil else {
            return 0
        }

        let auth = SpotifyPKCEAuth()
        let client = SpotifyClient(auth: auth, allowKeychainUI: false)
        let syncService = ArtworkSyncService(client: client)
        let history = HistoryIndex.load()

        do {
            _ = try await syncService.sync(
                config: config,
                historyIndex: history,
                onProgress: { _ in }
            )
            return 0
        } catch {
            return 1
        }
    }
}
