import Foundation
import UIKit

/// Альбом или плейлист YouTube Music, добавленный в медиатеку.
/// Состав треков хранится на устройстве, поэтому страница открывается и без интернета.
struct SavedCollection: Identifiable, Codable, Equatable {
    let id: String                 // browseId страницы
    var kind: MusicItemKind        // .album или .playlist
    var title: String
    var artist: String
    var artistBrowseId: String?
    var subtitle: String
    var coverURLString: String?
    var localCoverPath: String?    // относительный путь внутри Documents
    var tracks: [PlaylistTrack]
    var savedAt: Date

    var coverURL: URL? {
        coverURLString.flatMap { URL(string: $0) }
    }

    var localCoverURL: URL? {
        guard let path = localCoverPath else { return nil }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var artworkKey: ArtworkKey {
        ArtworkKey(id: id, title: title, localCoverURL: localCoverURL, youTubeID: nil, remoteURL: coverURL)
    }

    /// Элемент каталога для открытия страницы
    var musicItem: MusicItem {
        MusicItem(
            kind: kind,
            id: id,
            title: title,
            subtitle: subtitle,
            artist: artist,
            thumbnailURL: coverURL,
            duration: 0
        )
    }

    /// Треки в виде загружаемых роликов; у альбомов обложкой служит обложка альбома
    var youTubeTracks: [YouTubeTrack] {
        let cover = kind == .album ? coverURLString : nil
        return tracks.map { track in
            YouTubeTrack(
                id: track.id,
                title: track.title,
                uploader: track.artist,
                duration: Int(track.duration ?? 0),
                thumbnailUrl: cover ?? "https://img.youtube.com/vi/\(track.id)/hqdefault.jpg"
            )
        }
    }
}

/// Сохранённые альбомы и плейлисты YouTube Music
final class SavedAlbumsManager: ObservableObject {
    static let shared = SavedAlbumsManager()

    @Published private(set) var collections: [SavedCollection] = []

    private let fileName = "SavedAlbums.json"

    private init() {
        load()
    }

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName)
    }

    func isSaved(_ id: String) -> Bool {
        collections.contains { $0.id == id }
    }

    func collection(id: String) -> SavedCollection? {
        collections.first { $0.id == id }
    }

    /// Добавляет страницу в медиатеку (или обновляет уже сохранённую)
    func save(page: MusicPage, fallback: MusicItem?) {
        let title = page.title.isEmpty ? (fallback?.title ?? "Без названия") : page.title
        let artist = page.artist.isEmpty ? (fallback?.artist ?? "") : page.artist
        let cover = page.coverURL ?? fallback?.thumbnailURL
        let tracks = page.tracks.map { track in
            PlaylistTrack(
                id: track.id,
                title: track.title,
                artist: track.uploader,
                sourceName: "YouTube Music",
                localRelativePath: nil,
                remoteURLString: nil,
                googleFileId: nil,
                localCoverPath: nil,
                duration: track.duration > 0 ? Double(track.duration) : nil
            )
        }
        guard !tracks.isEmpty else { return }

        let existing = collection(id: page.browseId)
        let item = SavedCollection(
            id: page.browseId,
            kind: page.kind == .playlist ? .playlist : .album,
            title: title,
            artist: artist,
            artistBrowseId: page.artistBrowseId,
            subtitle: page.subtitle,
            coverURLString: cover?.absoluteString,
            localCoverPath: existing?.localCoverPath,
            tracks: tracks,
            savedAt: existing?.savedAt ?? Date()
        )

        if let index = collections.firstIndex(where: { $0.id == item.id }) {
            collections[index] = item
        } else {
            collections.insert(item, at: 0)
        }
        persist()
        cacheCover(for: item)
    }

    func remove(id: String) {
        guard let item = collection(id: id) else { return }
        if let url = item.localCoverURL {
            try? FileManager.default.removeItem(at: url)
        }
        collections.removeAll { $0.id == id }
        persist()
    }

    // MARK: - Хранение

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SavedCollection].self, from: data) else {
            collections = []
            return
        }
        collections = decoded.sorted { $0.savedAt > $1.savedAt }
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(collections)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            print("SavedAlbums: не удалось сохранить: \(error)")
        }
    }

    /// Сохраняет обложку на устройство, чтобы альбом выглядел как надо и без сети
    private func cacheCover(for item: SavedCollection) {
        guard item.localCoverURL == nil, let remote = item.coverURL else { return }
        let id = item.id
        Task { [weak self] in
            guard let image = await ArtworkLoader.remoteImage(at: remote),
                  let data = image.jpegData(compressionQuality: 0.88) else { return }

            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let folder = docs.appendingPathComponent("AlbumCovers", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

            let safe = String(id.map { $0.isLetter || $0.isNumber ? $0 : "_" })
            let relative = "AlbumCovers/\(safe).jpg"
            do {
                try data.write(to: docs.appendingPathComponent(relative), options: .atomic)
            } catch {
                return
            }

            await MainActor.run {
                guard let self = self,
                      let index = self.collections.firstIndex(where: { $0.id == id }) else { return }
                self.collections[index].localCoverPath = relative
                self.persist()
            }
        }
    }
}
