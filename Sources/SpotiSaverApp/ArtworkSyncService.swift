import CryptoKit
import Foundation
import SpotiSaverCore

/// Resolves album metadata according to the user's chosen source mode, caches only strictly
/// necessary cover images locally for the screensaver, and keeps Spotify quota usage gentle.
@MainActor
final class ArtworkSyncService {
    private let client: SpotifyClient

    init(client: SpotifyClient) {
        self.client = client
    }

    struct CachedTrackArtwork: Codable, Sendable {
        let albumID: String
        let albumName: String
        let artistName: String
        let imageURL: String
    }

    func sync(
        config: SpotiSaverConfig,
        historyIndex: HistoryIndex?,
        onProgress: @escaping @MainActor (String) -> Void
    ) async throws -> ArtworkManifest {
        try SpotiSaverStorage.ensureDirectoriesExist()

        var candidates: [ArtworkRecord] = []
        var seenAlbumIDs = Set<String>()

        func appendUnique(_ record: ArtworkRecord) {
            guard !seenAlbumIDs.contains(record.albumID), candidates.count < config.maxAlbums else { return }
            seenAlbumIDs.insert(record.albumID)
            candidates.append(record)
        }

        let sourceSummary: String

        switch config.sourceMode {
        case .topSongs:
            onProgress("Fetching your Top Songs (\(config.topSongsTimeRange.title))…")
            let tracks = try await client.fetchTopTracks(timeRange: config.topSongsTimeRange, maxItems: config.maxAlbums)
            for track in tracks {
                guard let imageURL = track.album.preferredArtworkURL else { continue }
                appendUnique(ArtworkRecord(
                    id: "top-\(track.album.id)",
                    albumID: track.album.id,
                    albumName: track.album.name,
                    artistName: track.album.primaryArtist,
                    trackName: track.name,
                    imageURL: imageURL,
                    localFilename: Self.filename(for: track.album.id),
                    source: .topSongs
                ))
            }
            sourceSummary = "Top Songs · \(config.topSongsTimeRange.title)"

        case .allTimeHistory:
            let historyRecords = try await resolveHistoryRecords(config: config, historyIndex: historyIndex, limit: config.maxAlbums, onProgress: onProgress)
            for rec in historyRecords { appendUnique(rec) }
            sourceSummary = "All-Time History · \(config.historyGrouping.title)"

        case .savedAlbums:
            onProgress("Fetching your Saved Albums…")
            let albums = try await client.fetchSavedAlbums(maxItems: config.maxAlbums)
            for album in albums {
                guard let imageURL = album.preferredArtworkURL else { continue }
                appendUnique(ArtworkRecord(
                    id: "album-\(album.id)",
                    albumID: album.id,
                    albumName: album.name,
                    artistName: album.primaryArtist,
                    imageURL: imageURL,
                    localFilename: Self.filename(for: album.id),
                    source: .savedAlbums
                ))
            }
            sourceSummary = "Saved Albums"

        case .likedSongs:
            onProgress("Fetching your Liked Songs…")
            let tracks = try await client.fetchLikedTracks(maxItems: min(300, config.maxAlbums * 2))
            for track in tracks {
                guard let imageURL = track.album.preferredArtworkURL else { continue }
                appendUnique(ArtworkRecord(
                    id: "liked-\(track.album.id)",
                    albumID: track.album.id,
                    albumName: track.album.name,
                    artistName: track.album.primaryArtist,
                    trackName: track.name,
                    imageURL: imageURL,
                    localFilename: Self.filename(for: track.album.id),
                    source: .likedSongs
                ))
            }
            sourceSummary = "Liked Songs"

        case .combined:
            var parts: [String] = []
            if config.includeHistoryInMix, let historyIndex {
                let historyRecords = try await resolveHistoryRecords(config: config, historyIndex: historyIndex, limit: config.maxAlbums, onProgress: onProgress)
                for rec in historyRecords { appendUnique(rec) }
                if !historyRecords.isEmpty { parts.append("All-Time") }
            }
            if config.includeTopSongsInMix {
                onProgress("Fetching Top Songs for Combined Mix…")
                let tracks = try await client.fetchTopTracks(timeRange: config.topSongsTimeRange, maxItems: 50)
                for track in tracks {
                    guard let imageURL = track.album.preferredArtworkURL else { continue }
                    appendUnique(ArtworkRecord(
                        id: "top-\(track.album.id)",
                        albumID: track.album.id,
                        albumName: track.album.name,
                        artistName: track.album.primaryArtist,
                        trackName: track.name,
                        imageURL: imageURL,
                        localFilename: Self.filename(for: track.album.id),
                        source: .topSongs
                    ))
                }
                parts.append("Top Songs")
            }
            if config.includeSavedAlbumsInMix && candidates.count < config.maxAlbums {
                onProgress("Fetching Saved Albums for Combined Mix…")
                let albums = try await client.fetchSavedAlbums(maxItems: config.maxAlbums)
                for album in albums {
                    guard let imageURL = album.preferredArtworkURL else { continue }
                    appendUnique(ArtworkRecord(
                        id: "album-\(album.id)",
                        albumID: album.id,
                        albumName: album.name,
                        artistName: album.primaryArtist,
                        imageURL: imageURL,
                        localFilename: Self.filename(for: album.id),
                        source: .savedAlbums
                    ))
                }
                parts.append("Albums")
            }
            if config.includeLikedSongsInMix && candidates.count < config.maxAlbums {
                onProgress("Fetching Liked Songs for Combined Mix…")
                let tracks = try await client.fetchLikedTracks(maxItems: 150)
                for track in tracks {
                    guard let imageURL = track.album.preferredArtworkURL else { continue }
                    appendUnique(ArtworkRecord(
                        id: "liked-\(track.album.id)",
                        albumID: track.album.id,
                        albumName: track.album.name,
                        artistName: track.album.primaryArtist,
                        trackName: track.name,
                        imageURL: imageURL,
                        localFilename: Self.filename(for: track.album.id),
                        source: .likedSongs
                    ))
                }
                parts.append("Liked")
            }
            sourceSummary = parts.isEmpty ? "Combined Mix" : parts.joined(separator: " + ")
        }

        // Download missing cover images gently (4 concurrent).
        let downloadedRecords = try await cacheImages(for: candidates, onProgress: onProgress)
        pruneUnusedCacheFiles(keeping: Set(downloadedRecords.map(\.localFilename)))

        let manifest = ArtworkManifest(
            updatedAt: Date(),
            sourceDescription: sourceSummary,
            items: downloadedRecords
        )
        try manifest.save()
        return manifest
    }

