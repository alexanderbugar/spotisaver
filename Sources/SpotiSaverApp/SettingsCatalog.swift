import AppKit
import Foundation
import Observation
import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case appearance = "Appearance"
    case musicSource = "Music Source"
    case historyImport = "History Import"
    case spotify = "Spotify"
    case about = "About"

    static let primaryGroup: [Self] = [.overview, .appearance]
    static let libraryGroup: [Self] = [.musicSource, .historyImport, .spotify]
    static let informationGroup: [Self] = [.about]

    var id: Self { self }

    var symbol: String {
        switch self {
        case .overview: "sparkles.rectangle.stack.fill"
        case .appearance: "circle.lefthalf.filled.inverse"
        case .musicSource: "music.note.list"
        case .historyImport: "clock.arrow.trianglehead.counterclockwise.rotate.90"
        case .spotify: "dot.radiowaves.left.and.right"
        case .about: "info.circle"
        }
    }

    var sidebarTintColor: NSColor {
        switch self {
        case .overview: .systemBlue
        case .appearance: .systemCyan
        case .musicSource: .systemPink
        case .historyImport: .systemOrange
        case .spotify: NSColor(srgbRed: 0.114, green: 0.725, blue: 0.329, alpha: 1)
        case .about: .systemGray
        }
    }

    /// Center color of the regular 20×20 sidebar icon badge (identical ±3% gradient formula to Halbinsel).
    var sidebarBadgeHex: UInt32 {
        switch self {
        case .overview: 0x0A84FF
        case .appearance: 0x090909
        case .musicSource: 0xEB475F
        case .historyImport: 0xF78728
        case .spotify: 0x1DB954
        case .about: 0x949499
        }
    }

    var sidebarBadgeGradient: (top: NSColor, bottom: NSColor) {
        Self.badgeGradient(hex: sidebarBadgeHex)
    }

    static func badgeGradient(hex: UInt32) -> (top: NSColor, bottom: NSColor) {
        let channels = [CGFloat((hex >> 16) & 0xFF), CGFloat((hex >> 8) & 0xFF), CGFloat(hex & 0xFF)].map { $0 / 255 }
        func shifted(_ delta: CGFloat) -> NSColor {
            let c = channels.map { min(1, max(0, $0 + delta)) }
            return NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1)
        }
        return (shifted(0.03), shifted(-0.03))
    }

    var sidebarSymbolSize: CGFloat {
        switch self {
        case .overview: 11.8
        case .appearance: 14.0
        case .musicSource: 12.2
        case .historyImport: 12.2
        case .spotify: 12.0
        case .about: 12.5
        }
    }

    var sidebarSymbolWeight: Font.Weight {
        switch self {
        case .overview, .musicSource, .spotify: .medium
        default: .regular
        }
    }

    var groups: [SettingsSection] {
        switch self {
        case .overview: [
            .init("Screen Saver", [.installSaver, .openSystemSettings, .fullScreenPreview]),
            .init("Library", [.quickSync])
        ]
        case .appearance: [
            .init("Tile Style", [.tileStyle, .rows, .tileGap, .cornerRadius, .subtleBorder]),
            .init("Backdrop", [.backgroundStyle]),
            .init("Motion", [.motionStyle, .swapInterval, .springEnergy])
        ]
        case .musicSource: [
            .init("Active Source", [.sourceMode, .topSongsRange, .maxAlbums, .backgroundRefresh])
        ]
        case .historyImport: [
            .init("Extended Streaming History", [.importJSON, .historyGrouping, .historyRanking, .minimumPlaySeconds])
        ]
        case .spotify: [
            .init("Personal App", [.spotifyClientID, .redirectURI, .spotifySignIn])
        ]
        case .about: [
            .init("Storage", [.clearCache]),
            .init("Attribution & Privacy", [.privacyNote])
        ]
        }
    }

    static func search(_ query: String) -> [SettingsSearchResult] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [] }
        var results: [SettingsSearchResult] = []
        for page in allCases {
            for section in page.groups {
                for item in section.items {
                    let searchable = [item.title, item.detail, item.keywords, section.title, page.rawValue]
                    let matches = words.allSatisfy { word in
                        searchable.contains { $0.localizedStandardContains(String(word)) }
                    }
                    if matches {
                        results.append(SettingsSearchResult(page: page, sectionTitle: section.title, item: item))
                    }
                }
            }
        }
        return results
    }
}

struct SettingsSection: Identifiable {
    let title: String
    let items: [SettingItem]
    var id: String { title }
    init(_ title: String, _ items: [SettingItem]) {
        self.title = title
        self.items = items
    }
}

struct SettingsSearchResult: Identifiable, Hashable {
    let page: SettingsPage
    let sectionTitle: String
    let item: SettingItem
    var id: SettingItem { item }
}

enum SettingItem: Hashable {
    case installSaver, openSystemSettings, fullScreenPreview, quickSync
    case tileStyle, rows, tileGap, cornerRadius, subtleBorder, backgroundStyle, motionStyle, swapInterval, springEnergy
    case sourceMode, topSongsRange, maxAlbums, backgroundRefresh
    case importJSON, historyGrouping, historyRanking, minimumPlaySeconds
    case spotifyClientID, redirectURI, spotifySignIn
    case clearCache, privacyNote

