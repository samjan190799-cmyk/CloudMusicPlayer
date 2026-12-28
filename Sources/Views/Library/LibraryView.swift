import SwiftUI

/// Сортировка песен в медиатеке
enum LibrarySort: String, CaseIterable, Identifiable {
    case recent
    case title
    case artist

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recent: return "Недавно добавленные"
        case .title: return "По названию"
        case .artist: return "По исполнителю"
        }
    }
}

/// Разделы медиатеки
enum LibrarySection: String, CaseIterable, Identifiable {
    case songs
    /// Второй по счёту, чтобы чип был виден без прокрутки
    case downloads
    case albums
    case artists
    case playlists

    var id: String { rawValue }

    var title: String {
        switch self {
        case .songs: return "Песни"
        case .downloads: return "Скачанное"
        case .albums: return "Альбомы"
        case .artists: return "Исполнители"
        case .playlists: return "Плейлисты"
        }
    }
}

/// Песня медиатеки: файл на устройстве (скачанный, импортированный) или избранная песня из сети
private struct LibrarySong: Identifiable {
    let id: String
    let display: TrackText.Display
    let artwork: ArtworkKey
    let player: PlayerTrack
    let addedAt: Date
    /// Файл на устройстве; nil — песня из избранного, играет из сети
    let local: LocalTrack?

    /// Песня, которой нет на iPhone, но её можно скачать
    var downloadable: PlayerTrack? {
        local == nil && TrackActions.isDownloadable(player) ? player : nil
    }

    var onDownload: (() -> Void)? {
        downloadable.map { track in { TrackActions.download(track) } }
    }
}

/// Медиатека: вся локальная музыка, избранное, исполнители и плейлисты
struct LibraryView: View {
    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var scanner = DeviceMediaScanner.shared
    @ObservedObject private var playlists = PlaylistManager.shared
    @ObservedObject private var savedAlbums = SavedAlbumsManager.shared
    @ObservedObject private var status = PlaybackStatus.shared

    @AppStorage("librarySort") private var sortRaw = LibrarySort.recent.rawValue
    /// «Галерея»: песни — обложки в рамках с табличками вместо списка
    @AppStorage("libraryGallery") private var galleryMode = false
    @State private var section: LibrarySection = .songs
    @State private var searchText = ""
    @State private var showImporter = false
    @State private var showCreatePlaylist = false

    private var sort: LibrarySort {
        LibrarySort(rawValue: sortRaw) ?? .recent
    }

    private var allTracks: [LocalTrack] {
        store.tracks
    }

    var body: some View {
        NavigationStack {
            let tracks = allTracks

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header

                    sectionPicker

                    switch section {
                    case .songs:
                        songsSection(librarySongs(tracks))
                    case .downloads:
                        downloadsSection
                    case .albums:
                        albumsSection
                    case .artists:
                        artistsSection(tracks)
                    case .playlists:
                        playlistsSection
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(AppBackground())
            .hiddenNavigationBar()
            .createPlaylistAlert(isPresented: $showCreatePlaylist)
            .sheet(isPresented: $showImporter) {
                AudioDocumentPicker { urls in
                    DeviceMediaScanner.shared.importFiles(from: urls)
                    AppRouter.shared.showToast("Импортируем \(Formatters.tracks(urls.count))", icon: "square.and.arrow.down.fill")
                }
                .ignoresSafeArea()
            }
        }
    }

    // MARK: - Шапка

    private var header: some View {
        HStack {
            Text("Медиатека")
                .font(.appLargeTitle)
                .foregroundColor(Palette.textPrimary)

            if scanner.isScanning {
                ProgressView()
                    .padding(.leading, 6)
            }

            Spacer()

            Menu {
                Button {
                    showImporter = true
                } label: {
                    Label("Импортировать файлы", systemImage: "square.and.arrow.down")
                }
                Button {
                    DeviceMediaScanner.shared.requestAndScanAppleMusic()
                    DeviceMediaScanner.shared.scanFilesAppDocuments()
                    AppRouter.shared.showToast("Ищем музыку на iPhone…", icon: "iphone")
                } label: {
                    Label("Найти музыку на iPhone", systemImage: "iphone")
                }
                Divider()
                Button {
                    showCreatePlaylist = true
                } label: {
                    Label("Новый плейлист", systemImage: "music.note.list")
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Palette.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Palette.surfaceStrong))
            }
            .accessibilityLabel("Добавить")
        }
        .padding(.horizontal, Metrics.screenPadding)
    }

