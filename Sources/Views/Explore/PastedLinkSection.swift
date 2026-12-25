import SwiftUI
import UniformTypeIdentifiers

// MARK: - Модель

/// Ссылка из приложения YouTube, вставленная на экране поиска. Песню показывает карточкой прямо там,
/// плейлист, альбом и канал открывает страницей
@MainActor
final class PastedLinkModel: ObservableObject {
    static let shared = PastedLinkModel()

    enum State {
        case empty
        case loading
        /// `playlist` — плейлист, внутри которого скопировали ссылку
        case song(YouTubeTrack, playlist: MusicItem?)
        case page(MusicItem)
        case problem(String, canRetry: Bool)
    }

    /// То, что написано в поле
    @Published private(set) var text = ""
    @Published private(set) var state: State = .empty
    @Published var isPageOpen = false
    /// Почему песня с карточки не заиграет: звук готовим заранее, поэтому узнаём это до нажатия
    @Published private(set) var soundProblem: String? = nil

    private var pasted = ""
    private var task: Task<Void, Never>? = nil

    private init() {}

    /// Открыть ссылку из текста: его вставили кнопкой, набрали в поле или вставили в строку поиска
    func open(_ pasted: String) {
        clear()
        self.pasted = pasted
        text = PastedLink.caption(of: pasted) ?? String(pasted.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        // Прячем клавиатуру — следующим шагом: сейчас поле, может быть, ещё записывает вставленное
        DispatchQueue.main.async {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }

        if let link = PastedLink.find(in: pasted) {
            state = .loading
            task = Task { await follow(link) }
        } else if PastedLink.mentionsYouTube(pasted) {
            show(Self.nothingToOpen)
        } else {
            show(.problem("Здесь нет ссылки на YouTube. В приложении YouTube нажмите под видео «Поделиться» → «Копировать ссылку» и вернитесь сюда", canRetry: false))
        }
    }

    /// Содержимое буфера обмена от системной кнопки вставки
    func paste(_ items: [NSItemProvider]) {
        Task {
            var parts: [String] = []
            for item in items {
                parts += await Self.texts(of: item)
            }
            open(parts.joined(separator: "\n"))
        }
    }

    /// Текст в поле меняют с клавиатуры. Вставленную целиком ссылку открываем сразу, набранную — по кнопке «Перейти»
    func edit(_ new: String) {
        let old = text
        text = new
        if new.isEmpty {
            clear()
        } else if new.count - old.count > 3 {
            let inserted = new.hasPrefix(old) ? String(new.dropFirst(old.count)) : new
            if case .loading = state, inserted == pasted {
                // Пока прячется клавиатура, поле может ещё раз записать то, что в него вставили
                text = old
            } else if PastedLink.mentionsYouTube(inserted) {
                open(inserted)
            }
        }
    }

    func retry() {
        open(pasted)
    }

    func clear() {
        task?.cancel()
        text = ""
        state = .empty
        soundProblem = nil
    }

    // MARK: Что по ссылке

    private func follow(_ link: PastedLink) async {
        guard !Task.isCancelled else { return }
        switch link {
        case .video(let id, let playlist):
            let video = await YouTubeChannelAPI.video(id: id)
            guard !Task.isCancelled else { return }
            switch video {
            case .song(let track)?:
                show(.song(track, playlist: playlist.map { Self.item(.playlist, $0) }))
                prepareSound(of: track)
            case .live?:
                show(.problem("Это прямой эфир. Включить можно будет его запись, когда она появится на YouTube", canRetry: false))
            case .missing?:
                show(.problem("Это видео недоступно: его удалили или закрыли", canRetry: false))
            case nil:
                show(Self.noAnswer)
            }
        case .playlist(let id):
            openPage(Self.item(.playlist, id))
        case .album(let id):
            openPage(Self.item(.album, id))
        case .channel(let id):
            openPage(Self.item(.channel, id))
        case .personal:
            show(.problem("«Понравившиеся», «Смотреть позже» и историю YouTube показывает только вам. Скопируйте ссылку на само видео", canRetry: false))
        case .page(let address):
            let answer = await YouTubeChannelAPI.resolve(address)
            guard !Task.isCancelled else { return }
            if let link = answer.link {
                await follow(link)
            } else {
                show(answer.answered ? Self.nothingToOpen : Self.noAnswer)
            }
        }
    }

    private func openPage(_ item: MusicItem) {
        show(.page(item))
        isPageOpen = true
    }

    private func show(_ new: State) {
        withAnimation(.easeOut(duration: 0.25)) { state = new }
    }

    /// Звук готовим, пока смотрят на карточку: «Слушать» сработает сразу
    private func prepareSound(of track: YouTubeTrack) {
        YouTubeService.shared.rememberTrack(track)
        guard !DownloadManager.shared.isDownloaded(trackId: track.id) else { return }
        YouTubeService.shared.getAudioURL(for: track.id) { url in
            Task { @MainActor in PastedLinkModel.shared.soundIsReady(url, for: track.id) }
        }
    }

    private func soundIsReady(_ url: URL?, for id: String) {
        guard case .song(let track, let playlist) = state, track.id == id else { return }
        guard let url = url else {
            soundProblem = YouTubeService.shared.userFacingFailureMessage(for: id)
            return
        }
        // Длительность иногда известна только из самой ссылки на звук
        guard track.duration == 0, let seconds = Self.duration(of: url) else { return }
        let full = YouTubeTrack(id: id, title: track.title, uploader: track.uploader, duration: seconds, thumbnailUrl: track.thumbnailUrl)
        YouTubeService.shared.rememberTrack(full)
        state = .song(full, playlist: playlist)
    }

    // MARK: Мелочи

    private static let noAnswer = State.problem("YouTube не ответил. Проверьте интернет", canRetry: true)
    private static let nothingToOpen = State.problem("По этой ссылке открывать нечего. Подойдут видео, Shorts, плейлисты, альбомы и каналы", canRetry: false)

    /// Название и обложку страница узнает сама
    private static func item(_ kind: MusicItemKind, _ id: String) -> MusicItem {
        let title = kind == .channel ? "Канал" : (kind == .album ? "Альбом" : "Плейлист")
        return MusicItem(kind: kind, id: id, title: title, subtitle: "По ссылке из YouTube", artist: "", thumbnailURL: nil, duration: 0)
    }

    /// Длительность из ссылки googlevideo: «…&dur=213.089&…»
    private static func duration(of url: URL) -> Int? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        return items?.first { $0.name == "dur" }?.value.flatMap(Double.init).map { Int($0) }
    }

