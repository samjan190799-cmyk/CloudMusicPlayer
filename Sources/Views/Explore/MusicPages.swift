import SwiftUI

// MARK: - Поиск по каталогу (альбомы, исполнители, плейлисты)

/// Результаты поиска YouTube Music по альбомам, исполнителям и плейлистам.
/// Песни и видео ведёт `YouTubeService`, здесь — всё остальное, у каждой вкладки своя пагинация.
@MainActor
final class MusicSearchModel: ObservableObject {
    struct Bucket {
        var items: [MusicItem] = []
        var token: String? = nil
        var isLoading = false
        var failed = false
    }

    @Published private(set) var albums = Bucket()
    @Published private(set) var artists = Bucket()
    @Published private(set) var channels = Bucket()
    @Published private(set) var playlists = Bucket()
    /// «Лучший результат» — обычно официальная страница исполнителя
    @Published private(set) var topResult: MusicItem?

    private var query = ""
    private var generation = 0

    func bucket(_ scope: MusicSearchScope) -> Bucket {
        switch scope {
        case .albums: return albums
        case .artists: return artists
        case .channels: return channels
        case .playlists: return playlists
        default: return Bucket()
        }
    }

    func search(query rawQuery: String, force: Bool = false) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed == query && !force { return }

        query = trimmed
        generation += 1
        let current = generation
        topResult = nil
        for scope in [MusicSearchScope.artists, .channels, .albums, .playlists] {
            update(scope) { $0 = Bucket(isLoading: true) }
            Task { await load(scope, query: trimmed, token: nil, generation: current) }
        }
        Task { await loadTopResult(query: trimmed, generation: current) }
    }

    /// Общая выдача — ради карточки «Лучший результат»
    private func loadTopResult(query: String, generation gen: Int) async {
        let result = await YouTubeMusicAPI.search(query: query, scope: .all)
        guard gen == generation, let top = result?.topResult else { return }
        topResult = top
        if top.kind == .artist {
            mergeArtist(top)
        }
    }

    /// Исполнитель из «Лучшего результата» всегда первый в списке исполнителей
    private func mergeArtist(_ artist: MusicItem) {
        update(.artists) { bucket in
            bucket.items.removeAll { $0.id == artist.id }
            bucket.items.insert(artist, at: 0)
        }
    }

    func loadMore(_ scope: MusicSearchScope) {
        let current = bucket(scope)
        guard !current.isLoading, let token = current.token else { return }
        update(scope) { $0.isLoading = true }
        let gen = generation
        let text = query
        Task { await load(scope, query: text, token: token, generation: gen) }
    }

    private func load(_ scope: MusicSearchScope, query: String, token: String?, generation gen: Int) async {
        let result: YouTubeMusicAPI.SearchResult?
        if scope == .channels {
            result = await YouTubeChannelAPI.searchChannels(query: query, continuation: token)
        } else {
            result = await YouTubeMusicAPI.search(query: query, scope: scope, continuation: token)
        }
        guard gen == generation else { return }
        update(scope) { bucket in
            bucket.isLoading = false
            guard let result = result else {
                bucket.failed = bucket.items.isEmpty
                return
            }
            bucket.failed = false
            let existing = Set(bucket.items.map(\.id))
            bucket.items.append(contentsOf: result.items.filter { !existing.contains($0.id) })
            bucket.token = result.items.isEmpty ? nil : result.nextToken
        }
        // Ответ списка исполнителей мог прийти позже «Лучшего результата»
        if scope == .artists, token == nil, let top = topResult, top.kind == .artist {
            mergeArtist(top)
        }
    }

    private func update(_ scope: MusicSearchScope, _ change: (inout Bucket) -> Void) {
        switch scope {
        case .albums: change(&albums)
        case .artists: change(&artists)
        case .channels: change(&channels)
        case .playlists: change(&playlists)
        default: break
        }
    }
}

// MARK: - Модель страницы

@MainActor
final class MusicPageModel: ObservableObject {
    private static let recent = RecentPages<MusicPage>()

    let browseId: String
    @Published private(set) var page: MusicPage?
    @Published private(set) var isLoading = false
    @Published private(set) var failed = false
    /// Не открылось не из-за связи: плейлист удалён или виден только владельцу
    @Published private(set) var isClosed = false

    init(browseId: String) {
        self.browseId = browseId
        page = Self.recent.page(browseId)
    }

    /// Название и обложка страницы, которую уже открывали: по вставленной ссылке известен только её номер
    static func known(_ item: MusicItem) -> MusicItem {
        guard let page = recent.page(item.id), !page.title.isEmpty else { return item }
        return MusicItem(
            kind: item.kind,
            id: item.id,
            title: page.title,
            subtitle: page.artist.isEmpty ? item.subtitle : page.artist,
            artist: page.artist,
            thumbnailURL: page.coverURL,
            duration: 0
        )
    }

