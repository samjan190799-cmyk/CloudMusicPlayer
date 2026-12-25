import Foundation

/// Что играло: очередь, текущий трек и место в нём.
/// На паузе iOS усыпляет приложение и через несколько минут может выгрузить его из памяти —
/// без сохранения очередь и песня пропадали. Теперь при следующем запуске всё на месте:
/// трек стоит на паузе там, где остановились, ▶︎ продолжает с того же места.
struct PlaybackSession: Codable {
    struct Track: Codable {
        let id: String
        let title: String
        let artist: String
        let sourceName: String
        /// Файлы внутри приложения — путь от домашней папки («~/…»): папка приложения меняется при обновлении
        let localURL: String?
        let remoteURL: String?
        let googleFileId: String?
        let localCoverURL: String?
        let duration: Double?
        /// Песня Apple Music, звук которой ещё не найден (заглушка в очереди)
        let appleSong: AppleSong?

        init(_ track: PlayerTrack, appleSong: AppleSong?) {
            id = track.id
            title = track.title
            artist = track.artist
            sourceName = track.sourceName
            localURL = PlaybackSessionStore.portable(track.localURL)
            remoteURL = track.remoteURL?.absoluteString
            googleFileId = track.googleFileId
            localCoverURL = PlaybackSessionStore.portable(track.localCoverURL)
            duration = track.duration
            self.appleSong = appleSong
        }

        var playerTrack: PlayerTrack {
            PlayerTrack(
                id: id,
                title: title,
                artist: artist,
                sourceName: sourceName,
                localURL: PlaybackSessionStore.url(fromPortable: localURL),
                remoteURL: remoteURL.flatMap { URL(string: $0) },
                googleFileId: googleFileId,
                localCoverURL: PlaybackSessionStore.url(fromPortable: localCoverURL),
                duration: duration
            )
        }
    }

    /// Очередь в порядке игры (при перемешивании — перемешанная)
    var tracks: [Track]
    /// При перемешивании — исходный порядок (id), чтобы выключение перемешивания вернуло его
    var originalOrder: [String]?
    var currentID: String
    var duration: Double
    var shuffle: Bool
    var repeatMode: String
    var savedAt: Date
    /// Радио или волна, которым принадлежит очередь: после перезапуска они продолжают её пополнять
    var context: String? = nil
}

enum PlaybackSessionStore {
    private static let fileName = "PlaybackSession.json"
    /// Место в треке храним отдельно: оно меняется каждые несколько секунд, очередь — редко
    private static let positionKey = "playbackSessionPosition"

    /// Library/Application Support — не видна в «Файлах» (в отличие от Documents)
    private static var fileURL: URL? {
        guard let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(fileName)
    }

    static func save(_ session: PlaybackSession) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(session) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    static func load() -> PlaybackSession? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(PlaybackSession.self, from: data)
    }

    static func savePosition(trackID: String, seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        let value: [String: Any] = ["id": trackID, "seconds": seconds]
        UserDefaults.standard.set(value, forKey: positionKey)
    }

    static func position(for trackID: String) -> Double? {
        guard let stored = UserDefaults.standard.dictionary(forKey: positionKey),
              stored["id"] as? String == trackID,
              let seconds = stored["seconds"] as? Double, seconds.isFinite, seconds >= 0 else { return nil }
        return seconds
    }

    // MARK: Пути к файлам

    private static var home: String {
        (NSHomeDirectory() as NSString).resolvingSymlinksInPath
    }

    /// Файл внутри приложения → «~/Documents/…»; остальное (ipod-library://, https://) — как есть
    static func portable(_ url: URL?) -> String? {
        guard let url = url else { return nil }
        guard url.isFileURL else { return url.absoluteString }
        let path = (url.path as NSString).resolvingSymlinksInPath
        let prefix = home + "/"
        if path.hasPrefix(prefix) {
            return "~/" + String(path.dropFirst(prefix.count))
        }
        return url.absoluteString
    }

    static func url(fromPortable value: String?) -> URL? {
        guard let value = value, !value.isEmpty else { return nil }
        if value.hasPrefix("~/") {
            return URL(fileURLWithPath: home).appendingPathComponent(String(value.dropFirst(2)))
        }
        return URL(string: value)
    }
}
