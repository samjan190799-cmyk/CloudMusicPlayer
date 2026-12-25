import SwiftUI
import MusicKit

// MARK: - Строка песни

/// Песня Apple Music: название, исполнитель и обложка из Apple Music, звук — из YouTube
struct AppleSongRow: View {
    let song: AppleSong
    var number: Int? = nil
    var subtitle: String? = nil
    let onPlay: () -> Void

    @ObservedObject private var playback = AppleSongPlayback.shared
    @ObservedObject private var status = PlaybackStatus.shared

    var body: some View {
        let youTubeID = playback.youTubeID(for: song)
        let line = subtitle ?? (song.durationSeconds > 0
            ? "\(song.artist) · \(Formatters.time(Double(song.durationSeconds)))"
            : song.artist)

        Button(action: onPlay) {
            TrackRow(
                artwork: song.artworkKey,
                title: song.title,
                subtitle: line,
                isCurrent: youTubeID.map(status.isCurrent) ?? false,
                isPlaying: youTubeID.map(status.isPlayingTrack) ?? false,
                number: number,
                song: song
            ) {
                HStack(spacing: 0) {
                    AppleSongDownloadButton(song: song)
                    Menu {
                        AppleSongMenu(song: song)
                    } label: {
                        MoreMenuLabel()
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            AppleSongMenu(song: song)
        }
    }
}

/// Загрузка песни в строке: пока её пара на YouTube ищется — индикатор
struct AppleSongDownloadButton: View {
    let song: AppleSong

    @ObservedObject private var playback = AppleSongPlayback.shared

    var body: some View {
        if let track = playback.resolved[song.id] {
            // Свой файл и музыка с iPhone уже здесь — качать нечего
            if TrackActions.isDownloadable(playback.playerTrack(for: track)) {
                LiveDownloadButton(trackID: track.id) {
                    HapticManager.shared.triggerImpact(style: .light)
                    DownloadManager.shared.downloadYouTubeTrack(track)
                }
            }
        } else if playback.resolving.contains(song.id) {
            ProgressView()
                .frame(width: 34, height: 44)
        } else {
            DownloadStatusButton(
                status: .notDownloaded,
                onDownload: {
                    HapticManager.shared.triggerImpact(style: .light)
                    playback.download(song)
                },
                onCancel: {}
            )
        }
    }
}

/// ♥ песни в строке: горит сразу, даже если её пара на YouTube ещё ищется
struct AppleSongFavoriteButton: View {
    let song: AppleSong

    @ObservedObject private var playback = AppleSongPlayback.shared
    @ObservedObject private var playlists = PlaylistManager.shared

    var body: some View {
        HeartButton(isFavorite: playback.isFavorite(song)) {
            playback.toggleFavorite(song)
        }
    }
}

/// Меню песни Apple Music; если пара на YouTube ещё не найдена — найдём по нажатию
struct AppleSongMenu: View {
    let song: AppleSong

    @ObservedObject private var playback = AppleSongPlayback.shared

    var body: some View {
        if let track = playback.resolved[song.id] {
            let playerTrack = playback.playerTrack(for: track)
            let download: (() -> Void)? = TrackActions.canDownload(playerTrack) ? {
                DownloadManager.shared.downloadYouTubeTrack(track)
                AppRouter.shared.showToast("Загрузка началась", icon: "arrow.down.circle.fill")
            } : nil
            TrackMenuItems(track: playerTrack, onDownload: download)
        } else {
            Button {
                playback.play([song], at: 0)
            } label: {
                Label("Слушать", systemImage: "play.fill")
            }
            Button {
                playback.withPlayerTrack(song) { track in
                    AudioPlayerManager.shared.playNext(track)
                    AppRouter.shared.showToast("Сыграет следующим", icon: "text.insert")
                }
            } label: {
                Label("Играть следующим", systemImage: "text.insert")
            }
            if SimilarSeed.canSearch(artist: song.artist) {
                Button {
                    AppRouter.shared.showSimilar(SimilarSeed(song))
                } label: {
                    Label("Искать похожую", systemImage: "wand.and.stars")
                }
            }
            Button {
                playback.toggleFavorite(song)
            } label: {
                if playback.isFavorite(song) {
                    Label("Убрать из избранного", systemImage: "heart.slash")
                } else {
                    Label("В избранное", systemImage: "heart")
                }
            }
            RemoveDislikeButton(song: song)
            Button {
                playback.withPlayerTrack(song) { track in
                    AppRouter.shared.addToPlaylist(track.toPlaylistTrack())
                }
            } label: {
                Label("Добавить в плейлист", systemImage: "text.badge.plus")
            }
            Button {
                SongSharing.share(song)
            } label: {
                Label("Поделиться", systemImage: "square.and.arrow.up")
            }
            Button {
                playback.download(song)
            } label: {
                Label("Скачать", systemImage: "arrow.down.circle")
            }
        }
    }
}

/// Список песен: нажатие играет весь список с этой песни
struct AppleSongList: View {
    let songs: [AppleSong]
    var numbered: Bool = false
    /// Номер трека в альбоме вместо порядкового номера
    var useTrackNumbers: Bool = false

    var body: some View {
        LazyVStack(spacing: 2) {
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                AppleSongRow(
                    song: song,
                    number: numbered ? (useTrackNumbers ? (song.trackNumber ?? index + 1) : index + 1) : nil
                ) {
                    AppleSongPlayback.shared.play(songs, at: index)
                }
            }
        }
        .padding(.horizontal, Metrics.screenPadding)
    }
}

// MARK: - Карточки

struct AppleAlbumCard: View {
    let album: AppleAlbumItem
    var width: CGFloat = 150
    var showsArtist: Bool = true

    var body: some View {
        NavigationLink {
            AppleAlbumView(seed: album)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                FramedArtwork(artwork: album.artworkKey, cornerRadius: 18, maxPixel: 400, symbol: "square.stack", glowRadius: 10)
                    .frame(width: width, height: width)
                VStack(alignment: .leading, spacing: 1) {
                    Text(album.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Palette.textPrimary)
                        .lineLimit(1)
                    Text(showsArtist ? album.artist : album.subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .frame(width: width, alignment: .leading)
        }
        .buttonStyle(PressableButtonStyle())
    }
}

struct AppleArtistCircle: View {
    let artist: AppleArtistItem
    var size: CGFloat = 112

    var body: some View {
        NavigationLink {
            AppleArtistView(seed: artist)
        } label: {
            VStack(spacing: 8) {
                FramedArtwork(artwork: artist.artworkKey, cornerRadius: size / 2, maxPixel: 300, symbol: "music.mic", mat: 0, glowRadius: 10)
                    .frame(width: size, height: size)
                Text(artist.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(1)
            }
            .frame(width: size)
        }
        .buttonStyle(PressableButtonStyle())
    }
}

struct ApplePlaylistCard: View {
    let playlist: ApplePlaylistItem
    var width: CGFloat = 150

    var body: some View {
        NavigationLink {
            ApplePlaylistView(seed: playlist)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                FramedArtwork(artwork: playlist.artworkKey, cornerRadius: 18, maxPixel: 400, symbol: "music.note.list", glowRadius: 10)
                    .frame(width: width, height: width)
                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Palette.textPrimary)
                        .lineLimit(1)
                    Text(playlist.curator)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .frame(width: width, alignment: .leading)
        }
        .buttonStyle(PressableButtonStyle())
    }
}

/// Горизонтальная лента карточек с заголовком
struct AppleCarousel<Item: Identifiable, Card: View>: View {
    let title: String
    var subtitle: String? = nil
    let items: [Item]
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    @ViewBuilder let card: (Item) -> Card

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: title, subtitle: subtitle, actionTitle: actionTitle, action: action)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            card(item)
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                }
            }
        }
    }
}

