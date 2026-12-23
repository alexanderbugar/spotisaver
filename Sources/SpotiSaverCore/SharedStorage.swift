import Darwin
import Foundation

/// Resolves shared on-disk storage readable by both `SpotiSaver.app` and the sandboxed
/// `legacyScreenSaver` host process.
public enum SpotiSaverStorage {
    public static let updateNotificationName = Notification.Name("local.bugar.spotisaver.didUpdate")

    /// Real user home directory, bypassing `legacyScreenSaver`'s sandbox container redirect.
    public static var realHomeDirectory: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    public static var appSupportDirectory: URL {
        realHomeDirectory
            .appending(path: "Library/Application Support/SpotiSaver", directoryHint: .isDirectory)
    }

    public static var settingsURL: URL {
        appSupportDirectory.appending(path: "settings.json")
    }

    public static var manifestURL: URL {
        appSupportDirectory.appending(path: "manifest.json")
    }

    public static var historyIndexURL: URL {
        appSupportDirectory.appending(path: "history-index.json")
    }

    public static var trackMetadataCacheURL: URL {
        appSupportDirectory.appending(path: "track-metadata-cache.json")
    }

    public static var artworkCacheDirectory: URL {
        appSupportDirectory.appending(path: "ArtworkCache", directoryHint: .isDirectory)
    }

    public static var userScreenSaversDirectory: URL {
        realHomeDirectory
            .appending(path: "Library/Screen Savers", directoryHint: .isDirectory)
    }

    public static var installedSaverURL: URL {
        userScreenSaversDirectory.appending(path: "SpotiSaver.saver", directoryHint: .isDirectory)
    }

    public static func ensureDirectoriesExist() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: appSupportDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: artworkCacheDirectory, withIntermediateDirectories: true)
    }

    public static func artworkFileURL(forFilename filename: String) -> URL {
        artworkCacheDirectory.appending(path: filename)
    }

    public static func postDidUpdateNotification() {
        DistributedNotificationCenter.default().postNotificationName(
            updateNotificationName,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }
}
