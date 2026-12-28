import Foundation
import UIKit

/// Модель трека внутри плейлиста
struct PlaylistTrack: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let artist: String
    let sourceName: String
    let localRelativePath: String? // Если трек скачан локально
    let remoteURLString: String?   // Если есть прямая онлайн-ссылка
    let googleFileId: String?      // ID файла в Google Drive
    var localCoverPath: String? = nil // Путь к локальной обложке
    var duration: Double? = nil
    var addedAt: Date? = nil // Когда добавили в плейлист (у старых записей даты нет)
    
    var localURL: URL? {
        guard let relativePath = localRelativePath else { return nil }
        // Песня из «Музыки» на iPhone: это ссылка системы, а не файл в Documents
        if relativePath.hasPrefix("ipod-library://") || relativePath.hasPrefix("file://") { return URL(string: relativePath) }
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsDirectory.appendingPathComponent(relativePath)
    }
    
    var localCoverURL: URL? {
        guard let coverPath = localCoverPath else { return nil }
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsDirectory.appendingPathComponent(coverPath)
    }
    
    var remoteURL: URL? {
        guard let urlString = remoteURLString else { return nil }
        return URL(string: urlString)
    }
    
    static func == (lhs: PlaylistTrack, rhs: PlaylistTrack) -> Bool {
        return lhs.id == rhs.id
    }
}

/// Модель плейлиста
struct Playlist: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var tracks: [PlaylistTrack]
    let createdAt: Date
    var coverPath: String? = nil // Путь к обложке плейлиста
    
    var coverURL: URL? {
        guard let coverPath = coverPath else { return nil }
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsDirectory.appendingPathComponent(coverPath)
    }
    
    static func == (lhs: Playlist, rhs: Playlist) -> Bool {
        return lhs.id == rhs.id
    }
}

/// Менеджер управления плейлистами пользователя
class PlaylistManager: ObservableObject {
    static let shared = PlaylistManager()
    static let favoritesUUID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    
    @Published var playlists: [Playlist] = []
    /// Файла нет или он не прочитался. Песни вернёт аккаунт: пустой список он не примет за «всё удалили»
    private(set) var isUnread = false
    
    private let playlistsFileName = "Playlists.json"
    
    private init() {
        loadPlaylists()
        ensureFavoritesPlaylistExists()
    }
    
    private var playlistsURL: URL {
        let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documentsURL.appendingPathComponent(playlistsFileName)
    }
    
    /// Загрузка плейлистов из локального JSON-файла
    func loadPlaylists() {
        guard FileManager.default.fileExists(atPath: playlistsURL.path) else {
            self.playlists = []
            isUnread = true
            return
        }
        
        do {
            let data = try Data(contentsOf: playlistsURL)
            self.playlists = try JSONDecoder().decode([Playlist].self, from: data)
        } catch {
            print("Ошибка загрузки базы данных плейлистов: \(error)")
            self.playlists = []
            isUnread = true
        }
    }
    
    /// Сохранение плейлистов в JSON-файл
    func savePlaylists() {
        do {
            let data = try JSONEncoder().encode(playlists)
            try data.write(to: playlistsURL, options: .atomic)
        } catch {
            print("Ошибка сохранения базы данных плейлистов: \(error)")
        }
    }
    
    /// Списки, собранные со всех устройств. ♥ поставили не здесь: ни сообщений, ни скачивания
    func replace(with next: [Playlist]) {
        playlists = next
        ensureFavoritesPlaylistExists()
        savePlaylists()
    }