    func load(force: Bool = false) async {
        if isLoading { return }
        if page != nil, !force, Self.recent.isFresh(browseId) { return }
        isLoading = true
        failed = false
        var result = await YouTubeMusicAPI.browse(id: browseId)
        var closed = false
        // Обычные плейлисты YouTube (например, с канала) каталог Music открывает не всегда
        if (result?.tracks.isEmpty ?? true), browseId.hasPrefix("VL") {
            let web = await YouTubeChannelAPI.playlist(id: browseId)
            result = web.page ?? result
            closed = web.isClosed
        }
        isLoading = false
        isClosed = closed
        if let result = result, !(result.tracks.isEmpty && result.sections.isEmpty && result.title.isEmpty) {
            page = result
            Self.recent.keep(result, for: browseId)
            // Название и длительность пригодятся, если ролик окажется недоступен и понадобится другая загрузка
            for track in result.tracks {
                YouTubeService.shared.rememberTrack(track)
            }
        } else {
            failed = page == nil
        }
    }
}

extension MusicItemKind {
    /// Исполнители и каналы показываются круглыми
    var isRound: Bool {
        self == .artist || self == .channel
    }
}

extension MusicItem {
    /// Ключ обложки для карточек и строк
    var artworkKey: ArtworkKey {
        ArtworkKey(id: kind.rawValue + ":" + id, title: title, localCoverURL: nil, youTubeID: nil, remoteURL: thumbnailURL)
    }
}

extension YouTubeTrack {
    /// Трек для плеера
    func playerTrack(sourceName: String = "YouTube Music") -> PlayerTrack {
        PlayerTrack(
            id: id,
            title: title,
            artist: uploader,
            sourceName: sourceName,
            localURL: nil,
            remoteURL: nil,
            googleFileId: nil,
            localCoverURL: nil,
            duration: duration > 0 ? Double(duration) : nil
        )
    }
}

// MARK: - Ссылка на элемент каталога

/// Альбом и плейлист открывают страницу, исполнитель — страницу исполнителя, песня и видео — играют
struct MusicItemLink<Label: View>: View {
    let item: MusicItem
    var plain = false
    /// Соседние песни и видео: при нажатии играет вся подборка, начиная с выбранного
    var queue: [MusicItem] = []
    @ViewBuilder let label: () -> Label

    var body: some View {
        switch item.kind {
        case .album, .playlist:
            if plain {
                NavigationLink {
                    MusicCollectionView(seed: item)
                } label: {
                    label()
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink {
                    MusicCollectionView(seed: item)
                } label: {
                    label()
                }
                .buttonStyle(PressableButtonStyle())
            }
        case .artist:
            if plain {
                NavigationLink {
                    MusicArtistView(seed: item)
                } label: {
                    label()
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink {
                    MusicArtistView(seed: item)
                } label: {
                    label()
                }
                .buttonStyle(PressableButtonStyle())
            }
        case .channel:
            if plain {
                NavigationLink {
                    YouTubeChannelView(seed: item)
                } label: {
                    label()
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink {
                    YouTubeChannelView(seed: item)
                } label: {
                    label()
                }
                .buttonStyle(PressableButtonStyle())
            }
        case .song, .video:
            Button {
                let track = item.youTubeTrack.playerTrack()
                let siblings = queue.filter { $0.kind == .song || $0.kind == .video }
                let tracks = siblings.isEmpty ? [track] : siblings.map { $0.youTubeTrack.playerTrack() }
                HapticManager.shared.triggerImpact(style: .medium)
                TrackActions.playOrToggle(track, in: tracks)
            } label: {
                label()
            }
            .buttonStyle(PressableButtonStyle())
        }
    }
}

/// Строка списка: альбом, исполнитель или плейлист
struct MusicItemRow: View {
    let item: MusicItem

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(
                artwork: item.artworkKey,
                cornerRadius: item.kind.isRound ? 27 : 14,
                maxPixel: 160,
                symbol: item.kind.isRound ? "music.mic" : nil
            )
            .frame(width: 54, height: 54)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.appRowTitle)
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Palette.textTertiary)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

/// Карточка карусели. Альбом, плейлист и видео — обложка с названием прямо на ней и белой кнопкой ▶,
/// исполнитель и канал — круглое фото с мягким ореолом цвета фото.
struct MusicItemCard: View {
    let item: MusicItem
    var width: CGFloat = 140
    /// Своя обложка (например, сохранённая на устройстве)
    var artwork: ArtworkKey? = nil

    @State private var palette: ArtworkPalette? = nil

    private var key: ArtworkKey {
        artwork ?? item.artworkKey
    }

    var body: some View {
        if item.kind.isRound {
            roundCard
        } else {
            coverCard
        }
    }

    private func artworkView(cornerRadius: CGFloat, width: CGFloat, height: CGFloat) -> some View {
        let current = key
        return ArtworkView(
            artwork: current,
            cornerRadius: cornerRadius,
            maxPixel: max(width, height) * 2.5,
            symbol: item.kind.isRound ? "music.mic" : nil
        ) { image in
            let loaded = ArtworkColor.palette(from: image, cacheKey: current.cacheID)
            if loaded != palette {
                withAnimation(.easeOut(duration: 0.35)) { palette = loaded }
            }
        }
        .frame(width: width, height: height)
    }

    private var coverCard: some View {
        let height = item.kind == .video ? width * 0.5625 : width

        return VStack(alignment: .leading, spacing: 8) {
            FramedArtwork(
                artwork: key,
                cornerRadius: 22,
                maxPixel: max(width, height) * 2.5,
                mat: item.kind == .video ? 0 : 6,
                onPalette: { loaded in
                    if loaded != palette {
                        withAnimation(.easeOut(duration: 0.35)) { palette = loaded }
                    }
                }
            ) {
              ZStack(alignment: .bottom) {
                LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.5)], startPoint: .center, endPoint: .bottom)

                HStack(alignment: .bottom, spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Image(systemName: "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        // Кружок белый в обеих темах, поэтому и значок в обеих тёмный
                        .foregroundColor(Color.black.opacity(0.85))
                        .offset(x: 1)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.white))
                }
                .padding(10)
              }
            }
            .frame(width: width, height: height)