    private var sectionPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LibrarySection.allCases) { item in
                    ChipButton(title: item.title, isSelected: section == item) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            section = item
                        }
                    }
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
    }

    // MARK: - Песни

    /// Файлы на устройстве + избранное, которого ещё нет на устройстве (как «Медиатека» в Apple Music)
    private func librarySongs(_ tracks: [LocalTrack]) -> [LibrarySong] {
        var songs = tracks.map { librarySong($0, addedAt: $0.inLibrarySince) }
        let localIDs = Set(tracks.map { $0.id })
        let favorites = playlists.playlists.first { $0.id == PlaylistManager.favoritesUUID }?.tracks ?? []
        let dates = playlists.favoriteDates
        for track in favorites where !localIDs.contains(track.id) && !LiveRadio.isLive(track) {
            songs.append(LibrarySong(id: track.id, display: track.display, artwork: track.artworkKey,
                                     player: track.toPlayerTrack(), addedAt: dates[track.id] ?? .distantPast, local: nil))
        }
        return songs
    }

    private func librarySong(_ track: LocalTrack, addedAt: Date) -> LibrarySong {
        LibrarySong(id: track.id, display: track.display, artwork: track.artworkKey,
                    player: track.toPlayerTrack(), addedAt: addedAt, local: track)
    }

    private func filteredSorted(_ tracks: [LibrarySong]) -> [LibrarySong] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let filtered: [LibrarySong]
        if query.isEmpty {
            filtered = tracks
        } else {
            filtered = tracks.filter { track in
                let display = track.display
                return display.title.localizedCaseInsensitiveContains(query)
                    || display.artist.localizedCaseInsensitiveContains(query)
            }
        }
        switch sort {
        case .recent:
            return filtered.sorted { $0.addedAt > $1.addedAt }
        case .title:
            return filtered.sorted {
                $0.display.title.localizedCaseInsensitiveCompare($1.display.title) == .orderedAscending
            }
        case .artist:
            return filtered.sorted {
                let lhs = $0.display
                let rhs = $1.display
                if lhs.artist == rhs.artist {
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }
                return lhs.artist.localizedCaseInsensitiveCompare(rhs.artist) == .orderedAscending
            }
        }
    }

    @ViewBuilder
    private func songsSection(_ tracks: [LibrarySong]) -> some View {
        if tracks.isEmpty {
            EmptyStateView(
                icon: "music.note.house.fill",
                title: "Медиатека пуста",
                message: "Импортируйте файлы, скачайте треки или найдите музыку в поиске — всё появится здесь.",
                actionTitle: "Импортировать файлы"
            ) {
                showImporter = true
            }
            SignInHint()
        } else {
            songList(tracks, placeholder: "Поиск в медиатеке")
        }
    }

    /// Поиск, сортировка, «Слушать» и сами песни. `showsSize` — сколько места занимает каждая и все вместе
    private func songList(_ tracks: [LibrarySong], placeholder: String, showsSize: Bool = false) -> some View {
        let visible = filteredSorted(tracks)
        let queue = visible.map { $0.player }
        let size = visible.reduce(Int64(0)) { $0 + ($1.local?.size ?? 0) }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SearchField(text: $searchText, placeholder: placeholder)
                galleryToggle
                sortMenu
            }
            .padding(.horizontal, Metrics.screenPadding)

            if searchText.isEmpty {
                PlayShuffleButtons {
                    AudioPlayerManager.shared.playInOrder(queue)
                } onShuffle: {
                    AudioPlayerManager.shared.playShuffled(queue)
                }
                .padding(.horizontal, Metrics.screenPadding)
            }

            if searchText.isEmpty && !showsSize {
                LibraryDownloadBar(total: visible.count, missing: visible.filter { $0.local == nil }.map { $0.player }) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        section = .downloads
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            } else {
                Text(Formatters.tracks(visible.count) + (showsSize ? " · \(Formatters.bytes(size)) на iPhone" : ""))
                    .font(.appCaption)
                    .foregroundColor(Palette.textTertiary)
                    .padding(.horizontal, Metrics.screenPadding)
            }

            if visible.isEmpty {
                EmptyStateView(
                    icon: "magnifyingglass",
                    title: "Ничего не найдено",
                    message: "Попробуйте другое название или исполнителя."
                )
            } else if galleryMode {
                galleryGrid(visible, queue: queue)
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, song in
                        libraryRow(song, showsSize: showsSize) {
                            TrackActions.playOrToggle(queue[index], in: queue)
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
        }
    }

    /// «Галерея»: две колонки обложек в рамках, много воздуха, под каждой — табличка
    private func galleryGrid(_ visible: [LibrarySong], queue: [PlayerTrack]) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: 22, alignment: .top),
            GridItem(.flexible(), spacing: 22, alignment: .top)
        ]
        return LazyVGrid(columns: columns, spacing: 30) {
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, song in
                let isDeviceMusic = song.local?.relativePath.hasPrefix("ipod-library://") ?? false
                let onDelete: (() -> Void)? = isDeviceMusic ? nil : { delete(song) }
                Button {
                    TrackActions.playOrToggle(queue[index], in: queue)
                } label: {
                    GalleryCard(
                        artwork: song.artwork,
                        title: song.display.title,
                        artist: song.display.artist,
                        isCurrent: status.isCurrent(song.id),
                        isPlaying: status.isPlayingTrack(song.id),
                        downloadable: song.downloadable,
                        song: song.player
                    )
                }
                .buttonStyle(PressableButtonStyle())
                .contextMenu {
                    TrackMenuItems(track: song.player, onDownload: song.onDownload, onDelete: onDelete)
                }
            }
        }
        .padding(.horizontal, Metrics.screenPadding + 4)
        .padding(.top, 6)
    }

    private var galleryToggle: some View {
        Button {
            HapticManager.shared.triggerSelection()
            withAnimation(.easeInOut(duration: 0.2)) {
                galleryMode.toggle()
            }
        } label: {
            Image(systemName: galleryMode ? "list.bullet" : "square.grid.2x2")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Palette.textPrimary)
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surfaceStrong))
        }
        .accessibilityLabel(galleryMode ? "Показать списком" : "Показать галереей")
    }

    private var sortMenu: some View {
        Menu {
            Picker("Сортировка", selection: $sortRaw) {
                ForEach(LibrarySort.allCases) { option in
                    Text(option.title).tag(option.rawValue)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Palette.textPrimary)
                .frame(width: 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surfaceStrong))
        }
        .accessibilityLabel("Сортировка")
    }

    private func libraryRow(_ song: LibrarySong, showsSize: Bool, onPlay: @escaping () -> Void) -> some View {
        let playerTrack = song.player
        let size = showsSize ? song.local.map { " · " + Formatters.bytes($0.size) } : nil
        let isDeviceMusic = song.local?.relativePath.hasPrefix("ipod-library://") ?? false
        let onDelete: (() -> Void)? = isDeviceMusic ? nil : { delete(song) }

        return Button(action: onPlay) {
            TrackRow(
                artwork: song.artwork,
                title: song.display.title,
                subtitle: song.display.artist + (size ?? ""),
                isCurrent: status.isCurrent(song.id),
                isPlaying: status.isPlayingTrack(song.id),
                song: playerTrack
            ) {
                HStack(spacing: 0) {
                    if let onDownload = song.onDownload {
                        LiveDownloadButton(trackID: song.id, onDownload: onDownload)
                    }
                    Menu {
                        TrackMenuItems(track: playerTrack, onDownload: song.onDownload, onDelete: onDelete)
                    } label: {
                        MoreMenuLabel()
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            TrackMenuItems(track: playerTrack, onDownload: song.onDownload, onDelete: onDelete)
        }
    }

    private func delete(_ song: LibrarySong) {
        guard let track = song.local else {
            // Песня в медиатеке только как избранная — убираем из избранного
            withAnimation {
                playlists.toggleFavorite(track: song.player.toPlaylistTrack())
            }
            AppRouter.shared.showToast("Убрано из избранного", icon: "heart.slash")
            return
        }
        delete(track, isDownloaded: DownloadManager.shared.isDownloaded(trackId: track.id))
    }

    private func delete(_ track: LocalTrack, isDownloaded: Bool) {
        withAnimation {
            if isDownloaded {
                DownloadManager.shared.deleteTrack(trackId: track.id)
            } else {
                scanner.removeTrack(track)
            }
        }
        HapticManager.shared.triggerNotification(type: .success)
        AppRouter.shared.showToast("Трек удалён", icon: "trash.fill")
    }

    // MARK: - Скачанное

    /// Только то, что лежит на iPhone и играет без интернета; сверху — что ещё качается и что не скачалось
    @ViewBuilder
    private var downloadsSection: some View {
        // Здесь «Недавние» — по дню загрузки: только что скачанное сверху
        let songs = DownloadManager.shared.localTracks.map { librarySong($0, addedAt: $0.addedAt) }

        DownloadsProgress()

        if !songs.isEmpty {
            songList(songs, placeholder: "Поиск в скачанном", showsSize: true)
        }

        ElsewhereSongs()
            .padding(.horizontal, Metrics.screenPadding)
    }

    // MARK: - Альбомы

    @ViewBuilder
    private var albumsSection: some View {
        let items = savedAlbums.collections
        if items.isEmpty {
            EmptyStateView(
                icon: "square.stack.fill",
                title: "Альбомов пока нет",
                message: "Найдите альбом или плейлист в поиске и нажмите «В медиатеку» — он появится здесь.",
                actionTitle: "Найти музыку"
            ) {
                AppRouter.shared.select(.search)
            }
        } else {
            let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                ForEach(items) { collection in
                    NavigationLink {
                        SavedCollectionDestination(collection: collection)
                    } label: {
                        MusicItemCard(item: collection.musicItem, width: 160, artwork: collection.artworkKey)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .contextMenu {
                        Button(role: .destructive) {
                            savedAlbums.remove(id: collection.id)
                            AppRouter.shared.showToast("Убрано из медиатеки", icon: "minus.circle.fill")
                        } label: {
                            Label("Убрать из медиатеки", systemImage: "minus.circle")
                        }
                    }
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
    }

    // MARK: - Исполнители

    @ViewBuilder
    private func artistsSection(_ tracks: [LocalTrack]) -> some View {
        let artists = ArtistGroup.make(from: tracks)
        if artists.isEmpty {
            EmptyStateView(
                icon: "music.mic",
                title: "Пока нет исполнителей",
                message: "Они появятся, когда в медиатеке будет музыка."
            )
        } else {
            let columns = [
                GridItem(.flexible(), spacing: 14),
                GridItem(.flexible(), spacing: 14),
                GridItem(.flexible(), spacing: 14)
            ]
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(artists) { artist in
                    NavigationLink {
                        ArtistDetailView(artist: artist)
                    } label: {
                        ArtistCell(artist: artist)
                    }
                    .buttonStyle(PressableButtonStyle())
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
    }

    // MARK: - Плейлисты

    private var playlistsSection: some View {
        let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

        return LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
            Button {
                showCreatePlaylist = true
            } label: {
                GeometryReader { proxy in
                    NewPlaylistCard(width: proxy.size.width)
                }
                .aspectRatio(0.78, contentMode: .fit)
            }
            .buttonStyle(PressableButtonStyle())

            ForEach(playlists.playlists) { playlist in
                NavigationLink {
                    PlaylistDetailView(playlistID: playlist.id)
                } label: {
                    GeometryReader { proxy in
                        PlaylistCard(playlist: playlist, width: proxy.size.width)
                    }
                    .aspectRatio(0.78, contentMode: .fit)
                }
                .buttonStyle(PressableButtonStyle())
                .contextMenu {
                    if playlist.id != PlaylistManager.favoritesUUID {
                        Button(role: .destructive) {
                            playlists.deletePlaylist(id: playlist.id)
                        } label: {
                            Label("Удалить плейлист", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Metrics.screenPadding)
    }
}

// MARK: - Исполнители

struct ArtistGroup: Identifiable {
    let name: String
    let tracks: [LocalTrack]

    var id: String { name }

    static func make(from tracks: [LocalTrack]) -> [ArtistGroup] {
        var groups: [String: [LocalTrack]] = [:]
        for track in tracks {
            groups[track.display.artist, default: []].append(track)
        }
        return groups
            .map { ArtistGroup(name: $0.key, tracks: $0.value.sorted { $0.addedAt > $1.addedAt }) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

private struct ArtistCell: View {
    let artist: ArtistGroup

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { proxy in
                ZStack {
                    if let cover = artist.tracks.first(where: { $0.localCoverPath != nil }) ?? artist.tracks.first {
                        ArtworkView(artwork: cover.artworkKey, cornerRadius: proxy.size.width / 2, maxPixel: 240)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.width)
                .clipShape(Circle())
            }
            .aspectRatio(1, contentMode: .fit)
            .overlay(Circle().strokeBorder(Palette.stroke, lineWidth: 0.8))

            VStack(spacing: 2) {
                Text(artist.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(1)
                Text(Formatters.tracks(artist.tracks.count))
                    .font(.system(size: 12))
                    .foregroundColor(Palette.textSecondary)
            }
        }
    }
}

/// Страница исполнителя
struct ArtistDetailView: View {
    let artist: ArtistGroup
    @ObservedObject private var status = PlaybackStatus.shared

    var body: some View {
        let queue = artist.tracks.map { $0.toPlayerTrack() }

        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 12) {
                    if let cover = artist.tracks.first(where: { $0.localCoverPath != nil }) ?? artist.tracks.first {
                        // Как у шапок исполнителей YouTube: круглая рамка в тон и свечение из самой картинки
                        FramedArtwork(artwork: cover.artworkKey, cornerRadius: 95, maxPixel: 540, mat: 8, glowRadius: 22)
                            .frame(width: 190, height: 190)
                    }
                    Text(artist.name)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundColor(Palette.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(Formatters.tracks(artist.tracks.count))
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                }
                .padding(.top, 12)

                PlayShuffleButtons {
                    AudioPlayerManager.shared.playInOrder(queue)
                } onShuffle: {
                    AudioPlayerManager.shared.playShuffled(queue)
                }
                .padding(.horizontal, Metrics.screenPadding)

                LazyVStack(spacing: 2) {
                    ForEach(Array(artist.tracks.enumerated()), id: \.element.id) { index, track in
                        Button {
                            TrackActions.playOrToggle(queue[index], in: queue)
                        } label: {
                            TrackRow(
                                artwork: track.artworkKey,
                                title: track.display.title,
                                subtitle: MusicLibrary.sourceLabel(for: track),
                                isCurrent: status.isCurrent(track.id),
                                isPlaying: status.isPlayingTrack(track.id),
                                song: track
                            ) {
                                Menu {
                                    TrackMenuItems(track: queue[index])
                                } label: {
                                    MoreMenuLabel()
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            TrackMenuItems(track: queue[index])
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .appNavigationBar(title: artist.name)
    }
}
