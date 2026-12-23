import AppKit
import Foundation
import Observation
import SpotiSaverCore

@MainActor
@Observable
final class AppModel {
    var config: SpotiSaverConfig {
        didSet {
            guard config != oldValue else { return }
            scheduleConfigSave()
        }
    }
    var manifest: ArtworkManifest
    var historyIndex: HistoryIndex?
    var profile: SpotifyProfile?
    var isAuthenticated: Bool
    var isSigningIn = false
    var isSyncing = false
    var isImporting = false
    var statusMessage: String = ""
    var errorMessage: String?
    var installState: ScreenSaverInstaller.InstallState
    var cacheFootprint: String
    var previewSwapCounter: Int = 0

    @ObservationIgnored let auth = SpotifyPKCEAuth()
    @ObservationIgnored lazy var client = SpotifyClient(auth: auth)
    @ObservationIgnored lazy var syncService = ArtworkSyncService(client: client)
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    var quotaExceeded: Bool { client.quotaExceededTripped }

    init() {
        let loadedConfig = SpotiSaverConfig.load()
        self.config = loadedConfig
        self.manifest = ArtworkManifest.load()
        self.historyIndex = HistoryIndex.load()
        self.isAuthenticated = KeychainTokenStore.load() != nil
        self.installState = ScreenSaverInstaller.currentState()
        self.cacheFootprint = ArtworkSyncService.cacheFootprintDescription()

        if isAuthenticated {
            Task { await refreshProfileSilently() }
        }
    }

    func refreshInstallState() {
        installState = ScreenSaverInstaller.currentState()
        cacheFootprint = ArtworkSyncService.cacheFootprintDescription()
    }

    private func scheduleConfigSave() {
        saveTask?.cancel()
        let snapshot = config
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            try? snapshot.save()
        }
    }

    func flushConfigSave() {
        saveTask?.cancel()
        try? config.save()
    }

    func signInWithSpotify() {
        guard !isSigningIn else { return }
        flushConfigSave()
        errorMessage = nil
        isSigningIn = true
        statusMessage = "Waiting for Spotify authorization in your browser…"

        Task {
            defer { isSigningIn = false }
            do {
                _ = try await auth.authorize(clientID: config.spotifyClientID)
                isAuthenticated = true
                client.resetQuotaTrip()
                statusMessage = "Connected to Spotify. Checking profile…"
                profile = try await client.fetchCurrentUserProfile()
                statusMessage = "Connected as \(profile?.displayName ?? profile?.id ?? "Spotify user")."
                if manifest.items.isEmpty {
                    await syncArtwork()
                }
            } catch {
                if case SpotifyAuthError.cancelled = error {
                    statusMessage = ""
                } else {
                    errorMessage = error.localizedDescription
                    statusMessage = ""
                }
            }
        }
    }

    func cancelSignIn() {
        auth.cancel()
        isSigningIn = false
        statusMessage = ""
    }

    func signOutSpotify() {
        KeychainTokenStore.clear()
        isAuthenticated = false
        profile = nil
        client.resetQuotaTrip()
        statusMessage = "Signed out of Spotify."
        errorMessage = nil
    }

    func refreshProfileSilently() async {
        do {
            profile = try await client.fetchCurrentUserProfile()
            isAuthenticated = true
        } catch SpotifyAPIError.unauthorized {
            isAuthenticated = false
            profile = nil
        } catch {
            // Keep existing status quiet on background startup check.
        }
    }

    func syncArtwork() async {
        guard !isSyncing else { return }
        flushConfigSave()
        errorMessage = nil
        isSyncing = true
        statusMessage = "Preparing sync…"

        defer {
            isSyncing = false
            cacheFootprint = ArtworkSyncService.cacheFootprintDescription()
        }

        do {
            let updated = try await syncService.sync(
                config: config,
                historyIndex: historyIndex,
                onProgress: { [weak self] msg in
                    self?.statusMessage = msg
                }
            )
            manifest = updated
            if updated.items.isEmpty {
                statusMessage = "No album covers were returned for this source."
            } else {
                statusMessage = "Synced \(updated.items.count) album covers (\(updated.sourceDescription))."
            }
        } catch {
            errorMessage = error.localizedDescription
            statusMessage = ""
        }
    }

    func importHistoryFiles(_ urls: [URL]) {
        guard !isImporting, !urls.isEmpty else { return }
        errorMessage = nil
        isImporting = true
        statusMessage = "Parsing Spotify Extended Streaming History…"

        Task {
            defer { isImporting = false }
            do {
                let index = try await StreamingHistoryImporter.importFiles(
                    at: urls,
                    minimumPlaySeconds: config.minimumPlaySeconds
                )
                historyIndex = index
                statusMessage = "Imported \(index.qualifyingStreams.formatted()) streams across \(index.topAlbums.count.formatted()) top albums."
                if isAuthenticated && (config.sourceMode == .allTimeHistory || config.sourceMode == .combined) {
                    await syncArtwork()
                }
            } catch {
                errorMessage = error.localizedDescription
                statusMessage = ""
            }
        }
    }

    func installScreenSaver() {
        errorMessage = nil
        do {
            flushConfigSave()
            try ScreenSaverInstaller.installOrUpdate()
            installState = ScreenSaverInstaller.currentState()
            statusMessage = "Installed SpotiSaver.saver to ~/Library/Screen Savers."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearArtworkCache() {
        ArtworkSyncService.clearCache()
        manifest = ArtworkManifest()
        cacheFootprint = ArtworkSyncService.cacheFootprintDescription()
        statusMessage = "Cleared cached album covers."
    }

    func resetAppearanceDefaults() {
        let defaults = SpotiSaverConfig()
        config.tileStyle = defaults.tileStyle
        config.rows = defaults.rows
        config.tileGap = defaults.tileGap
        config.cornerRadiusRatio = defaults.cornerRadiusRatio
        config.motionStyle = defaults.motionStyle
        config.swapInterval = defaults.swapInterval
        config.springEnergy = defaults.springEnergy
        config.backgroundStyle = defaults.backgroundStyle
        config.showSubtleBorder = defaults.showSubtleBorder
    }

    func triggerPreviewSwap() {
        previewSwapCounter &+= 1
    }

    func setBackgroundRefresh(_ schedule: BackgroundRefreshSchedule) {
        errorMessage = nil
        let previous = config.backgroundRefresh
        config.backgroundRefresh = schedule
        flushConfigSave()
        do {
            try BackgroundSyncScheduler.apply(schedule: schedule)
            switch schedule {
            case .off:
                statusMessage = "Background refresh disabled."
            case .daily:
                statusMessage = "Scheduled daily headless refresh (0 MB idle)."
            case .weekly:
                statusMessage = "Scheduled weekly headless refresh (0 MB idle)."
            }
        } catch {
            config.backgroundRefresh = previous
            flushConfigSave()
            errorMessage = error.localizedDescription
        }
    }
}
