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
    /// Альбом или плейлист Apple Music: id в каталоге, обложка-шаблон и песни (звук ищется на YouTube при игре)
    var appleID: String? = nil
    var appleArtworkTemplate: String? = nil
    var appleSongs: [AppleSong]? = nil
    var appleYear: Int? = nil
    var appleIsSingle: Bool? = nil

    var isApple: Bool { appleID != nil }

    var appleAlbumItem: AppleAlbumItem? {
        guard let appleID = appleID, kind == .album else { return nil }
        return AppleAlbumItem(id: appleID, title: title, artist: artist, artworkTemplate: appleArtworkTemplate,
                              year: appleYear, isSingle: appleIsSingle ?? false)
    }

    var applePlaylistItem: ApplePlaylistItem? {
        guard let appleID = appleID, kind == .playlist else { return nil }
        return ApplePlaylistItem(id: appleID, name: title, curator: artist, artworkTemplate: appleArtworkTemplate)
    }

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
    /// Файла нет или он не прочитался (см. `PlaylistManager.isUnread`)
    private(set) var isUnread = false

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
        cacheCovers(for: [item])
    }

    // MARK: - Apple Music

    static func appleAlbumKey(_ id: String) -> String { "am-album:" + id }
    static func applePlaylistKey(_ id: String) -> String { "am-playlist:" + id }

    /// Добавить альбом Apple Music в медиатеку
    func saveApple(album detail: AppleAlbumDetail) {
        let item = detail.item
        var subtitle: [String] = []
        if let year = item.year { subtitle.append(String(year)) }
        subtitle.append(item.isSingle ? "Сингл" : "Альбом")
        saveApple(
            key: Self.appleAlbumKey(item.id), kind: .album, appleID: item.id,
            title: item.title, artist: item.artist, subtitle: subtitle.joined(separator: " · "),
            artworkTemplate: item.artworkTemplate, cover: item.artworkURL(size: 600),
            songs: detail.songs, year: item.year, isSingle: item.isSingle
        )
    }

    /// Добавить плейлист Apple Music в медиатеку
    func saveApple(playlist detail: ApplePlaylistDetail) {
        let item = detail.item
        saveApple(
            key: Self.applePlaylistKey(item.id), kind: .playlist, appleID: item.id,
            title: item.name, artist: item.curator, subtitle: "Плейлист · \(Formatters.tracks(detail.songs.count))",
            artworkTemplate: item.artworkTemplate, cover: item.artworkURL(size: 600),
            songs: detail.songs, year: nil, isSingle: nil
        )
    }

    private func saveApple(key: String, kind: MusicItemKind, appleID: String, title: String, artist: String, subtitle: String,
                           artworkTemplate: String?, cover: URL?, songs: [AppleSong], year: Int?, isSingle: Bool?) {
        guard !songs.isEmpty else { return }
        let existing = collection(id: key)
        let item = SavedCollection(
            id: key,
            kind: kind,
            title: title,
            artist: artist,
            artistBrowseId: nil,
            subtitle: subtitle,
            coverURLString: cover?.absoluteString,
            localCoverPath: existing?.localCoverPath,
            tracks: [],
            savedAt: existing?.savedAt ?? Date(),
            appleID: appleID,
            appleArtworkTemplate: artworkTemplate,
            appleSongs: songs,
            appleYear: year,
            appleIsSingle: isSingle
        )
        if let index = collections.firstIndex(where: { $0.id == key }) {
            collections[index] = item
        } else {
            collections.insert(item, at: 0)
        }
        persist()
        cacheCovers(for: [item])
    }

    func remove(id: String) {
        guard let item = collection(id: id) else { return }
        Self.removeCover(of: item)
        collections.removeAll { $0.id == id }
        persist()
    }

    /// Альбомы, собранные со всех устройств
    func replace(with next: [SavedCollection]) {
        let (old, new) = (Set(collections.map { $0.id }), Set(next.map { $0.id }))
        collections.filter { !new.contains($0.id) }.forEach(Self.removeCover)
        collections = next
        persist()
        cacheCovers(for: next.filter { !old.contains($0.id) })
    }

    private static func removeCover(of item: SavedCollection) {
        if let url = item.localCoverURL { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: - Хранение

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SavedCollection].self, from: data) else {
            collections = []
            isUnread = true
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

    /// Сохраняет обложки на устройство, чтобы альбомы выглядели как надо и без сети
    private func cacheCovers(for items: [SavedCollection]) {
        let missing = items.filter { $0.localCoverURL == nil && $0.coverURL != nil }
        guard !missing.isEmpty else { return }
        Task { [weak self] in
            for item in missing { await self?.cacheCover(for: item) }
        }
    }

    private func cacheCover(for item: SavedCollection) async {
        guard let remote = item.coverURL, let image = await ArtworkLoader.remoteImage(at: remote),
              let data = image.jpegData(compressionQuality: 0.88) else { return }

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = docs.appendingPathComponent("AlbumCovers", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let safe = String(item.id.map { $0.isLetter || $0.isNumber ? $0 : "_" })
        let relative = "AlbumCovers/\(safe).jpg"
        guard (try? data.write(to: docs.appendingPathComponent(relative), options: .atomic)) != nil else { return }

        await MainActor.run {
            guard let index = self.collections.firstIndex(where: { $0.id == item.id }) else { return }
            self.collections[index].localCoverPath = relative
            self.persist()
        }
    }
}