    private func resolveHistoryRecords(
        config: SpotiSaverConfig,
        historyIndex: HistoryIndex?,
        limit: Int,
        onProgress: @escaping @MainActor (String) -> Void
    ) async throws -> [ArtworkRecord] {
        guard let historyIndex else {
            throw NSError(
                domain: "SpotiSaver",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Import your Spotify Extended Streaming History JSON files first."]
            )
        }

        var metadataCache = loadTrackMetadataCache()

        struct TargetItem {
            let trackID: String
            let trackName: String?
            let fallbackAlbum: String
            let fallbackArtist: String
            let playCount: Int
            let msPlayed: Int64
        }

        let orderedTargets: [TargetItem]
        switch config.historyGrouping {
        case .albums:
            let sorted = historyIndex.topAlbums.sorted { lhs, rhs in
                switch config.historyRanking {
                case .listeningTime: lhs.msPlayed > rhs.msPlayed
                case .playCount: lhs.playCount > rhs.playCount
                }
            }
            orderedTargets = sorted.prefix(limit).map {
                TargetItem(
                    trackID: $0.representativeTrackID,
                    trackName: nil,
                    fallbackAlbum: $0.albumName,
                    fallbackArtist: $0.artistName,
                    playCount: $0.playCount,
                    msPlayed: $0.msPlayed
                )
            }

        case .tracks:
            let sorted = historyIndex.topTracks.sorted { lhs, rhs in
                switch config.historyRanking {
                case .listeningTime: lhs.msPlayed > rhs.msPlayed
                case .playCount: lhs.playCount > rhs.playCount
                }
            }
            orderedTargets = sorted.prefix(limit).map {
                TargetItem(
                    trackID: $0.trackID,
                    trackName: $0.trackName,
                    fallbackAlbum: $0.albumName,
                    fallbackArtist: $0.artistName,
                    playCount: $0.playCount,
                    msPlayed: $0.msPlayed
                )
            }
        }

        let uncachedIDs = orderedTargets.map(\.trackID).filter { metadataCache[$0] == nil }
        if !uncachedIDs.isEmpty {
            onProgress("Resolving artwork for \(uncachedIDs.count) All-Time entries…")
            let resolvedTracks = try await client.fetchTracks(ids: uncachedIDs)
            for track in resolvedTracks {
                if let url = track.album.preferredArtworkURL {
                    metadataCache[track.id] = CachedTrackArtwork(
                        albumID: track.album.id,
                        albumName: track.album.name,
                        artistName: track.album.primaryArtist,
                        imageURL: url
                    )
                }
            }
            saveTrackMetadataCache(metadataCache)
        }

        var records: [ArtworkRecord] = []
        var seenAlbums = Set<String>()
        for item in orderedTargets {
            guard let cached = metadataCache[item.trackID],
                  !seenAlbums.contains(cached.albumID) else { continue }
            seenAlbums.insert(cached.albumID)
            records.append(ArtworkRecord(
                id: "hist-\(cached.albumID)",
                albumID: cached.albumID,
                albumName: cached.albumName.isEmpty ? item.fallbackAlbum : cached.albumName,
                artistName: cached.artistName.isEmpty ? item.fallbackArtist : cached.artistName,
                trackName: item.trackName,
                imageURL: cached.imageURL,
                localFilename: Self.filename(for: cached.albumID),
                source: .allTimeHistory,
                playCount: item.playCount,
                msPlayed: item.msPlayed
            ))
        }
        return records
    }