// MARK: - Общие куски страниц

private struct ApplePageLoading: View {
    var body: some View {
        HStack {
            Spacer()
            ProgressView()
                .padding(.vertical, 60)
            Spacer()
        }
    }
}

private struct ApplePageHeader: View {
    let artwork: ArtworkKey
    let round: Bool
    let eyebrow: String
    let title: String
    let subtitle: String
    let detail: String
    @Binding var palette: ArtworkPalette?

    var body: some View {
        VStack(spacing: 16) {
            // Обложка в рамке с паспарту в тон и свечением из самой обложки
            FramedArtwork(
                artwork: artwork,
                cornerRadius: round ? 115 : 22,
                maxPixel: 700,
                symbol: round ? "music.mic" : "square.stack",
                mat: 10,
                glowRadius: 26,
                onPalette: { loaded in
                    if loaded != palette {
                        withAnimation(.easeInOut(duration: 0.5)) { palette = loaded }
                    }
                }
            )
            .frame(width: 230, height: 230)

            VStack(spacing: 6) {
                Eyebrow(text: eyebrow, color: (palette?.ink ?? Palette.textSecondary).opacity(0.8))
                Text(title)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(Palette.textPrimary)
                    .multilineTextAlignment(.center)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(palette?.accent ?? Palette.textSecondary)
                        .multilineTextAlignment(.center)
                }
                if !detail.isEmpty {
                    Text(detail)
                        .font(.appCaption)
                        .foregroundColor(Palette.textTertiary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
        .padding(.top, 8)
    }
}

private struct AppleNotesCard: View {
    let title: String
    let text: String
    var footer: String? = nil
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: title, color: accent)
            Text(text)
                .font(.appBody)
                .foregroundColor(Palette.textPrimary)
                .lineLimit(12)
                .fixedSize(horizontal: false, vertical: true)
            if let footer = footer, !footer.isEmpty {
                Text(footer)
                    .font(.system(size: 11))
                    .foregroundColor(Palette.textTertiary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(cornerRadius: 22)
        .padding(.horizontal, Metrics.screenPadding)
    }
}

private func pageError(title: String = "Не получилось загрузить", retry: @escaping () -> Void) -> some View {
    EmptyStateView(
        icon: "wifi.exclamationmark",
        title: title,
        message: "Apple Music не ответил. Проверьте интернет и попробуйте ещё раз.",
        actionTitle: "Повторить",
        action: retry
    )
}

// MARK: - Альбом

struct AppleAlbumView: View {
    let seed: AppleAlbumItem

    @ObservedObject private var saved = SavedAlbumsManager.shared
    @State private var loaded: AppleAlbumDetail? = nil
    @State private var failed = false
    @State private var palette: ArtworkPalette? = nil

    /// Пока страница грузится — недавно открытая или сохранённая в медиатеке
    private var detail: AppleAlbumDetail? {
        loaded ?? AppleCatalog.recentAlbums.page(seed.id) ?? savedDetail
    }

    private var pagePalette: ArtworkPalette? {
        palette ?? ArtworkColor.initialPalette(for: seed.artworkKey)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                let detail = self.detail
                let item = detail?.item ?? seed
                ApplePageHeader(
                    artwork: seed.artworkKey,
                    round: false,
                    eyebrow: item.isSingle ? "Сингл" : "Альбом",
                    title: item.title,
                    subtitle: item.artist,
                    detail: detailLine(detail),
                    palette: $palette
                )

                if let detail = detail {
                    VStack(spacing: 12) {
                        PlayShuffleButtons {
                            AppleSongPlayback.shared.playFromStart(detail.songs)
                        } onShuffle: {
                            AppleSongPlayback.shared.shuffle(detail.songs)
                        }
                        AppleCollectionActions(isSaved: saved.isSaved(savedKey)) {
                            toggleSaved(detail)
                        } onDownload: {
                            AppleSongPlayback.shared.downloadAll(detail.songs)
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)

                    AppleSongList(songs: detail.songs, numbered: true, useTrackNumbers: true)

                    if let notes = detail.notes, !notes.isEmpty {
                        AppleNotesCard(title: "Об альбоме · Apple Music", text: notes, footer: detail.copyright)
                    } else if let copyright = detail.copyright, !copyright.isEmpty {
                        Text(copyright)
                            .font(.system(size: 11))
                            .foregroundColor(Palette.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Metrics.screenPadding)
                    }

                    if let artistID = detail.artistID {
                        NavigationLink {
                            AppleArtistView(seed: AppleArtistItem(id: artistID, name: item.artist, artworkTemplate: nil))
                        } label: {
                            HStack {
                                Image(systemName: "music.mic")
                                Text("Все альбомы \(item.artist)")
                                    .font(.system(size: 15, weight: .semibold))
                                    .lineLimit(1)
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
                } else if failed {
                    pageError { Task { await load() } }
                } else {
                    ApplePageLoading()
                }
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .artworkAccent(pagePalette)
        .background(AppBackground(palette: pagePalette))
        .appNavigationBar(title: "")
        .task {
            await load()
        }
    }

    private func detailLine(_ detail: AppleAlbumDetail?) -> String {
        var parts: [String] = []
        if let date = detail?.releaseDate ?? seed.year.flatMap({ DateComponents(calendar: .current, year: $0).date }) {
            parts.append(String(Calendar.current.component(.year, from: date)))
        }
        if let genre = detail?.genre, !genre.isEmpty { parts.append(genre) }
        if let songs = detail?.songs, !songs.isEmpty {
            parts.append(Formatters.tracks(songs.count))
            let total = songs.reduce(0) { $0 + $1.durationSeconds }
            if total > 0 { parts.append(Formatters.longDuration(Double(total))) }
        }
        return parts.joined(separator: " · ")
    }

    private var savedKey: String {
        SavedAlbumsManager.appleAlbumKey(seed.id)
    }

    private func toggleSaved(_ detail: AppleAlbumDetail) {
        if saved.isSaved(savedKey) {
            saved.remove(id: savedKey)
            HapticManager.shared.triggerImpact(style: .light)
            AppRouter.shared.showToast("Убрано из медиатеки", icon: "minus.circle.fill")
        } else {
            saved.saveApple(album: detail)
            HapticManager.shared.triggerNotification(type: .success)
            AppRouter.shared.showToast(detail.item.isSingle ? "Сингл добавлен в медиатеку" : "Альбом добавлен в медиатеку", icon: "checkmark.circle.fill")
        }
    }

    private func load() async {
        failed = false
        // Что показали, то и держим: сохранённый альбом могут убрать из медиатеки прямо здесь
        if loaded == nil { loaded = detail }
        let shown = loaded?.songs
        // Песни уже на экране — звук для них ищем, не дожидаясь ответа Apple Music
        if let shown = shown { AppleSongPlayback.shared.prefetch(shown) }
        guard !AppleCatalog.recentAlbums.isFresh(seed.id) else { return }

        guard let answer = try? await AppleCatalog.album(id: seed.id) else {
            // Страницу закрыли, не дождавшись, — это не ошибка
            failed = loaded == nil && !Task.isCancelled
            return
        }
        AppleCatalog.recentAlbums.keep(answer, for: seed.id)
        loaded = answer
        if answer.songs != shown { AppleSongPlayback.shared.prefetch(answer.songs) }
        // Альбом в медиатеке — обновим сохранённый состав (переиздания, бонус-треки)
        if saved.isSaved(savedKey) { saved.saveApple(album: answer) }
    }

    /// Сохранённый состав альбома (без сети)
    private var savedDetail: AppleAlbumDetail? {
        guard let collection = saved.collection(id: savedKey), let songs = collection.appleSongs, !songs.isEmpty,
              let item = collection.appleAlbumItem else { return nil }
        return AppleAlbumDetail(item: item, songs: songs, artistID: nil, genre: nil, releaseDate: nil,
                                recordLabel: nil, copyright: nil, notes: nil)
    }
}

/// «В медиатеку» и «Скачать всё» для альбома и плейлиста Apple Music
struct AppleCollectionActions: View {
    let isSaved: Bool
    let onToggleSaved: () -> Void
    let onDownload: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggleSaved) {
                Label(isSaved ? "В медиатеке" : "В медиатеку", systemImage: isSaved ? "checkmark" : "plus")
            }
            .buttonStyle(SecondaryCapsuleButtonStyle())

            Button(action: onDownload) {
                Label("Скачать всё", systemImage: "arrow.down.circle")
            }
            .buttonStyle(SecondaryCapsuleButtonStyle())
        }
    }
}

/// Страница сохранённого альбома или плейлиста: Apple Music или YouTube Music
struct SavedCollectionDestination: View {
    let collection: SavedCollection

    var body: some View {
        if let album = collection.appleAlbumItem {
            AppleAlbumView(seed: album)
        } else if let playlist = collection.applePlaylistItem {
            ApplePlaylistView(seed: playlist)
        } else {
            MusicCollectionView(seed: collection.musicItem)
        }
    }
}

// MARK: - Исполнитель

struct AppleArtistView: View {
    let seed: AppleArtistItem

    @State private var loaded: AppleArtistPage? = nil
    @State private var failed = false
    @State private var palette: ArtworkPalette? = nil
    @State private var showAllSongs = false

    /// Пока страница грузится — какой её видели недавно
    private var page: AppleArtistPage {
        loaded ?? AppleCatalog.recentArtists.page(seed.id) ?? AppleArtistPage()
    }

    private var pagePalette: ArtworkPalette? {
        palette ?? ArtworkColor.initialPalette(for: headerKey)
    }

    private var headerKey: ArtworkKey {
        page.detail?.item.artworkKey ?? seed.artworkKey
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                let page = self.page
                let detail = page.detail
                ApplePageHeader(
                    artwork: headerKey,
                    round: true,
                    eyebrow: "Исполнитель",
                    title: detail?.item.name ?? seed.name,
                    subtitle: "",
                    detail: detailLine(detail),
                    palette: $palette
                )
                .frame(maxWidth: .infinity)

                FollowArtistButton(artist: detail?.item ?? seed)
                    .frame(maxWidth: .infinity)

                if let detail = detail {
                    let songs = page.allSongs ?? detail.topSongs
                    if !songs.isEmpty {
                        PlayShuffleButtons {
                            AppleSongPlayback.shared.playFromStart(songs)
                        } onShuffle: {
                            AppleSongPlayback.shared.shuffle(songs)
                        }
                        .padding(.horizontal, Metrics.screenPadding)
                    }

                    // Сверху — дискография
                    AppleCarousel(title: "Альбомы", items: detail.albums) { album in
                        AppleAlbumCard(album: album, showsArtist: false)
                    }
                    AppleCarousel(title: "Синглы и EP", items: detail.singles) { album in
                        AppleAlbumCard(album: album, width: 132, showsArtist: false)
                    }

                    // Снизу — все песни: популярные первыми, дальше со всех альбомов и синглов
                    if !songs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(
                                title: "Все песни",
                                subtitle: page.allSongs == nil && !failed ? "Загружаем всю дискографию…" : Formatters.tracks(songs.count) + " · сначала популярные"
                            )
                            AppleSongList(songs: Array(songs.prefix(showAllSongs ? songs.count : 25)), numbered: true)
                            if songs.count > 25 {
                                Button {
                                    withAnimation { showAllSongs.toggle() }
                                } label: {
                                    Label(showAllSongs ? "Свернуть" : "Показать все \(songs.count)",
                                          systemImage: showAllSongs ? "chevron.up" : "chevron.down")
                                }
                                .buttonStyle(SecondaryCapsuleButtonStyle())
                                .padding(.horizontal, Metrics.screenPadding)
                            }
                        }
                    }
                }
                if failed {
                    pageError(title: detail == nil ? "Не получилось загрузить" : "Загрузилось не всё") { Task { await load() } }
                } else if detail == nil {
                    ApplePageLoading()
                }

                // В самом низу — похожие исполнители
                if detail != nil, !page.similar.isEmpty {
                    AppleCarousel(title: "Похожие артисты", items: page.similar) { artist in
                        AppleArtistCircle(artist: artist)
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
            await load()
        }
        .task(id: seed.id) {
            // Параллельно со страницей: не ждёт загрузки всей дискографии
            guard page.similar.isEmpty else { return }
            let similar = await AppleCatalog.similarArtists(of: seed.id)
            if !similar.isEmpty { show { $0.similar = similar } }
        }
    }

    /// Пришла ещё часть страницы: показываем и запоминаем
    private func show(_ change: (inout AppleArtistPage) -> Void) {
        var next = page
        change(&next)
        loaded = next
        AppleCatalog.recentArtists.keep(next, for: seed.id)
    }

    private func detailLine(_ detail: AppleArtistDetail?) -> String {
        guard let detail = detail else { return "" }
        // Строка на месте сразу, иначе страница дёрнулась бы, когда придёт остальное
        guard detail.isComplete else { return failed ? "Показана не вся дискография" : "Загружаем дискографию…" }
        var parts: [String] = []
        if !detail.albums.isEmpty { parts.append("Альбомов: \(detail.albums.count)") }
        if !detail.singles.isEmpty { parts.append("синглов: \(detail.singles.count)") }
        return parts.joined(separator: ", ")
    }

    private func load() async {
        failed = false
        if loaded == nil { loaded = page }
        let shown = page
        if let songs = shown.detail?.topSongs { AppleSongPlayback.shared.prefetch(Array(songs.prefix(5))) }
        if shown.isComplete, AppleCatalog.recentArtists.isFresh(seed.id) { return }

        guard let detail = try? await AppleCatalog.artist(id: seed.id, onFirst: { first in
            await MainActor.run {
                guard !Task.isCancelled, page.detail == nil else { return }
                show { $0.detail = first }
                AppleSongPlayback.shared.prefetch(Array(first.topSongs.prefix(5)))
            }
        }) else {
            // Страницу закрыли, не дождавшись, — это не ошибка. Не обновилась загруженная раньше — тоже: она вся на месте
            failed = !page.isComplete && !Task.isCancelled
            return
        }
        if page.detail == nil { AppleSongPlayback.shared.prefetch(Array(detail.topSongs.prefix(5))) }
        show { $0.detail = detail }
        let all = await AppleCatalog.allSongs(of: detail)
        // Страницу закрыли — песни пришли не все, догрузим, когда откроют снова
        guard !Task.isCancelled else { return }
        if all.isComplete || !page.isComplete {
            show {
                $0.allSongs = all.songs
                $0.isComplete = all.isComplete
            }
        }
        failed = !page.isComplete
    }
}

// MARK: - Плейлист

struct ApplePlaylistView: View {
    let seed: ApplePlaylistItem

    @ObservedObject private var saved = SavedAlbumsManager.shared
    @State private var loaded: ApplePlaylistDetail? = nil
    @State private var failed = false
    @State private var palette: ArtworkPalette? = nil

    /// Пока страница грузится — недавно открытая или сохранённая в медиатеке
    private var detail: ApplePlaylistDetail? {
        loaded ?? AppleCatalog.recentPlaylists.page(seed.id) ?? savedDetail
    }

    private var pagePalette: ArtworkPalette? {
        palette ?? ArtworkColor.initialPalette(for: seed.artworkKey)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                let detail = self.detail
                ApplePageHeader(
                    artwork: seed.artworkKey,
                    round: false,
                    eyebrow: "Плейлист",
                    title: detail?.item.name ?? seed.name,
                    subtitle: detail?.item.curator ?? seed.curator,
                    detail: detail.map { Formatters.tracks($0.songs.count) } ?? "",
                    palette: $palette
                )

                if let detail = detail {
                    VStack(spacing: 12) {
                        PlayShuffleButtons {
                            AppleSongPlayback.shared.playFromStart(detail.songs)
                        } onShuffle: {
                            AppleSongPlayback.shared.shuffle(detail.songs)
                        }
                        AppleCollectionActions(isSaved: saved.isSaved(savedKey)) {
                            toggleSaved(detail)
                        } onDownload: {
                            AppleSongPlayback.shared.downloadAll(detail.songs)
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)

                    if let notes = detail.notes, !notes.isEmpty {
                        AppleNotesCard(title: "О плейлисте", text: notes)
                    }

                    AppleSongList(songs: detail.songs, numbered: true)
                } else if failed {
                    pageError { Task { await load() } }
                } else {
                    ApplePageLoading()
                }
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .artworkAccent(pagePalette)
        .background(AppBackground(palette: pagePalette))
        .appNavigationBar(title: "")
        .task {
            await load()
        }
    }

    private var savedKey: String {
        SavedAlbumsManager.applePlaylistKey(seed.id)
    }

    private func toggleSaved(_ detail: ApplePlaylistDetail) {
        if saved.isSaved(savedKey) {
            saved.remove(id: savedKey)
            HapticManager.shared.triggerImpact(style: .light)
            AppRouter.shared.showToast("Убрано из медиатеки", icon: "minus.circle.fill")
        } else {
            saved.saveApple(playlist: detail)
            HapticManager.shared.triggerNotification(type: .success)
            AppRouter.shared.showToast("Плейлист добавлен в медиатеку", icon: "checkmark.circle.fill")
        }
    }

    private func load() async {
        failed = false
        // Что показали, то и держим: сохранённый плейлист могут убрать из медиатеки прямо здесь
        if loaded == nil { loaded = detail }
        let shown = loaded.map { Array($0.songs.prefix(8)) }
        // Песни уже на экране — звук для них ищем, не дожидаясь ответа Apple Music
        if let shown = shown { AppleSongPlayback.shared.prefetch(shown) }
        guard !AppleCatalog.recentPlaylists.isFresh(seed.id) else { return }

        guard let answer = try? await AppleCatalog.playlist(id: seed.id) else {
            // Страницу закрыли, не дождавшись, — это не ошибка
            failed = loaded == nil && !Task.isCancelled
            return
        }
        AppleCatalog.recentPlaylists.keep(answer, for: seed.id)
        loaded = answer
        let first = Array(answer.songs.prefix(8))
        if first != shown { AppleSongPlayback.shared.prefetch(first) }
        // Плейлисты Apple обновляются — держим сохранённый состав свежим
        if saved.isSaved(savedKey) { saved.saveApple(playlist: answer) }
    }

    /// Сохранённый состав плейлиста (без сети)
    private var savedDetail: ApplePlaylistDetail? {
        guard let collection = saved.collection(id: savedKey), let songs = collection.appleSongs, !songs.isEmpty,
              let item = collection.applePlaylistItem else { return nil }
        return ApplePlaylistDetail(item: item, songs: songs, notes: nil)
    }
}

// MARK: - Поиск

@MainActor
final class AppleSearchModel: ObservableObject {
    @Published private(set) var results = AppleSearchResults()
    @Published private(set) var isLoading = false
    @Published private(set) var failed = false
    @Published private(set) var query = ""

    private var task: Task<Void, Never>? = nil

    func search(_ term: String, force: Bool = false) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        guard force || trimmed != query || failed else { return }
        query = trimmed
        task?.cancel()
        isLoading = true
        failed = false
        task = Task { [weak self] in
            do {
                let found = try await AppleCatalog.search(trimmed)
                guard !Task.isCancelled else { return }
                self?.results = found
                self?.isLoading = false
                AppleSongPlayback.shared.prefetch(Array(found.songs.prefix(3)))
            } catch {
                guard !Task.isCancelled else { return }
                self?.isLoading = false
                self?.failed = true
            }
        }
    }

    /// Исполнитель, чьё имя совпадает с запросом, — «лучший результат»
    var topArtist: AppleArtistItem? {
        let wanted = AppleMusicCatalog.normalized(query)
        guard !wanted.isEmpty else { return nil }
        return results.artists.first { AppleMusicCatalog.normalized($0.name) == wanted }
            ?? results.artists.first { artist in
                let name = AppleMusicCatalog.normalized(artist.name)
                return !name.isEmpty && (name.hasPrefix(wanted) || wanted.hasPrefix(name))
            }
    }
}

/// Выдача поиска из каталога Apple Music
struct AppleSearchResultsView: View {
    @ObservedObject var model: AppleSearchModel
    let scope: MusicSearchScope
    let onScope: (MusicSearchScope) -> Void

    var body: some View {
        let results = model.results

        VStack(alignment: .leading, spacing: 22) {
            if results.isEmpty {
                if model.isLoading {
                    ApplePageLoading()
                } else if model.failed {
                    pageError { model.search(model.query, force: true) }
                } else if !model.query.isEmpty {
                    EmptyStateView(icon: "magnifyingglass", title: "Ничего не нашли", message: "Попробуйте другой запрос.")
                }
            } else {
                switch scope {
                case .songs:
                    SectionHeader(title: "Песни", subtitle: "Apple Music · играет из YouTube")
                    AppleSongList(songs: results.songs)
                case .albums:
                    grid(results.albums) { AppleAlbumCard(album: $0, width: 156) }
                case .artists:
                    LazyVGrid(columns: artistColumns, spacing: 18) {
                        ForEach(results.artists) { AppleArtistCircle(artist: $0, size: 100) }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                case .playlists:
                    grid(results.playlists) { ApplePlaylistCard(playlist: $0, width: 156) }
                default:
                    allContent(results)
                }
            }
        }
    }

    private var artistColumns: [GridItem] {
        [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
    }

    @ViewBuilder
    private func allContent(_ results: AppleSearchResults) -> some View {
        if let artist = model.topArtist {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Лучший результат", subtitle: "Apple Music")
                NavigationLink {
                    AppleArtistView(seed: artist)
                } label: {
                    HStack(spacing: 14) {
                        ArtworkView(artwork: artist.artworkKey, cornerRadius: 40, maxPixel: 300, symbol: "music.mic")
                            .frame(width: 80, height: 80)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(artist.name)
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(Palette.textPrimary)
                            Text("Исполнитель")
                                .font(.appSubheadline)
                                .foregroundColor(Palette.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundColor(Palette.textTertiary)
                    }
                    .padding(14)
                    .glass(cornerRadius: 22)
                }
                .buttonStyle(PressableButtonStyle())
                .padding(.horizontal, Metrics.screenPadding)
            }
        }

        if !results.songs.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Песни", subtitle: "Apple Music · играет из YouTube", actionTitle: results.songs.count > 6 ? "Все" : nil) {
                    onScope(.songs)
                }
                AppleSongList(songs: Array(results.songs.prefix(6)))
            }
        }

        AppleCarousel(title: "Альбомы", items: results.albums, actionTitle: "Все", action: { onScope(.albums) }) {
            AppleAlbumCard(album: $0, width: 140)
        }
        AppleCarousel(title: "Исполнители", items: results.artists, actionTitle: "Все", action: { onScope(.artists) }) {
            AppleArtistCircle(artist: $0)
        }
        AppleCarousel(title: "Плейлисты", items: results.playlists, actionTitle: "Все", action: { onScope(.playlists) }) {
            ApplePlaylistCard(playlist: $0, width: 140)
        }
    }

    private func grid<Item: Identifiable, Card: View>(_ items: [Item], @ViewBuilder card: @escaping (Item) -> Card) -> some View {
        let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
            ForEach(items) { card($0) }
        }
        .padding(.horizontal, Metrics.screenPadding)
    }
}