    /// Создание нового плейлиста; возвращает его id
    @discardableResult
    func createPlaylist(name: String) -> UUID? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let newPlaylist = Playlist(
            id: UUID(),
            name: name,
            tracks: [],
            createdAt: Date()
        )
        playlists.append(newPlaylist)
        savePlaylists()
        return newPlaylist.id
    }
    
    /// Установка кастомного фото/обложки для плейлиста
    func setCoverImage(_ image: UIImage, for playlistId: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        
        let fileManager = FileManager.default
        let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentsURL.appendingPathComponent("PlaylistCovers", isDirectory: true)
        
        try? fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
        
        let filename = "playlist_cover_\(playlistId.uuidString).jpg"
        let fileURL = folderURL.appendingPathComponent(filename)
        let relativePath = "PlaylistCovers/\(filename)"
        
        if let data = image.jpegData(compressionQuality: 0.85) {
            try? data.write(to: fileURL)
            playlists[index].coverPath = relativePath
            savePlaylists()
        }
    }
    
    /// Переименование плейлиста
    func renamePlaylist(id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].name = trimmed
        savePlaylists()
    }

    /// Удаление плейлиста
    func deletePlaylist(id: UUID) {
        guard id != PlaylistManager.favoritesUUID else { return } // Нельзя удалить Избранное
        playlists.removeAll { $0.id == id }
        savePlaylists()
    }
    
    /// Добавление трека в плейлист
    func addTrack(_ track: PlaylistTrack, to playlistId: UUID) {
        // Песня, для которой ещё ищется звук, — в плейлисте её не сыграть
        guard !AppleSongPlayback.isPlaceholder(track.id) else {
            AppRouter.shared.showToast("Песня ещё загружается — попробуйте через секунду", icon: "hourglass")
            return
        }
        guard let index = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        let isNew = !playlists[index].tracks.contains { $0.id == track.id }
        if isNew {
            var added = track
            added.addedAt = Date()
            playlists[index].tracks.append(added)
            savePlaylists()
        }
        if playlistId == PlaylistManager.favoritesUUID {
            Dislikes.shared.favoriteAdded(track)
            // Радио и волна подстраиваются под ♥ сразу
            if isNew { AppleSongPlayback.shared.favoriteChanged(trackID: track.id, isFavorite: true) }
        }
    }
    
    /// Добавить сразу много песен — одной записью в файл. Те, что уже в плейлисте, пропускаются; возвращает, сколько добавлено
    @discardableResult
    func addTracks(_ tracks: [PlaylistTrack], to playlistId: UUID) -> Int {
        guard let index = playlists.firstIndex(where: { $0.id == playlistId }) else { return 0 }
        var known = Set(playlists[index].tracks.map { $0.id })
        let now = Date()
        let added = tracks.filter { !AppleSongPlayback.isPlaceholder($0.id) && known.insert($0.id).inserted }.map { track -> PlaylistTrack in
            var added = track
            added.addedAt = now
            return added
        }
        guard !added.isEmpty else { return 0 }
        playlists[index].tracks.append(contentsOf: added)
        savePlaylists()
        return added.count
    }

    /// Свой порядок песен (перетаскивание в плейлисте)
    func moveTracks(in playlistId: UUID, from source: IndexSet, to destination: Int) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        // Как Array.move(fromOffsets:toOffset:) из SwiftUI (здесь без SwiftUI)
        var tracks = playlists[index].tracks
        let offsets = source.filter { tracks.indices.contains($0) }
        let moving = offsets.map { tracks[$0] }
        let before = offsets.filter { $0 < destination }.count
        for offset in offsets.sorted(by: >) {
            tracks.remove(at: offset)
        }
        tracks.insert(contentsOf: moving, at: min(max(destination - before, 0), tracks.count))
        playlists[index].tracks = tracks
        savePlaylists()
    }

    /// Удаление трека из конкретного плейлиста
    func removeTrack(trackId: String, from playlistId: UUID) {
        guard let index = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        let wasThere = playlists[index].tracks.contains { $0.id == trackId }
        playlists[index].tracks.removeAll { $0.id == trackId }
        savePlaylists()
        if wasThere, playlistId == PlaylistManager.favoritesUUID {
            AppleSongPlayback.shared.favoriteChanged(trackID: trackId, isFavorite: false)
        }
    }
    
    /// Проверка, добавлен ли трек в плейлист
    func isTrack(_ trackId: String, in playlistId: UUID) -> Bool {
        guard let playlist = playlists.firstCompound(where: playlistId) else { return false }
        return playlist.tracks.contains(where: { $0.id == trackId })
    }
    
    /// Проверка наличия плейлиста "Избранные песни" и его создание
    private func ensureFavoritesPlaylistExists() {
        if !playlists.contains(where: { $0.id == PlaylistManager.favoritesUUID }) {
            let favorites = Playlist(
                id: PlaylistManager.favoritesUUID,
                name: "Избранные песни",
                tracks: [],
                createdAt: Date()
            )
            playlists.insert(favorites, at: 0)
            savePlaylists()
        }
    }
    
    /// Добавление / Удаление трека из Избранного
    func toggleFavorite(track: PlaylistTrack) {
        if isTrackFavorite(trackId: track.id) {
            removeTrack(trackId: track.id, from: PlaylistManager.favoritesUUID)
        } else {
            addTrack(track, to: PlaylistManager.favoritesUUID)
            
            if Self.autoDownloadFavorites {
                startFavoriteDownload(track)
            }
        }
    }

    /// Песня, с которой сняли ♥, и её место в избранном
    struct FavoritePlace: Codable {
        let track: PlaylistTrack
        let index: Int
    }

    /// Снять ♥ так, чтобы его можно было вернуть как было (`restoreFavorites`)
    func takeFavorites(where matches: (PlaylistTrack) -> Bool) -> [FavoritePlace] {
        guard let list = playlists.firstIndex(where: { $0.id == PlaylistManager.favoritesUUID }) else { return [] }
        let taken = playlists[list].tracks.enumerated()
            .filter { matches($0.element) }
            .map { FavoritePlace(track: $0.element, index: $0.offset) }
        guard !taken.isEmpty else { return [] }
        playlists[list].tracks.removeAll { track in taken.contains { $0.track == track } }
        savePlaylists()
        return taken
    }

    func restoreFavorites(_ places: [FavoritePlace]) {
        guard !places.isEmpty, let list = playlists.firstIndex(where: { $0.id == PlaylistManager.favoritesUUID }) else { return }
        for place in places where !playlists[list].tracks.contains(place.track) {
            playlists[list].tracks.insert(place.track, at: min(place.index, playlists[list].tracks.count))
        }
        savePlaylists()
    }

    /// Поставить ♥. Песня, у которой он уже есть, остаётся в избранном: `toggleFavorite` её бы убрал
    func addFavorite(_ track: PlaylistTrack) {
        guard !isTrackFavorite(trackId: track.id) else { return }
        toggleFavorite(track: track)
    }

    static var autoDownloadFavorites: Bool {
        UserDefaults.standard.object(forKey: "autoDownloadFavorites") as? Bool ?? true
    }

    private func startFavoriteDownload(_ track: PlaylistTrack) {
        if !DownloadManager.shared.isDownloaded(trackId: track.id) {
            if track.sourceName.contains("YouTube") || track.sourceName == "Аудиокниги" {
                let ytTrack = YouTubeTrack(
                    id: track.id,
                    title: track.title,
                    uploader: track.artist,
                    duration: Int(track.duration ?? 0),
                    thumbnailUrl: "https://img.youtube.com/vi/\(track.id)/hqdefault.jpg"
                )
                DownloadManager.shared.downloadYouTubeTrack(ytTrack)
            }
        }
    }
    
    /// С какого дня песни из избранного в медиатеке. Раньше дата не запоминалась — у таких песен вместо неё
    /// порядковый номер: избранное добавляется в конец списка, новые получают более позднюю «дату»
    var favoriteDates: [String: Date] {
        let favorites = playlists.firstCompound(where: PlaylistManager.favoritesUUID)?.tracks ?? []
        return Dictionary(favorites.enumerated().map { ($1.id, $1.addedAt ?? Date(timeIntervalSince1970: Double($0))) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// Проверка, добавлен ли трек в Избранное
    func isTrackFavorite(trackId: String) -> Bool {
        return isTrack(trackId, in: PlaylistManager.favoritesUUID)
    }
}

// Вспомогательное расширение для конвертации PlaylistTrack в PlayerTrack
extension PlaylistTrack {
    func toPlayerTrack() -> PlayerTrack {
        return PlayerTrack(
            id: id,
            title: title,
            artist: artist,
            sourceName: sourceName,
            localURL: localURL,
            remoteURL: remoteURL,
            googleFileId: googleFileId,
            localCoverURL: localCoverURL,
            duration: duration
        )
    }
}

// Вспомогательное расширение для безопасного поиска плейлиста
extension Array where Element == Playlist {
    func firstCompound(where id: UUID) -> Playlist? {
        return self.first(where: { $0.id == id })
    }
}