    private func cacheImages(
        for records: [ArtworkRecord],
        onProgress: @escaping @MainActor (String) -> Void
    ) async throws -> [ArtworkRecord] {
        let fm = FileManager.default
        let missing = records.filter { !fm.fileExists(atPath: SpotiSaverStorage.artworkFileURL(forFilename: $0.localFilename).path) }
        if missing.isEmpty {
            return records
        }

        onProgress("Caching \(missing.count) album covers…")
        var failedFilenames = Set<String>()

        try await withThrowingTaskGroup(of: (String, Bool).self) { group in
            var nextIndex = 0
            let maxConcurrent = 4

            func enqueueNext() {
                guard nextIndex < missing.count else { return }
                let record = missing[nextIndex]
                nextIndex += 1
                group.addTask {
                    guard let url = URL(string: record.imageURL) else { return (record.localFilename, false) }
                    do {
                        let (data, response) = try await URLSession.shared.data(from: url)
                        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                              !data.isEmpty else {
                            return (record.localFilename, false)
                        }
                        let dest = SpotiSaverStorage.artworkFileURL(forFilename: record.localFilename)
                        try data.write(to: dest, options: .atomic)
                        return (record.localFilename, true)
                    } catch {
                        return (record.localFilename, false)
                    }
                }
            }

            for _ in 0..<min(maxConcurrent, missing.count) { enqueueNext() }

            var completed = 0
            while let (filename, ok) = try await group.next() {
                completed += 1
                if !ok { failedFilenames.insert(filename) }
                if completed % 10 == 0 || completed == missing.count {
                    onProgress("Caching album covers (\(completed) of \(missing.count))…")
                }
                enqueueNext()
            }
        }

        return records.filter { !failedFilenames.contains($0.localFilename) }
    }

    private func pruneUnusedCacheFiles(keeping keepSet: Set<String>) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: SpotiSaverStorage.artworkCacheDirectory.path) else { return }
        for file in files where !keepSet.contains(file) {
            try? fm.removeItem(at: SpotiSaverStorage.artworkFileURL(forFilename: file))
        }
    }

    private func loadTrackMetadataCache() -> [String: CachedTrackArtwork] {
        guard let data = try? Data(contentsOf: SpotiSaverStorage.trackMetadataCacheURL),
              let decoded = try? JSONDecoder().decode([String: CachedTrackArtwork].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveTrackMetadataCache(_ cache: [String: CachedTrackArtwork]) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: SpotiSaverStorage.trackMetadataCacheURL, options: .atomic)
    }

    static func filename(for albumID: String) -> String {
        let digest = SHA256.hash(data: Data(albumID.utf8))
        let hex = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        return "\(hex).jpg"
    }

    static func cacheFootprintDescription() -> String {
        let fm = FileManager.default
        let dir = SpotiSaverStorage.artworkCacheDirectory
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return "Empty"
        }
        var totalBytes: Int64 = 0
        for url in files {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                totalBytes += Int64(size)
            }
        }
        if files.isEmpty { return "Empty" }
        let formatted = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
        return "\(files.count) covers (\(formatted))"
    }

    static func clearCache() {
        let fm = FileManager.default
        try? fm.removeItem(at: SpotiSaverStorage.artworkCacheDirectory)
        try? fm.removeItem(at: SpotiSaverStorage.manifestURL)
        try? fm.removeItem(at: SpotiSaverStorage.trackMetadataCacheURL)
        try? SpotiSaverStorage.ensureDirectoriesExist()
        SpotiSaverStorage.postDidUpdateNotification()
    }
}
