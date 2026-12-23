import Foundation
import Testing
@testable import SpotiSaverApp
@testable import SpotiSaverCore

@Suite("SpotiSaver Core Tests")
struct SpotiSaverTests {
    @Test("Analytic spring starts at 0 and settles smoothly near 1")
    func springResponseSettles() {
        let start = SpringResponse.tileFlip.unitStep(at: 0)
        #expect(abs(start.position) < 1e-6)
        #expect(abs(start.velocity) < 1e-6)

        let mid = SpringResponse.tileFlip.unitStep(at: 0.25)
        #expect(mid.position > 0.2 && mid.position < 1.2)

        let settled = SpringResponse.tileFlip.unitStep(at: 2.0)
        #expect(abs(settled.position - 1.0) < 0.002)
        #expect(SpringResponse.tileFlip.isSettled(at: 2.0, sample: settled))
    }

    @Test("Critically damped spring has zero overshoot")
    func criticalSpringNoOvershoot() {
        for step in 0...100 {
            let t = Double(step) * 0.02
            let sample = SpringResponse.tileSettle.unitStep(at: t)
            #expect(sample.position <= 1.0001)
            #expect(sample.position >= -0.0001)
        }
    }

    @Test("Config sanitizes out-of-range values cleanly")
    func configSanitization() {
        var config = SpotiSaverConfig()
        config.rows = 99
        config.swapInterval = 0.1
        config.maxAlbums = 1000
        config.spotifyClientID = "  abc123  \n"
        let clean = config.sanitized()
        #expect(clean.rows == 8)
        #expect(clean.swapInterval == 1.5)
        #expect(clean.maxAlbums == 300)
        #expect(clean.spotifyClientID == "abc123")
    }

    @Test("Extended Streaming History importer aggregates tracks and albums accurately")
    func streamingHistoryImport() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appending(path: "spotisaver-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let sampleJSON = """
        [
          {
            "ts": "2024-01-10T10:00:00Z",
            "ms_played": 210000,
            "master_metadata_track_name": "Nights",
            "master_metadata_album_artist_name": "Frank Ocean",
            "master_metadata_album_album_name": "Blonde",
            "spotify_track_uri": "spotify:track:7eqoqGkKwgOaWNNHx90uEZ"
          },
          {
            "ts": "2024-02-15T12:00:00Z",
            "ms_played": 180000,
            "master_metadata_track_name": "Self Control",
            "master_metadata_album_artist_name": "Frank Ocean",
            "master_metadata_album_album_name": "Blonde",
            "spotify_track_uri": "spotify:track:5GUYJTQap5F3RDQiCOJhrS"
          },
          {
            "ts": "2024-03-01T14:00:00Z",
            "ms_played": 5000,
            "master_metadata_track_name": "Skipped Track",
            "master_metadata_album_artist_name": "Artist",
            "master_metadata_album_album_name": "Album",
            "spotify_track_uri": "spotify:track:skipped123"
          }
        ]
        """
        let jsonURL = tmpDir.appending(path: "Streaming_History_Audio_2024.json")
        try sampleJSON.write(to: jsonURL, atomically: true, encoding: .utf8)

        let index = try await StreamingHistoryImporter.importFiles(at: [jsonURL], minimumPlaySeconds: 30, persist: false)
        #expect(index.totalStreamsParsed == 3)
        #expect(index.qualifyingStreams == 2)
        #expect(index.topAlbums.count == 1)
        #expect(index.topAlbums.first?.albumName == "Blonde")
        #expect(index.topAlbums.first?.msPlayed == 390000)
        #expect(index.topTracks.count == 2)
    }

    @Test("Settings search finds redirect URI and squircle controls")
    func settingsSearch() {
        let redirectResults = SettingsPage.search("127.0.0.1")
        #expect(redirectResults.contains(where: { $0.item == .redirectURI && $0.page == .spotify }))

        let squircleResults = SettingsPage.search("squircle")
        #expect(squircleResults.contains(where: { $0.item == .tileStyle && $0.page == .appearance }))
    }

    @Test("PKCE loopback listener waits until ready and returns non-zero port")
    @MainActor
    func loopbackListenerBindsNonZeroPort() async throws {
        let auth = SpotifyPKCEAuth()
        let (listener, port) = try await auth.startLoopbackListener(preferredPort: SpotiSaverConfig.defaultRedirectPort)
        defer { listener.cancel() }
        #expect(port > 0)
    }
}