            Text(item.subtitle.isEmpty ? " " : item.subtitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Palette.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var roundCard: some View {
        VStack(alignment: .center, spacing: 9) {
            artworkView(cornerRadius: width / 2, width: width, height: width)
                .overlay(Circle().strokeBorder(Palette.avatarRing, lineWidth: 3))
                .background(
                    Circle()
                        .fill((palette?.soft ?? Color.clear).opacity(0.9))
                        .scaleEffect(1.12)
                        .blur(radius: 14)
                )

            VStack(alignment: .center, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(width: width)
        }
        .frame(width: width)
        .contentShape(Rectangle())
    }
}

/// Крупная карточка «Лучший результат»: фото исполнителя (или обложка), тип, название и кнопка
struct TopResultCard: View {
    let item: MusicItem

    @Environment(\.accent) private var accent
    @State private var palette: ArtworkPalette? = nil

    var body: some View {
        let key = item.artworkKey
        let isRound = item.kind.isRound
        let side: CGFloat = isRound ? 96 : 92

        HStack(spacing: 16) {
            // Свечение из самой обложки вместо серой тени — как у остальных обложек
            FramedArtwork(
                artwork: key,
                cornerRadius: isRound ? side / 2 : 18,
                maxPixel: 300,
                symbol: isRound ? "music.mic" : nil,
                mat: 0,
                glowRadius: 12,
                onPalette: { loaded in
                    if loaded != palette {
                        withAnimation(.easeOut(duration: 0.35)) { palette = loaded }
                    }
                }
            )
            .frame(width: side, height: side)

            VStack(alignment: .leading, spacing: 5) {
                Eyebrow(text: item.kind.title, color: palette?.ink ?? Palette.textSecondary)
                Text(item.title)
                    .font(.system(size: 21, weight: .heavy, design: .rounded))
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(2)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Image(systemName: item.kind == .song || item.kind == .video ? "play.fill" : "chevron.right")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 42, height: 42)
                .background(Circle().fill(palette?.accent ?? accent))
        }
        .padding(14)
        .glass(cornerRadius: 26, tint: palette?.soft)
        .contentShape(Rectangle())
    }
}

extension MusicSection {
    /// «Похожие исполнители» (YouTube Music: «Fans might also like»)
    var isSimilarArtists: Bool {
        let name = title.lowercased()
        return ["похож", "similar", "fans might", "may also like", "также слуша", "может понравиться"].contains { name.contains($0) }
    }
}

/// Карусели страницы («Альбомы», «Синглы», «Похожие исполнители»…)
struct MusicSectionsView: View {
    let sections: [MusicSection]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: section.title)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(section.items) { item in
                                MusicItemLink(item: item, queue: section.items) {
                                    MusicItemCard(item: item, width: item.kind == .video ? 190 : 138)
                                }
                                .contextMenu {
                                    if item.kind == .video || item.kind == .song {
                                        TrackMenuItems(
                                            track: item.youTubeTrack.playerTrack(),
                                            onDownload: {
                                                DownloadManager.shared.downloadYouTubeTrack(item.youTubeTrack)
                                                AppRouter.shared.showToast("Загрузка началась", icon: "arrow.down.circle.fill")
                                            }
                                        )
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, Metrics.screenPadding)
                    }
                }
            }
        }
    }
}