    /// Одно и то же бывает в буфере и адресом, и текстом, а бывает чем-то одним
    private static func texts(of item: NSItemProvider) async -> [String] {
        var texts: [String?] = []
        if item.canLoadObject(ofClass: URL.self) {
            texts.append(await withCheckedContinuation { continuation in
                _ = item.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url?.absoluteString) }
            })
        }
        if item.canLoadObject(ofClass: String.self) {
            texts.append(await withCheckedContinuation { continuation in
                _ = item.loadObject(ofClass: String.self) { text, _ in continuation.resume(returning: text) }
            })
        }
        return texts.compactMap { $0 }
    }
}

// MARK: - Поле и то, что по нему открылось

/// «Вставьте ссылку из YouTube» — под строкой поиска: для песен, которых поиск не видит или чьё название долго набирать
struct PastedLinkSection: View {
    @ObservedObject private var link = PastedLinkModel.shared
    @Environment(\.accent) private var accent
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            field
            result
        }
        .navigationDestination(isPresented: $link.isPageOpen) {
            if case .page(let item) = link.state {
                if item.kind == .channel {
                    YouTubeChannelView(seed: item)
                } else {
                    MusicCollectionView(seed: item)
                }
            }
        }
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "link")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Palette.textTertiary)
                .padding(.leading, 4)
            TextField(
                "",
                text: Binding(get: { link.text }, set: { link.edit($0) }),
                prompt: Text("Вставьте ссылку из YouTube").foregroundColor(Palette.textTertiary)
            )
            .font(.appBody)
            .foregroundColor(Palette.textPrimary)
            .keyboardType(.URL)
            .autocorrectionDisabled(true)
            .textInputAutocapitalization(.never)
            .submitLabel(.go)
            .onSubmit {
                if !link.text.isEmpty { link.open(link.text) }
            }
            .accessibilityLabel("Ссылка из YouTube")
            if case .loading = link.state {
                ProgressView()
            } else if !link.text.isEmpty {
                Button {
                    link.clear()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(Palette.textTertiary)
                }
                .accessibilityLabel("Очистить")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 62)
        .frame(height: 48)
        .controlBackground(cornerRadius: 24)
        .overlay(alignment: .trailing) { pasteButton }
    }

    /// Кнопка системная: со своей iOS каждый раз спрашивала бы «Разрешить вставку?». Подпись у неё на языке приложения,
    /// а он в проекте не объявлен (вышло бы «Paste»), поэтому только значок. Лежит поверх поля, чтобы её ничто не накрывало
    private var pasteButton: some View {
        PasteButton(supportedContentTypes: [.url, .plainText]) { items in
            link.paste(items)
        }
        .labelStyle(.iconOnly)
        .buttonBorderShape(.capsule)
        .tint(colorScheme.selection(accent))
        .accessibilityLabel("Вставить ссылку")
        .padding(.trailing, 6)
    }

    @ViewBuilder
    private var result: some View {
        switch link.state {
        case .empty, .loading:
            EmptyView()
        case .song(let track, let playlist):
            LinkedSongCard(track: track, playlist: playlist, problem: link.soundProblem)
                .id(track.id)
        case .page(let item):
            Button {
                link.isPageOpen = true
            } label: {
                MusicItemRow(item: MusicPageModel.known(item))
            }
            .buttonStyle(.plain)
        case .problem(let text, let canRetry):
            note(text, canRetry: canRetry)
        }
    }

    private func note(_ text: String, canRetry: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: canRetry ? "wifi.exclamationmark" : "info.circle")
                    .foregroundColor(Palette.textTertiary)
                Text(text)
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if canRetry {
                Button("Повторить") {
                    link.retry()
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(cornerRadius: 22)
    }
}

