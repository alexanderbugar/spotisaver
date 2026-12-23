import Foundation

public enum MusicSourceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case topSongs = "top_songs"
    case allTimeHistory = "all_time_history"
    case savedAlbums = "saved_albums"
    case likedSongs = "liked_songs"
    case combined = "combined"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .topSongs: "Top Songs"
        case .allTimeHistory: "All-Time History"
        case .savedAlbums: "Saved Albums"
        case .likedSongs: "Liked Songs"
        case .combined: "Combined Mix"
        }
    }

    public var shortTitle: String {
        switch self {
        case .topSongs: "Top Songs"
        case .allTimeHistory: "All-Time"
        case .savedAlbums: "Albums"
        case .likedSongs: "Liked"
        case .combined: "Combined"
        }
    }

    public var detail: String {
        switch self {
        case .topSongs: "Artwork from your most played Spotify tracks."
        case .allTimeHistory: "True lifetime top albums and tracks from your Spotify history JSON files."
        case .savedAlbums: "Only albums saved in your Spotify library."
        case .likedSongs: "Unique album covers across your Liked Songs."
        case .combined: "Blend your imported history with live Spotify top tracks, albums, and liked songs."
        }
    }

    public var symbol: String {
        switch self {
        case .topSongs: "chart.bar.fill"
        case .allTimeHistory: "clock.arrow.trianglehead.counterclockwise.rotate.90"
        case .savedAlbums: "square.stack.fill"
        case .likedSongs: "heart.fill"
        case .combined: "sparkles.rectangle.stack.fill"
        }
    }
}

public enum SpotifyTimeRange: String, Codable, CaseIterable, Identifiable, Sendable {
    case shortTerm = "short_term"
    case mediumTerm = "medium_term"
    case longTerm = "long_term"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .shortTerm: "Last 4 Weeks"
        case .mediumTerm: "Last 6 Months"
        case .longTerm: "Past Year"
        }
    }
}

public enum HistoryRankingMetric: String, Codable, CaseIterable, Identifiable, Sendable {
    case listeningTime = "listening_time"
    case playCount = "play_count"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .listeningTime: "Listening Time"
        case .playCount: "Play Count"
        }
    }
}

public enum HistoryGrouping: String, Codable, CaseIterable, Identifiable, Sendable {
    case albums = "albums"
    case tracks = "tracks"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .albums: "Top Albums"
        case .tracks: "Top Songs"
        }
    }
}

public enum TileVisualStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case appleMusicSquircle = "squircle"
    case edgeToEdge = "edge_to_edge"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appleMusicSquircle: "Squircles"
        case .edgeToEdge: "Edge to Edge"
        }
    }

    public var detail: String {
        switch self {
        case .appleMusicSquircle: "Apple Music-inspired continuous rounded tiles with subtle depth."
        case .edgeToEdge: "Classic seamless wall of square album covers with no gaps."
        }
    }

    public var symbol: String {
        switch self {
        case .appleMusicSquircle: "square.grid.2x2.fill"
        case .edgeToEdge: "rectangle.split.3x3.fill"
        }
    }
}

public enum TileMotionStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case springFlip = "spring_flip"
    case springScale = "spring_scale"
    case crossfade = "crossfade"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .springFlip: "Spring Flip"
        case .springScale: "Spring Pop"
        case .crossfade: "Crossfade"
        }
    }

    public var detail: String {
        switch self {
        case .springFlip: "Physical 3D flip with spring settle and subtle lift."
        case .springScale: "Gentle spring scale and focus crossfade."
        case .crossfade: "Quiet dissolve with minimal movement."
        }
    }

    public var symbol: String {
        switch self {
        case .springFlip: "rectangle.2.swap"
        case .springScale: "sparkle"
        case .crossfade: "circle.lefthalf.filled"
        }
    }
}

public enum MosaicBackgroundStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case obsidian = "obsidian"
    case pureBlack = "pure_black"
    case warmCharcoal = "warm_charcoal"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .obsidian: "Obsidian"
        case .pureBlack: "Pure Black"
        case .warmCharcoal: "Studio Dark"
        }
    }
}

public enum BackgroundRefreshSchedule: String, Codable, CaseIterable, Identifiable, Sendable {
    case off = "off"
    case daily = "daily"
    case weekly = "weekly"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: "Off"
        case .daily: "Daily"
        case .weekly: "Weekly"
        }
    }

    public var intervalSeconds: Int? {
        switch self {
        case .off: nil
        case .daily: 86_400
        case .weekly: 604_800
        }
    }
}

public struct SpotiSaverConfig: Codable, Equatable, Sendable {
    public static let defaultRedirectPort: UInt16 = 43821
    public static let defaultRedirectURI = "http://127.0.0.1:\(defaultRedirectPort)/callback"

    // Source configuration
    public var sourceMode: MusicSourceMode = .topSongs
    public var topSongsTimeRange: SpotifyTimeRange = .mediumTerm
    public var includeTopSongsInMix: Bool = true
    public var includeHistoryInMix: Bool = true
    public var includeSavedAlbumsInMix: Bool = true
    public var includeLikedSongsInMix: Bool = false
    public var historyRanking: HistoryRankingMetric = .listeningTime
    public var historyGrouping: HistoryGrouping = .albums
    public var minimumPlaySeconds: Int = 30
    public var maxAlbums: Int = 120