// MARK: - Список треков страницы

struct MusicTrackList: View {
    let tracks: [YouTubeTrack]
    /// Общая обложка (у альбома — обложка альбома)
    var cover: ArtworkKey? = nil
    var showsNumbers = false
    var albumArtist = ""
    /// Вызывается, когда на экране появился последний трек (для подгрузки следующей страницы)
    var onReachEnd: (() -> Void)? = nil

    @ObservedObject private var status = PlaybackStatus.shared

    var body: some View {
        let queue = tracks.map { $0.playerTrack() }

        LazyVStack(spacing: 2) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                row(track, playerTrack: queue[index], index: index, queue: queue)
            }
        }
    }

    private func row(_ track: YouTubeTrack, playerTrack: PlayerTrack, index: Int, queue: [PlayerTrack]) -> some View {
        let display = track.display
        var subtitle = display.artist
        if track.duration > 0 {
            let time = Formatters.time(Double(track.duration))
            subtitle = (display.artist.isEmpty || display.artist == albumArtist) ? time : "\(display.artist) · \(time)"
        }

        return Button {
            HapticManager.shared.triggerImpact(style: .medium)
            TrackActions.playOrToggle(playerTrack, in: queue)
        } label: {
            TrackRow(
                artwork: cover ?? track.artworkKey,
                title: display.title,
                subtitle: subtitle,
                isCurrent: status.isCurrent(track.id),
                isPlaying: status.isPlayingTrack(track.id),
                number: showsNumbers ? index + 1 : nil,
                song: track
            ) {
                HStack(spacing: 0) {
                    FavoriteButton(track: playerTrack)
                    LiveDownloadButton(trackID: track.id) {
                        HapticManager.shared.triggerImpact(style: .light)
                        DownloadManager.shared.downloadYouTubeTrack(track)
                    }
                    Menu {
                        menu(for: track, playerTrack: playerTrack)
                    } label: {
                        MoreMenuLabel()
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            menu(for: track, playerTrack: playerTrack)
        }
        .onAppear {
            if track.id == tracks.last?.id {
                onReachEnd?()
            }
        }
    }

    private func menu(for track: YouTubeTrack, playerTrack: PlayerTrack) -> some View {
        let downloads = DownloadManager.shared
        var download: (() -> Void)? = nil
        if !downloads.isDownloaded(trackId: track.id) && downloads.activeDownloads[track.id] == nil {
            download = {
                downloads.downloadYouTubeTrack(track)
                AppRouter.shared.showToast("Загрузка началась", icon: "arrow.down.circle.fill")
            }
        }
        return TrackMenuItems(track: playerTrack, onDownload: download)
    }
}

/// Сердечко: добавить трек в «Избранное» (по умолчанию он ещё и скачивается) или убрать
struct FavoriteButton: View {
    let track: PlayerTrack

    @ObservedObject private var playlists = PlaylistManager.shared

    var body: some View {
        let isFavorite = playlists.isTrackFavorite(trackId: track.id)

        HeartButton(isFavorite: isFavorite) {
            playlists.toggleFavorite(track: track.toPlaylistTrack())
            AppRouter.shared.showToast(
                isFavorite ? "Убрано из избранного" : "Добавлено в избранное",
                icon: isFavorite ? "heart.slash" : "heart.fill"
            )
        }
    }
}

/// Кнопка ♥ в строке песни
struct HeartButton: View {
    let isFavorite: Bool
    let action: () -> Void

    @Environment(\.accent) private var accent

    var body: some View {
        Button {
            HapticManager.shared.triggerImpact(style: .light)
            action()
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(isFavorite ? accent : Palette.textSecondary)
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "Убрать из избранного" : "В избранное")
    }
}

// MARK: - Страница альбома или плейлиста

struct MusicCollectionView: View {
    let seed: MusicItem

    @StateObject private var model: MusicPageModel
    @ObservedObject private var saved = SavedAlbumsManager.shared
    @Environment(\.accent) private var accent
    @State private var palette: ArtworkPalette? = nil
    /// Официальный альбом с тем же названием — для плейлистов каналов, которые выглядят как альбом
    @State private var officialAlbum: MusicItem? = nil
    /// Описание, дата выхода и лейбл из Apple Music
    @State private var appleAlbum: AppleMusicAlbumInfo? = nil
    @State private var albumLookupID = ""

    init(seed: MusicItem) {
        self.seed = seed
        _model = StateObject(wrappedValue: MusicPageModel(browseId: seed.id))
    }

    /// Цвет страницы — из обложки альбома
    private var pagePalette: ArtworkPalette? {
        palette ?? ArtworkColor.initialPalette(for: coverKey)
    }

    private var savedCollection: SavedCollection? {
        saved.collection(id: seed.id)
    }

    private var tracks: [YouTubeTrack] {
        if let page = model.page, !page.tracks.isEmpty {
            return page.tracks
        }
        return savedCollection?.youTubeTracks ?? []
    }

    private var title: String {
        if let title = model.page?.title, !title.isEmpty { return title }
        return savedCollection?.title ?? seed.title
    }

    private var artistName: String {
        if let artist = model.page?.artist, !artist.isEmpty { return artist }
        if let artist = savedCollection?.artist, !artist.isEmpty { return artist }
        return seed.artist
    }

    private var isAlbum: Bool {
        (model.page?.kind ?? seed.kind) != .playlist
    }

    private var coverKey: ArtworkKey {
        ArtworkKey(
            id: seed.id,
            title: title,
            localCoverURL: savedCollection?.localCoverURL,
            youTubeID: nil,
            remoteURL: model.page?.coverURL ?? seed.thumbnailURL ?? savedCollection?.coverURL
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                header

                if !tracks.isEmpty {
                    actions
                }

                if let album = officialAlbum {
                    officialAlbumBanner(album)
                }

                content
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .artworkAccent(pagePalette)
        .background(AppBackground(palette: pagePalette))
        .appNavigationBar(title: "")
        .task {
            await model.load()
        }
        .task(id: model.page?.browseId ?? "") {
            await findOfficialAlbum()
            await loadAppleMusicAlbum()
        }
    }

    // MARK: Apple Music

    private func loadAppleMusicAlbum() async {
        guard isAlbum, AppleMusicCatalog.isActive, !title.isEmpty, model.page != nil else { return }
        let info = await AppleMusicCatalog.shared.album(title: title, artist: artistName)
        withAnimation(.easeOut(duration: 0.3)) {
            appleAlbum = info
        }
    }

    private func appleMusicCard(_ info: AppleMusicAlbumInfo) -> some View {
        var facts: [String] = []
        if let date = info.releaseDate {
            facts.append(Self.releaseFormatter.string(from: date))
        }
        if info.trackCount > 0 {
            facts.append(Formatters.tracks(info.trackCount))
        }
        if let genre = info.genre, !genre.isEmpty {
            facts.append(genre)
        }
        if let label = info.recordLabel, !label.isEmpty {
            facts.append(label)
        }

        return VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: "Об альбоме · Apple Music", color: accent)
            if let notes = info.notes, !notes.isEmpty {
                Text(notes)
                    .font(.appBody)
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(10)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !facts.isEmpty {
                Text(facts.joined(separator: " · "))
                    .font(.appCaption)
                    .foregroundColor(Palette.textSecondary)
            }
            if let copyright = info.copyright, !copyright.isEmpty {
                Text(copyright)
                    .font(.system(size: 11))
                    .foregroundColor(Palette.textTertiary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(cornerRadius: 22)
        .padding(.horizontal, Metrics.screenPadding)
    }

    private static let releaseFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM yyyy"
        return formatter
    }()

    // MARK: Официальный альбом

    /// Карточка-подсказка: это плейлист канала, а полный альбом — вот он
    private func officialAlbumBanner(_ album: MusicItem) -> some View {
        NavigationLink {
            MusicCollectionView(seed: album)
        } label: {
            HStack(spacing: 12) {
                FramedArtwork(artwork: album.artworkKey, cornerRadius: 12, maxPixel: 170, mat: 0, glowRadius: 8, glowOpacity: 0.6)
                    .frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 3) {
                    Eyebrow(text: "Официальный альбом", color: accent)
                    Text(album.title)
                        .font(.appRowTitle)
                        .foregroundColor(Palette.textPrimary)
                        .lineLimit(1)
                    Text("Это плейлист канала — в альбоме все песни")
                        .font(.appCaption)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Palette.textTertiary)
            }
            .padding(12)
            .glass(cornerRadius: 20)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
        .padding(.horizontal, Metrics.screenPadding)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// Для плейлиста ищет официальный альбом того же исполнителя с тем же названием
    private func findOfficialAlbum() async {
        guard let page = model.page, page.kind == .playlist, albumLookupID != page.browseId else { return }
        let wanted = Self.normalized(page.title)
        guard wanted.count >= 3 else { return }
        albumLookupID = page.browseId

        let artist = Self.mainArtist(of: page.tracks) ?? page.artist
        let query = artist.isEmpty ? page.title : "\(page.title) \(artist)"
        guard let result = await YouTubeMusicAPI.search(query: query, scope: .albums) else { return }

        let wantedArtist = Self.normalized(artist)
        let match = result.items.first { item in
            let candidate = Self.normalized(item.title)
            guard candidate.count >= 3,
                  candidate == wanted || candidate.hasPrefix(wanted) || wanted.hasPrefix(candidate) else { return false }
            guard !wantedArtist.isEmpty else { return true }
            let itemArtist = Self.normalized(item.artist)
            let itemLine = Self.normalized(item.artist + " " + item.subtitle)
            return itemLine.contains(wantedArtist) || (!itemArtist.isEmpty && wantedArtist.contains(itemArtist))
        }
        withAnimation(.easeOut(duration: 0.3)) {
            officialAlbum = match
        }
    }

    /// Самый частый исполнитель треков (у плейлиста канала «автор» — это канал, а не исполнитель)
    private static func mainArtist(of tracks: [YouTubeTrack]) -> String? {
        var counts: [String: Int] = [:]
        for track in tracks {
            let name = track.display.artist
            if !name.isEmpty {
                counts[name, default: 0] += 1
            }
        }
        return counts.max { $0.value < $1.value }?.key
    }

    /// Строка без регистра, пробелов и знаков — для сравнения названий
    private static func normalized(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.lowercased().unicodeScalars where CharacterSet.alphanumerics.contains(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    // MARK: Шапка

    private var header: some View {
        let key = coverKey

        return VStack(spacing: 16) {
            // Обложка в рамке с паспарту в тон и свечением из самой обложки
            FramedArtwork(
                artwork: key,
                cornerRadius: 18,
                maxPixel: 700,
                mat: 10,
                glowRadius: 26,
                onPalette: { loaded in
                    if loaded != palette {
                        withAnimation(.easeInOut(duration: 0.5)) { palette = loaded }
                    }
                }
            )
            .frame(width: 240, height: 240)

            VStack(spacing: 6) {
                let eyebrow = eyebrowText
                if !eyebrow.isEmpty {
                    Eyebrow(text: eyebrow, color: (pagePalette?.ink ?? Palette.textSecondary).opacity(0.8))
                }

                Text(title)
                    .font(.appHeroTitle)
                    .foregroundColor(Palette.textPrimary)
                    .multilineTextAlignment(.center)

                artistLine

                let detail = detailText
                if !detail.isEmpty {
                    Text(detail)
                        .font(.appCaption)
                        .foregroundColor(Palette.textTertiary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 2)
                }
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, Metrics.screenPadding)
    }

    @ViewBuilder
    private var artistLine: some View {
        if !artistName.isEmpty {
            if let artistID = model.page?.artistBrowseId ?? savedCollection?.artistBrowseId {
                NavigationLink {
                    MusicArtistView(
                        seed: MusicItem(
                            kind: .artist,
                            id: artistID,
                            title: artistName,
                            subtitle: "",
                            artist: artistName,
                            thumbnailURL: nil,
                            duration: 0
                        )
                    )
                } label: {
                    HStack(spacing: 4) {
                        Text(artistName)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(pagePalette?.ink ?? Palette.textSecondary)
                }
                .buttonStyle(.plain)
            } else {
                Text(artistName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(pagePalette?.ink ?? Palette.textSecondary)
            }
        }
    }

    /// «АЛЬБОМ • 2001» — тип и год над названием
    private var eyebrowText: String {
        let subtitle = model.page?.subtitle ?? savedCollection?.subtitle ?? seed.subtitle
        // Исполнитель уже показан отдельной строкой
        let cleaned = subtitle
            .components(separatedBy: " • ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != artistName }
            .joined(separator: " • ")
        if !cleaned.isEmpty { return cleaned }
        return isAlbum ? "Альбом" : "Плейлист"
    }

    /// «11 треков • 45 минут»
    private var detailText: String {
        if let detail = model.page?.detail, !detail.isEmpty {
            return detail
        }
        return tracks.isEmpty ? "" : Formatters.tracks(tracks.count)
    }

    // MARK: Кнопки

    private var actions: some View {
        let queue = tracks.map { $0.playerTrack() }
        let isSaved = savedCollection != nil

        return VStack(spacing: 12) {
            PlayShuffleButtons {
                AudioPlayerManager.shared.playInOrder(queue)
            } onShuffle: {
                AudioPlayerManager.shared.playShuffled(queue)
            }

            HStack(spacing: 12) {
                Button {
                    toggleSaved()
                } label: {
                    Label(isSaved ? "В медиатеке" : "В медиатеку", systemImage: isSaved ? "checkmark" : "plus")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
                .disabled(!isSaved && model.page == nil)

                Button {
                    downloadAll()
                } label: {
                    Label("Скачать всё", systemImage: "arrow.down.circle")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }
        }
        .padding(.horizontal, Metrics.screenPadding)
    }

    private func toggleSaved() {
        if saved.isSaved(seed.id) {
            saved.remove(id: seed.id)
            HapticManager.shared.triggerImpact(style: .light)
            AppRouter.shared.showToast("Убрано из медиатеки", icon: "minus.circle.fill")
        } else if let page = model.page {
            saved.save(page: page, fallback: seed)
            HapticManager.shared.triggerNotification(type: .success)
            AppRouter.shared.showToast(
                isAlbum ? "Альбом добавлен в медиатеку" : "Плейлист добавлен в медиатеку",
                icon: "checkmark.circle.fill"
            )
        }
    }

    private func downloadAll() {
        let downloads = DownloadManager.shared
        var started = 0
        for track in tracks where !downloads.isDownloaded(trackId: track.id) && downloads.activeDownloads[track.id] == nil {
            downloads.downloadYouTubeTrack(track)
            started += 1
        }
        TrackActions.announceDownloads(started: started, inProgress: tracks.contains { downloads.activeDownloads[$0.id] != nil })
    }

    // MARK: Содержимое

    @ViewBuilder
    private var content: some View {
        if tracks.isEmpty {
            if model.isLoading || (model.page == nil && !model.failed) {
                HStack {
                    Spacer()
                    ProgressView()
                        .padding(.vertical, 40)
                    Spacer()
                }
            } else {
                EmptyStateView(
                    icon: model.isClosed ? "lock" : "wifi.exclamationmark",
                    title: model.isClosed ? "Плейлист закрыт или удалён" : "Не получилось загрузить",
                    message: model.isClosed
                        ? "Если он ваш, включите для него в YouTube «Доступ по ссылке» и нажмите «Повторить»."
                        : "Проверьте интернет и попробуйте ещё раз.",
                    actionTitle: "Повторить"
                ) {
                    Task { await model.load(force: true) }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 26) {
                MusicTrackList(
                    tracks: tracks,
                    cover: isAlbum ? coverKey : nil,
                    showsNumbers: isAlbum,
                    albumArtist: artistName
                )
                .padding(.horizontal, Metrics.screenPadding)

                if let description = model.page?.description, !description.isEmpty {
                    Text(description)
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(6)
                        .padding(.horizontal, Metrics.screenPadding)
                }

                if let info = appleAlbum {
                    appleMusicCard(info)
                }

                if let sections = model.page?.sections, !sections.isEmpty {
                    MusicSectionsView(sections: sections)
                }
            }
        }
    }
}

// MARK: - Страница исполнителя

struct MusicArtistView: View {
    let seed: MusicItem

    @StateObject private var model: MusicPageModel
    @State private var showsAllSongs = false
    @State private var palette: ArtworkPalette? = nil

    init(seed: MusicItem) {
        self.seed = seed
        _model = StateObject(wrappedValue: MusicPageModel(browseId: seed.id))
    }

    private var pagePalette: ArtworkPalette? {
        palette ?? ArtworkColor.initialPalette(for: coverKey)
    }

    private var name: String {
        if let title = model.page?.title, !title.isEmpty { return title }
        return seed.title
    }

    private var coverKey: ArtworkKey {
        ArtworkKey(
            id: seed.id,
            title: name,
            localCoverURL: nil,
            youTubeID: nil,
            remoteURL: model.page?.coverURL ?? seed.thumbnailURL
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                header

                if let page = model.page {
                    loaded(page)
                } else if model.failed {
                    EmptyStateView(
                        icon: "wifi.exclamationmark",
                        title: "Не получилось загрузить",
                        message: "Проверьте интернет и попробуйте ещё раз.",
                        actionTitle: "Повторить"
                    ) {
                        Task { await model.load(force: true) }
                    }
                } else {
                    HStack {
                        Spacer()
                        ProgressView()
                            .padding(.vertical, 40)
                        Spacer()
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .artworkAccent(pagePalette)
        .background(AppBackground(palette: pagePalette))
        .appNavigationBar(title: "")
        .task {
            await model.load()
        }
    }

    private var header: some View {
        let key = coverKey

        return VStack(spacing: 16) {
            // Обложка в рамке с паспарту в тон и свечением из самой обложки
            FramedArtwork(
                artwork: key,
                cornerRadius: 100,
                maxPixel: 500,
                symbol: "music.mic",
                mat: 8,
                glowRadius: 24,
                onPalette: { loaded in
                    if loaded != palette {
                        withAnimation(.easeInOut(duration: 0.5)) { palette = loaded }
                    }
                }
            )
            .frame(width: 200, height: 200)

            VStack(spacing: 6) {
                Eyebrow(text: "Исполнитель", color: (pagePalette?.ink ?? Palette.textSecondary).opacity(0.8))
                Text(name)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundColor(Palette.textPrimary)
                    .multilineTextAlignment(.center)
                if let subtitle = model.page?.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.appCaption)
                        .foregroundColor(Palette.textTertiary)
                }
            }
        }
        .padding(.top, 8)
        .padding(.horizontal, Metrics.screenPadding)
    }

    /// Все видео этого же исполнителя или лейбла с обычного YouTube
    @ViewBuilder
    private var channelLink: some View {
        if seed.id.hasPrefix("UC") {
            NavigationLink {
                YouTubeChannelView(
                    seed: MusicItem(
                        kind: .channel,
                        id: seed.id,
                        title: name,
                        subtitle: "",
                        artist: name,
                        thumbnailURL: model.page?.coverURL ?? seed.thumbnailURL,
                        duration: 0
                    )
                )
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.rectangle.on.rectangle")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Все видео канала")
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Palette.textTertiary)
                }
                .foregroundColor(Palette.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surfaceStrong))
                .padding(.horizontal, Metrics.screenPadding)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func loaded(_ page: MusicPage) -> some View {
        let queue = page.tracks.map { $0.playerTrack() }

        if !page.tracks.isEmpty {
            PlayShuffleButtons {
                AudioPlayerManager.shared.playInOrder(queue)
            } onShuffle: {
                AudioPlayerManager.shared.playShuffled(queue)
            }
            .padding(.horizontal, Metrics.screenPadding)

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(
                    title: "Популярные песни",
                    actionTitle: page.tracks.count > 5 ? (showsAllSongs ? "Свернуть" : "Все") : nil
                ) {
                    withAnimation { showsAllSongs.toggle() }
                }
                MusicTrackList(
                    tracks: showsAllSongs ? page.tracks : Array(page.tracks.prefix(5)),
                    albumArtist: name
                )
                .padding(.horizontal, Metrics.screenPadding)
            }
        }

        if AppleMusicAccess.shared.isAuthorized {
            FollowByNameButton(name: name)
                .frame(maxWidth: .infinity)
        }

        channelLink

        let similarSections = page.sections.filter { $0.isSimilarArtists }
        let mainSections = page.sections.filter { !$0.isSimilarArtists }

        if !mainSections.isEmpty {
            MusicSectionsView(sections: mainSections)
        }

        if !page.description.isEmpty {
            Text(page.description)
                .font(.appSubheadline)
                .foregroundColor(Palette.textSecondary)
                .lineLimit(8)
                .padding(.horizontal, Metrics.screenPadding)
        }

        // В самом низу — похожие исполнители
        if !similarSections.isEmpty {
            MusicSectionsView(sections: similarSections)
        }

        if page.tracks.isEmpty && page.sections.isEmpty {
            EmptyStateView(
                icon: "music.mic",
                title: "Пока пусто",
                message: "У этого исполнителя нет доступной музыки."
            )
        }
    }
}

// MARK: - Новинки

/// Новые альбомы YouTube Music
struct NewReleasesView: View {
    @StateObject private var model = MusicPageModel(browseId: "FEmusic_new_releases_albums")

    private var items: [MusicItem] {
        var seen = Set<String>()
        var result: [MusicItem] = []
        for section in model.page?.sections ?? [] {
            for item in section.items where item.kind == .album && seen.insert(item.id).inserted {
                result.append(item)
            }
        }
        return result
    }

    var body: some View {
        Group {
            if items.isEmpty {
                if model.failed {
                    EmptyStateView(
                        icon: "wifi.exclamationmark",
                        title: "Не получилось загрузить",
                        message: "Проверьте интернет и попробуйте ещё раз.",
                        actionTitle: "Повторить"
                    ) {
                        Task { await model.load(force: true) }
                    }
                } else {
                    HStack {
                        Spacer()
                        ProgressView()
                            .padding(.vertical, 40)
                        Spacer()
                    }
                }
            } else {
                let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Новые альбомы", subtitle: "YouTube Music")
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                        ForEach(items) { item in
                            MusicItemLink(item: item) {
                                MusicItemCard(item: item, width: 156)
                            }
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                }
            }
        }
        .task {
            await model.load()
        }
    }
}
