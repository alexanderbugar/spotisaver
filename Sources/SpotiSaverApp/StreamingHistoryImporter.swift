import Foundation
import SpotiSaverCore

enum HistoryImportError: LocalizedError {
    case noJSONFilesFound
    case basicHistoryDetected(Int)
    case noSpotifyTracksFound

    var errorDescription: String? {
        switch self {
        case .noJSONFilesFound:
            return "Couldn’t find any Spotify streaming history JSON files in your selection."
        case .basicHistoryDetected(let count):
            return "Found \(count) entries in Spotify’s basic Account Data format, which doesn’t include track IDs. Request “Extended streaming history” from Spotify Privacy Settings for exact album artwork matching."
        case .noSpotifyTracksFound:
            return "Couldn’t find any qualifying Spotify music streams in those files. Check the minimum play duration or select your Streaming_History_Audio_*.json files."
        }
    }
}

/// Parses Spotify Extended Streaming History JSON files completely on-device.
enum StreamingHistoryImporter {
    private struct ExtendedStreamEntry: Decodable {
        let ts: String?
        let msPlayed: Int64?
        let trackName: String?
        let artistName: String?
        let albumName: String?
        let spotifyTrackURI: String?

        enum CodingKeys: String, CodingKey {
            case ts
            case msPlayed = "ms_played"
            case trackName = "master_metadata_track_name"
            case artistName = "master_metadata_album_artist_name"
            case albumName = "master_metadata_album_album_name"
            case spotifyTrackURI = "spotify_track_uri"
        }
    }

    private struct BasicStreamEntry: Decodable {
        let endTime: String?
        let artistName: String?
        let trackName: String?
        let msPlayed: Int64?
    }

    static func importFiles(at urls: [URL], minimumPlaySeconds: Int, persist: Bool = true) async throws -> HistoryIndex {
        let jsonFiles = expandJSONFiles(from: urls)
        guard !jsonFiles.isEmpty else { throw HistoryImportError.noJSONFilesFound }

        let minMS = Int64(max(0, minimumPlaySeconds)) * 1000

        return try await Task.detached(priority: .userInitiated) {
            var totalParsed = 0
            var qualifying = 0
            var basicCount = 0
            var earliest: String?
            var latest: String?

            struct TrackAccum {
                var trackName: String
                var artistName: String
                var albumName: String
                var playCount: Int
                var msPlayed: Int64
            }

            struct AlbumAccum {
                var albumName: String
                var artistName: String
                var playCount: Int
                var msPlayed: Int64
                var topTrackID: String
                var topTrackMS: Int64
            }

            var tracksByID: [String: TrackAccum] = [:]
            var albumsByKey: [String: AlbumAccum] = [:]
            let decoder = JSONDecoder()

            for fileURL in jsonFiles {
                guard let data = try? Data(contentsOf: fileURL) else { continue }
                if let entries = try? decoder.decode([ExtendedStreamEntry].self, from: data),
                   entries.contains(where: { $0.spotifyTrackURI != nil || $0.msPlayed != nil }) {
                    totalParsed += entries.count
                    for item in entries {
                        guard let uri = item.spotifyTrackURI,
                              uri.hasPrefix("spotify:track:"),
                              let ms = item.msPlayed, ms >= minMS else { continue }

                        let trackID = String(uri.dropFirst("spotify:track:".count))
                        guard !trackID.isEmpty else { continue }

                        qualifying += 1
                        if let ts = item.ts {
                            if earliest == nil || ts < earliest! { earliest = ts }
                            if latest == nil || ts > latest! { latest = ts }
                        }

                        let tName = item.trackName ?? "Unknown Track"
                        let aName = item.artistName ?? "Unknown Artist"
                        let albName = item.albumName ?? tName

                        if var existing = tracksByID[trackID] {
                            existing.playCount += 1
                            existing.msPlayed += ms
                            tracksByID[trackID] = existing
                        } else {
                            tracksByID[trackID] = TrackAccum(
                                trackName: tName,
                                artistName: aName,
                                albumName: albName,
                                playCount: 1,
                                msPlayed: ms
                            )
                        }

                        let albumKey = "\(albName.lowercased())||\(aName.lowercased())"
                        if var album = albumsByKey[albumKey] {
                            album.playCount += 1
                            album.msPlayed += ms
                            let trackMS = tracksByID[trackID]?.msPlayed ?? ms
                            if trackMS > album.topTrackMS {
                                album.topTrackMS = trackMS
                                album.topTrackID = trackID
                            }
                            albumsByKey[albumKey] = album
                        } else {
                            albumsByKey[albumKey] = AlbumAccum(
                                albumName: albName,
                                artistName: aName,
                                playCount: 1,
                                msPlayed: ms,
                                topTrackID: trackID,
                                topTrackMS: ms
                            )
                        }
                    }
                } else if let basic = try? decoder.decode([BasicStreamEntry].self, from: data),
                          basic.contains(where: { $0.trackName != nil && $0.msPlayed != nil }) {
                    basicCount += basic.count
                }
            }

            if qualifying == 0 {
                if basicCount > 0 {
                    throw HistoryImportError.basicHistoryDetected(basicCount)
                }
                throw HistoryImportError.noSpotifyTracksFound
            }

            // Keep top 500 tracks and top 500 albums locally so re-ranking/slicing stays instant and light.
            let topTracks = tracksByID
                .map { id, acc in
                    HistoryIndex.Entry(
                        trackID: id,
                        trackName: acc.trackName,
                        artistName: acc.artistName,
                        albumName: acc.albumName,
                        playCount: acc.playCount,
                        msPlayed: acc.msPlayed
                    )
                }
                .sorted { $0.msPlayed > $1.msPlayed }
                .prefix(500)

            let topAlbums = albumsByKey
                .map { key, acc in
                    HistoryIndex.AlbumGroup(
                        key: key,
                        albumName: acc.albumName,
                        artistName: acc.artistName,
                        representativeTrackID: acc.topTrackID,
                        playCount: acc.playCount,
                        msPlayed: acc.msPlayed
                    )
                }
                .sorted { $0.msPlayed > $1.msPlayed }
                .prefix(500)

            let index = HistoryIndex(
                importedAt: Date(),
                fileCount: jsonFiles.count,
                totalStreamsParsed: totalParsed,
                qualifyingStreams: qualifying,
                earliestTimestamp: earliest,
                latestTimestamp: latest,
                topTracks: Array(topTracks),
                topAlbums: Array(topAlbums)
            )
            if persist {
                try index.save()
            }
            return index
        }.value
    }

    private static func expandJSONFiles(from urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var results: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: nil) {
                    for case let fileURL as URL in enumerator {
                        if fileURL.pathExtension.lowercased() == "json" {
                            results.append(fileURL)
                        }
                    }
                }
            } else if url.pathExtension.lowercased() == "json" {
                results.append(url)
            }
        }
        return results
    }
}