    // Appearance & motion
    public var tileStyle: TileVisualStyle = .appleMusicSquircle
    public var rows: Int = 4
    public var tileGap: Double = 14
    public var cornerRadiusRatio: Double = 0.16
    public var motionStyle: TileMotionStyle = .springFlip
    public var swapInterval: Double = 4.2
    public var springEnergy: Double = 1.0
    public var backgroundStyle: MosaicBackgroundStyle = .obsidian
    public var showSubtleBorder: Bool = true

    // Spotify Personal app configuration (Client ID is public for PKCE; never store a secret here)
    public var spotifyClientID: String = ""
    public var backgroundRefresh: BackgroundRefreshSchedule = .off

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Self()
        sourceMode = try c.decodeIfPresent(MusicSourceMode.self, forKey: .sourceMode) ?? d.sourceMode
        topSongsTimeRange = try c.decodeIfPresent(SpotifyTimeRange.self, forKey: .topSongsTimeRange) ?? d.topSongsTimeRange
        includeTopSongsInMix = try c.decodeIfPresent(Bool.self, forKey: .includeTopSongsInMix) ?? d.includeTopSongsInMix
        includeHistoryInMix = try c.decodeIfPresent(Bool.self, forKey: .includeHistoryInMix) ?? d.includeHistoryInMix
        includeSavedAlbumsInMix = try c.decodeIfPresent(Bool.self, forKey: .includeSavedAlbumsInMix) ?? d.includeSavedAlbumsInMix
        includeLikedSongsInMix = try c.decodeIfPresent(Bool.self, forKey: .includeLikedSongsInMix) ?? d.includeLikedSongsInMix
        historyRanking = try c.decodeIfPresent(HistoryRankingMetric.self, forKey: .historyRanking) ?? d.historyRanking
        historyGrouping = try c.decodeIfPresent(HistoryGrouping.self, forKey: .historyGrouping) ?? d.historyGrouping
        minimumPlaySeconds = try c.decodeIfPresent(Int.self, forKey: .minimumPlaySeconds) ?? d.minimumPlaySeconds
        maxAlbums = try c.decodeIfPresent(Int.self, forKey: .maxAlbums) ?? d.maxAlbums
        tileStyle = try c.decodeIfPresent(TileVisualStyle.self, forKey: .tileStyle) ?? d.tileStyle
        rows = try c.decodeIfPresent(Int.self, forKey: .rows) ?? d.rows
        tileGap = try c.decodeIfPresent(Double.self, forKey: .tileGap) ?? d.tileGap
        cornerRadiusRatio = try c.decodeIfPresent(Double.self, forKey: .cornerRadiusRatio) ?? d.cornerRadiusRatio
        motionStyle = try c.decodeIfPresent(TileMotionStyle.self, forKey: .motionStyle) ?? d.motionStyle
        swapInterval = try c.decodeIfPresent(Double.self, forKey: .swapInterval) ?? d.swapInterval
        springEnergy = try c.decodeIfPresent(Double.self, forKey: .springEnergy) ?? d.springEnergy
        backgroundStyle = try c.decodeIfPresent(MosaicBackgroundStyle.self, forKey: .backgroundStyle) ?? d.backgroundStyle
        showSubtleBorder = try c.decodeIfPresent(Bool.self, forKey: .showSubtleBorder) ?? d.showSubtleBorder
        spotifyClientID = try c.decodeIfPresent(String.self, forKey: .spotifyClientID) ?? d.spotifyClientID
        backgroundRefresh = try c.decodeIfPresent(BackgroundRefreshSchedule.self, forKey: .backgroundRefresh) ?? d.backgroundRefresh
    }

    public func sanitized() -> Self {
        var copy = self
        copy.rows = min(max(rows, 2), 8)
        copy.tileGap = min(max(tileGap, 0), 32)
        copy.cornerRadiusRatio = min(max(cornerRadiusRatio, 0), 0.30)
        copy.swapInterval = min(max(swapInterval, 1.5), 15.0)
        copy.springEnergy = min(max(springEnergy, 0.5), 1.6)
        copy.maxAlbums = min(max(maxAlbums, 24), 300)
        copy.minimumPlaySeconds = min(max(minimumPlaySeconds, 0), 120)
        copy.spotifyClientID = spotifyClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy
    }

    public static func load() -> SpotiSaverConfig {
        guard let data = try? Data(contentsOf: SpotiSaverStorage.settingsURL),
              let decoded = try? JSONDecoder().decode(SpotiSaverConfig.self, from: data) else {
            return SpotiSaverConfig()
        }
        return decoded.sanitized()
    }

    public func save() throws {
        try SpotiSaverStorage.ensureDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self.sanitized())
        try data.write(to: SpotiSaverStorage.settingsURL, options: .atomic)
        SpotiSaverStorage.postDidUpdateNotification()
    }
}
