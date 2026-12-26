import Combine
import UIKit
import WidgetKit

/// Рассказывает виджету, что сейчас в плеере: собирает состояние, кладёт его в общую память (`SharedStore`) и просит iOS
/// перерисовать виджет. Просит, только когда на нём что-то изменится: приложению, которое в фоне молчит, таких перерисовок
/// даётся несколько десятков в сутки
@MainActor
final class WidgetFeed {
    static let shared = WidgetFeed()

    private var player: AudioPlayerManager { .shared }
    private var changes: AnyCancellable?
    private let asked = PassthroughSubject<Void, Never>()
    /// Связка ключей и сжатие обложки небыстрые — им свой поток. Просьбам перерисовать виджет — отдельный: занятая iOS
    /// может отвечать на них полминуты, а записи и нажатию ждать этого незачем
    private let queue = DispatchQueue(label: "com.samvel.cloudmusicplayer.widget", qos: .utility)
    private let requests = DispatchQueue(label: "com.samvel.cloudmusicplayer.widget.requests", qos: .utility)

    /// Что лежит в общей памяти
    private var sent = SharedPlayerState.load()
    private var sentCover: (id: String, pixels: CGFloat)? = SharedStore.load(SharedCover.self, from: .playerCover).map { ($0.id, 0) }
    private static let coverSide: CGFloat = 420

    private init() {
        func change<Value: Publisher>(_ publisher: Value) -> AnyPublisher<Void, Never> where Value.Failure == Never {
            publisher.map { _ in }.eraseToAnyPublisher()
        }
        changes = Publishers.MergeMany([
            asked.eraseToAnyPublisher(),
            change(player.$currentTrack),
            change(player.$playbackState),
            change(player.$duration),
            change(player.$playbackRate),
            change(NowPlayingArtwork.shared.$image),
            change(NowPlayingAppleInfo.shared.$info),
            change(LiveRadio.shared.$nowPlaying),
            change(PlaylistManager.shared.$playlists),
            change(AppleSongPlayback.shared.$awaitingFavorite),
            change(Dislikes.shared.$marks),
            change(ShazamService.shared.$state),
            change(ShazamService.shared.$listensUntil)
        ])
        // Новая песня — это сразу несколько перемен подряд
        .debounce(for: .seconds(0.3), scheduler: DispatchQueue.main)
        .sink { [weak self] in self?.publish() }
    }

    func refresh() {
        asked.send()
    }

    /// Записать всё сейчас же: нажатие кнопки заканчивается, и iOS вот-вот перерисует виджет. Дольше трёх секунд нажатие
    /// этого не ждёт: запись догонит, и виджет обновится следом
    func flush() async {
        publish()
        let isDone = CompletionFlag()
        await withCheckedContinuation { continuation in
            queue.async { if isDone.mark() { continuation.resume() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if isDone.mark() { continuation.resume() } }
        }
    }

    private func publish() {
        let state = compose()
        let cover = newCover(for: state)
        guard cover != nil || !state.looksLike(sent) else { return }
        sent = state
        if let cover = cover { sentCover = (cover.id, cover.pixels) }
        queue.async { [requests] in
            if let cover = cover, let image = cover.image.coverData(side: min(cover.pixels, Self.coverSide)) {
                SharedStore.save(SharedCover(id: cover.id, image: image), to: .playerCover)
            }
            SharedStore.save(state, to: .player)
            requests.async { WidgetCenter.shared.reloadTimelines(ofKind: SharedPlayerState.widgetKind) }
        }
    }

    private func compose() -> SharedPlayerState {
        var state = SharedPlayerState()
        state.accent = AccentTheme.current.shared
        let shazam = ShazamService.shared
        if shazam.isListening, shazam.listensUntil > Date() { state.listensUntil = shazam.listensUntil }
        guard let track = player.currentTrack else { return state }

        let shown = NowPlayingAppleInfo.shared.display(for: track)
        state.trackID = track.id
        state.title = shown.title
        state.artist = shown.artist
        state.coverSeed = track.artworkKey.id
        state.isLive = LiveRadio.isLive(track)
        // Песня ещё загружается, но её уже включили
        state.isPlaying = player.playbackState == .playing || player.playbackState == .loading
        state.canDislike = Dislikes.canMark(track)
        state.isDisliked = Dislikes.shared.contains(track)
        state.isFavorite = AppleSongPlayback.shared.placeholderSong(for: track.id).map { AppleSongPlayback.shared.isFavorite($0) }
            ?? PlaylistManager.shared.isTrackFavorite(trackId: track.id)

        guard !state.isLive, player.duration > 1 else { return state }
        state.duration = player.duration
        state.position = min(max(player.preciseTime, 0), player.duration)
        if player.playbackState == .playing {
            let rate = Double(max(player.playbackRate, 0.1))
            state.startedAt = Date() - state.position / rate
            state.endsAt = Date() + (state.duration - state.position) / rate
        }
        return state
    }

    /// Обложка, которой в общей памяти ещё нет или там мелкая, из списка песен
    private func newCover(for state: SharedPlayerState) -> (id: String, image: UIImage, pixels: CGFloat)? {
        let artwork = NowPlayingArtwork.shared
        guard let id = state.trackID, artwork.trackID == id, let image = artwork.image else { return nil }
        let pixels = min(image.size.width, image.size.height) * image.scale
        if let sent = sentCover, sent.id == id, sent.pixels == 0 || sent.pixels >= min(pixels, Self.coverSide) { return nil }
        return (id, image, pixels)
    }
}

extension UIImage {
    /// Обложка для виджета: квадрат со стороной `side` пикселей в JPEG. `limit` — во сколько байт уложиться
    func coverData(side: CGFloat, limit: Int = .max) -> Data? {
        guard size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            // Квадрат заполняется целиком, лишнее — за краями
            let scale = side / min(size.width, size.height)
            let drawn = CGSize(width: size.width * scale, height: size.height * scale)
            draw(in: CGRect(origin: CGPoint(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2), size: drawn))
        }
        for quality in [0.82, 0.5, 0.3, 0.12] {
            guard let data = square.jpegData(compressionQuality: quality) else { return nil }
            if data.count <= limit { return data }
        }
        return nil
    }
}