// MARK: - Карточка видео

/// Название — целиком и как на YouTube: по нему видно, что открылось то самое видео
private struct LinkedSongCard: View {
    let track: YouTubeTrack
    let playlist: MusicItem?
    let problem: String?

    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var playlists = PlaylistManager.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @State private var palette: ArtworkPalette? = nil

    var body: some View {
        let song = track.playerTrack()

        VStack(spacing: 14) {
            header(song)

            SongButtons(
                isPlaying: status.isPlayingTrack(track.id),
                isFavorite: playlists.isTrackFavorite(trackId: track.id),
                download: downloads.getDownloadStatus(for: track.id),
                onPlay: {
                    HapticManager.shared.triggerImpact(style: .medium)
                    TrackActions.playOrToggle(song, in: [song])
                },
                onFavorite: { toggleFavorite(song) },
                onDownload: { TrackActions.download(song) },
                onAddToPlaylist: { AppRouter.shared.addToPlaylist(song.toPlaylistTrack()) }
            )

            if let problem = problem, !status.isPlayingTrack(track.id) {
                Text(problem)
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textSecondary)
                    .multilineTextAlignment(.center)
            }

            if let playlist = playlist {
                NavigationLink {
                    MusicCollectionView(seed: playlist)
                } label: {
                    Label("Весь плейлист", systemImage: "music.note.list")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .glass(cornerRadius: Metrics.cardRadius, tint: palette?.soft)
        .artworkAccent(palette)
    }

    private func header(_ song: PlayerTrack) -> some View {
        let author = YouTubeChannelAPI.topicArtistName(track.uploader) ?? track.uploader
        let length = track.duration > 0 ? " · " + Formatters.time(Double(track.duration)) : ""

        return HStack(alignment: .top, spacing: 14) {
            FramedArtwork(
                artwork: track.artworkKey,
                cornerRadius: 16,
                maxPixel: 300,
                mat: 0,
                onPalette: { loaded in
                    if loaded != palette {
                        withAnimation(.easeInOut(duration: 0.5)) { palette = loaded }
                    }
                }
            )
            .frame(width: 96, height: 96)

            VStack(alignment: .leading, spacing: 5) {
                Text(track.title)
                    .font(.appHeadline)
                    .foregroundColor(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(author + length)
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                TrackMenuItems(track: song)
            } label: {
                MoreMenuLabel()
            }
        }
    }

    private func toggleFavorite(_ song: PlayerTrack) {
        let isFavorite = playlists.isTrackFavorite(trackId: track.id)
        HapticManager.shared.triggerImpact(style: .light)
        playlists.toggleFavorite(track: song.toPlaylistTrack())
        AppRouter.shared.showToast(
            isFavorite ? "Убрано из избранного" : "Добавлено в избранное",
            icon: isFavorite ? "heart.slash" : "heart.fill"
        )
    }
}