    var title: String { copy.title }
    var detail: String { copy.detail }
    var keywords: String { copy.keywords }

    private var copy: (title: String, detail: String, keywords: String) {
        switch self {
        case .installSaver:
            ("Screen saver bundle", "Install or update SpotiSaver.saver in your Screen Savers folder.", "install saver update macos system settings")
        case .openSystemSettings:
            ("System Settings", "Choose SpotiSaver under Wallpaper and Screen Saver.", "wallpaper screen saver pane open")
        case .fullScreenPreview:
            ("Full-screen preview", "Test motion and layout across your display before locking.", "preview test fullscreen")
        case .quickSync:
            ("Sync album covers", "Fetch artwork for your active source and refresh the local cache.", "sync refresh fetch spotify covers")
        case .tileStyle:
            ("Tile shape", "Choose Apple Music-style squircles or classic edge-to-edge covers.", "squircle box square apple music edge to edge")
        case .rows:
            ("Rows", "Number of album rows across the height of the screen.", "grid rows size count")
        case .tileGap:
            ("Tile spacing", "Space between rounded album tiles.", "gap margin padding spacing")
        case .cornerRadius:
            ("Corner curvature", "Continuous squircle roundness for each cover.", "corner radius roundness squircle")
        case .subtleBorder:
            ("Edge highlight", "Trace each squircle with a delicate translucent rim.", "border rim outline highlight")
        case .backgroundStyle:
            ("Canvas backdrop", "Background tone behind rounded tiles.", "background black obsidian dark studio")
        case .motionStyle:
            ("Transition style", "How album covers swap in the mosaic.", "animation flip spring pop crossfade motion")
        case .swapInterval:
            ("Swap interval", "Seconds between tile transitions.", "delay speed timer interval seconds")
        case .springEnergy:
            ("Spring tempo", "Adjust how briskly tiles turn and settle.", "spring physics speed stiffness damping")
        case .sourceMode:
            ("Artwork source", "Choose Top Songs, All-Time History, Saved Albums, Liked Songs, or a combined mix.", "source top songs all time albums liked mix")
        case .topSongsRange:
            ("Top Songs window", "Rolling Spotify listening period for Top Songs.", "4 weeks 6 months year short medium long term")
        case .maxAlbums:
            ("Album limit", "Maximum unique covers to keep in the mosaic cache.", "limit cap count quota max")
        case .backgroundRefresh:
            ("Background refresh", "Runs briefly via launchd and exits immediately, using no memory between syncs.", "background refresh schedule auto sync daily weekly launchd idle")
        case .importJSON:
            ("Import history files", "Load Streaming_History_Audio_*.json files from Spotify Privacy Settings.", "json import stats.fm extended streaming history lifetime")
        case .historyGrouping:
            ("Group history by", "Rank your all-time history by Top Albums or Top Songs.", "albums songs tracks grouping")
        case .historyRanking:
            ("Rank history by", "Order all-time favorites by total listening time or play count.", "listening time hours play count plays")
        case .minimumPlaySeconds:
            ("Ignore skips under", "Minimum playback duration counted as a listen during import.", "skip threshold seconds filter")
        case .spotifyClientID:
            ("Spotify Client ID", "Your Personal app Client ID from the Spotify Developer Dashboard.", "client id api token oauth pkce dashboard")
        case .redirectURI:
            ("Redirect URI", "Add this exact loopback URI in your Spotify app settings.", "redirect url callback 127.0.0.1 loopback")
        case .spotifySignIn:
            ("Spotify account", "Sign in with OAuth PKCE to read your top songs and library.", "login sign in oauth account disconnect")
        case .clearCache:
            ("Artwork cache", "Remove locally cached cover images from this Mac.", "cache storage clear reset disk")
        case .privacyNote:
            ("Privacy & attribution", "Local-first storage and Spotify API usage details.", "privacy spotify logo attribution terms")
        }
    }
}

@MainActor
@Observable
final class SettingsNavigation {
    var page: SettingsPage? = .overview {
        didSet {
            guard !traversingHistory, let page else { return }
            if destinations[historyIndex] != page { push(page) }
        }
    }
    var query = ""
    var highlightedItem: SettingItem?
    var highlightToken = 0

    private var destinations: [SettingsPage] = [.overview]
    private(set) var historyIndex = 0
    @ObservationIgnored private var traversingHistory = false

    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex < destinations.count - 1 }

    private func push(_ entry: SettingsPage) {
        destinations.removeSubrange((historyIndex + 1)..<destinations.count)
        destinations.append(entry)
        historyIndex = destinations.count - 1
    }

    func goBack() {
        guard canGoBack else { return }
        traversingHistory = true
        historyIndex -= 1
        page = destinations[historyIndex]
        query = ""
        highlightedItem = nil
        traversingHistory = false
    }

    func goForward() {
        guard canGoForward else { return }
        traversingHistory = true
        historyIndex += 1
        page = destinations[historyIndex]
        query = ""
        highlightedItem = nil
        traversingHistory = false
    }

    func selectSidebarPage(_ entry: SettingsPage) {
        query = ""
        highlightedItem = nil
        if page != entry {
            page = entry
        }
    }

    func openSearchResult(_ result: SettingsSearchResult) {
        query = ""
        page = result.page
        highlightedItem = result.item
        highlightToken &+= 1
    }
}
