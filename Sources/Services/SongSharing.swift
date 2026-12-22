import UIKit

/// «Поделиться песней»: системное окно «Поделиться» (Telegram, WhatsApp, Сообщения, AirDrop…).
/// Песни YouTube уходят ссылкой на YouTube Music с названием — она открывается у любого друга,
/// даже без приложения, а в мессенджере показывается карточкой с обложкой.
/// Свои файлы из «Медиатеки» уходят файлом, песни из облаков — названием (ссылки на них закрытые),
/// эфир радио — названием станции и песней, которая звучит.
enum SongSharing {
    /// Ссылка на песню на YouTube Music
    static func link(forYouTubeID id: String) -> URL? {
        guard !id.isEmpty else { return nil }
        return URL(string: "https://music.youtube.com/watch?v=\(id)")
    }

    /// Трек на YouTube (id трека — id видео)
    private static func isYouTube(_ track: PlayerTrack) -> Bool {
        track.sourceName.contains("YouTube") || track.sourceName == "Аудиокниги"
    }

    /// «Название — Исполнитель» как показывает плеер (из Apple Music, если есть, иначе очищенные подписи)
    private static func caption(for track: PlayerTrack) -> String {
        let display = NowPlayingAppleInfo.shared.display(for: track)
        let title = display.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = display.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if artist.isEmpty || artist == title { return title }
        return "\(title) — \(artist)"
    }

    /// Свой файл на устройстве (из Медиатеки или скачанный), если есть
    private static func localFile(for track: PlayerTrack) -> URL? {
        if let url = track.localURL, url.isFileURL, FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        if let downloaded = DownloadManager.shared.localTracks.first(where: { $0.id == track.id }),
           FileManager.default.fileExists(atPath: downloaded.localURL.path) {
            return downloaded.localURL
        }
        return nil
    }

    /// Что отправить: текст со ссылкой или файл
    static func items(for track: PlayerTrack) -> [Any] {
        if LiveRadio.isLive(track) {
            if let song = LiveRadio.shared.nowPlaying, !song.isEmpty {
                return ["📻 \(song) — сейчас в эфире «\(track.title)»"]
            }
            return ["📻 Слушаю радио «\(track.title)»"]
        }
        let line = caption(for: track)
        if isYouTube(track), let url = link(forYouTubeID: track.id) {
            return ["🎵 \(line)\n\(url.absoluteString)"]
        }
        if let file = localFile(for: track) {
            return [file]
        }
        return ["🎵 \(line)"]
    }

    /// Поделиться песней из плеера или из списка
    static func share(_ track: PlayerTrack) {
        // Песня Apple Music, для которой пара на YouTube ещё не найдена, — найдём и поделимся ссылкой
        if AppleSongPlayback.isPlaceholder(track.id) {
            if let resolved = AppleSongPlayback.shared.resolvedTrack(forPlaceholder: track.id) {
                share(resolved)
            } else if let song = AppleSongPlayback.shared.placeholderSong(for: track.id) {
                share(song)
            } else {
                present(["🎵 \(caption(for: track))"])
            }
            return
        }
        present(items(for: track))
    }

    /// Песня Apple Music из поиска или альбома: ссылку берём у найденной пары на YouTube
    static func share(_ song: AppleSong) {
        if AppleSongPlayback.shared.youTubeID(for: song) == nil {
            AppRouter.shared.showToast("Ищем ссылку…", icon: "link")
        }
        AppleSongPlayback.shared.withPlayerTrack(song) { track in
            present(items(for: track))
        }
    }

    // MARK: Окно «Поделиться»

    private static func present(_ items: [Any]) {
        guard !items.isEmpty else { return }
        HapticManager.shared.triggerSelection()
        // Меню, из которого нажали «Поделиться», ещё закрывается — открытие окна поверх него система отменяет
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard let top = topViewController() else { return }
            let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
            // На iPad окно «Поделиться» — всплывающее
            controller.popoverPresentationController?.sourceView = top.view
            controller.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 120, width: 1, height: 1)
            top.present(controller, animated: true)
        }
    }

    /// Самый верхний открытый экран (лист исполнителя, очередь и т. п. — поверх основного)
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
