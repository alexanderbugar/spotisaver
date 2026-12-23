import Foundation

public struct ArtworkRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let albumID: String
    public let albumName: String
    public let artistName: String
    public let trackName: String?
    public let imageURL: String
    public let localFilename: String
    public let source: MusicSourceMode
    public let playCount: Int?
    public let msPlayed: Int64?

    public init(
        id: String,
        albumID: String,
        albumName: String,
        artistName: String,
        trackName: String? = nil,
        imageURL: String,
        localFilename: String,
        source: MusicSourceMode,
        playCount: Int? = nil,
        msPlayed: Int64? = nil
    ) {
        self.id = id
        self.albumID = albumID
        self.albumName = albumName
        self.artistName = artistName
        self.trackName = trackName
        self.imageURL = imageURL
        self.localFilename = localFilename
        self.source = source
        self.playCount = playCount
        self.msPlayed = msPlayed
    }
}

public struct ArtworkManifest: Codable, Equatable, Sendable {
    public var updatedAt: Date
    public var sourceDescription: String
    public var items: [ArtworkRecord]

    public init(updatedAt: Date = Date(), sourceDescription: String = "", items: [ArtworkRecord] = []) {
        self.updatedAt = updatedAt
        self.sourceDescription = sourceDescription
        self.items = items
    }

    public static func load() -> ArtworkManifest {
        guard let data = try? Data(contentsOf: SpotiSaverStorage.manifestURL) else {
            return ArtworkManifest()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ArtworkManifest.self, from: data)) ?? ArtworkManifest()
    }

    public func save() throws {
        try SpotiSaverStorage.ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        try data.write(to: SpotiSaverStorage.manifestURL, options: .atomic)
        SpotiSaverStorage.postDidUpdateNotification()
    }
}

/// Persisted on-device aggregation of imported Spotify Extended Streaming History files.
public struct HistoryIndex: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var id: String { trackID }
        public let trackID: String
        public let trackName: String
        public let artistName: String
        public let albumName: String
        public var playCount: Int
        public var msPlayed: Int64

        public init(trackID: String, trackName: String, artistName: String, albumName: String, playCount: Int, msPlayed: Int64) {
            self.trackID = trackID
            self.trackName = trackName
            self.artistName = artistName
            self.albumName = albumName
            self.playCount = playCount
            self.msPlayed = msPlayed
        }
    }

    public struct AlbumGroup: Codable, Equatable, Identifiable, Sendable {
        public var id: String { key }
        public let key: String
        public let albumName: String
        public let artistName: String
        public let representativeTrackID: String
        public var playCount: Int
        public var msPlayed: Int64

        public init(key: String, albumName: String, artistName: String, representativeTrackID: String, playCount: Int, msPlayed: Int64) {
            self.key = key
            self.albumName = albumName
            self.artistName = artistName
            self.representativeTrackID = representativeTrackID
            self.playCount = playCount
            self.msPlayed = msPlayed
        }
    }

    public var importedAt: Date
    public var fileCount: Int
    public var totalStreamsParsed: Int
    public var qualifyingStreams: Int
    public var earliestTimestamp: String?
    public var latestTimestamp: String?
    public var topTracks: [Entry]
    public var topAlbums: [AlbumGroup]

    public init(
        importedAt: Date = Date(),
        fileCount: Int = 0,
        totalStreamsParsed: Int = 0,
        qualifyingStreams: Int = 0,
        earliestTimestamp: String? = nil,
        latestTimestamp: String? = nil,
        topTracks: [Entry] = [],
        topAlbums: [AlbumGroup] = []
    ) {
        self.importedAt = importedAt
        self.fileCount = fileCount
        self.totalStreamsParsed = totalStreamsParsed
        self.qualifyingStreams = qualifyingStreams
        self.earliestTimestamp = earliestTimestamp
        self.latestTimestamp = latestTimestamp
        self.topTracks = topTracks
        self.topAlbums = topAlbums
    }

    public static func load() -> HistoryIndex? {
        guard let data = try? Data(contentsOf: SpotiSaverStorage.historyIndexURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(HistoryIndex.self, from: data)
    }

    public func save() throws {
        try SpotiSaverStorage.ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        try data.write(to: SpotiSaverStorage.historyIndexURL, options: .atomic)
    }
}
