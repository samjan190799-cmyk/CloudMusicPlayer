import SwiftUI

/// Разделы обзора онлайн-музыки
enum BrowseCategory: String, CaseIterable, Identifiable {
    case charts
    case newReleases
    case genres
    case podcasts
    case audiobooks

    var id: String { rawValue }

    var title: String {
        switch self {
        case .charts: return "Чарты"
        case .newReleases: return "Новинки"
        case .genres: return "Жанры"
        case .podcasts: return "Подкасты"
        case .audiobooks: return "Аудиокниги"
        }
    }
}

/// Поиск по всему (медиатека, плейлисты, облако, YouTube) и обзор чартов, жанров, подкастов и аудиокниг
struct ExploreView: View {
    @ObservedObject private var service = YouTubeService.shared
    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var playlists = PlaylistManager.shared
    @ObservedObject private var google = GoogleDriveService.shared
    @ObservedObject private var yandex = YandexDiskService.shared
    @ObservedObject private var telegram = TelegramService.shared
    @ObservedObject private var status = PlaybackStatus.shared

    @StateObject private var musicSearch = MusicSearchModel()
    /// Каталог Apple Music: песни, альбомы, исполнители и плейлисты (звук — из YouTube)
    @StateObject private var appleSearch = AppleSearchModel()
    @ObservedObject private var appleAccess = AppleMusicAccess.shared

    @State private var query = ""
    @State private var scope: MusicSearchScope = .all
    @State private var category: BrowseCategory = .charts
    @State private var selectedGenre = Genre.all[0]
    @State private var podcastCategory = "Популярные"
    @State private var audiobookCategory = "Бестселлеры"

    private let podcastCategories = ["Популярные", "Психология", "IT Технологии", "История", "Бизнес"]
    private let audiobookCategories = ["Бестселлеры", "Фантастика", "Детективы", "Классика", "Саморазвитие", "Бизнес"]

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("Поиск")
                            .font(.appLargeTitle)
                            .foregroundColor(Palette.textPrimary)
                        Spacer()
                        CircleIconButton(systemName: "shazam.logo.fill", size: 44, iconSize: 20) {
                            AppRouter.shared.isShazamPresented = true
                        }
                        .accessibilityLabel("Shazam: узнать песню")
                    }
                    .padding(.horizontal, Metrics.screenPadding)

                    SearchField(text: $query, placeholder: "Треки, альбомы, исполнители, каналы") {
                        if trimmedQuery.count >= 2 {
                            service.search(query: trimmedQuery)
                            musicSearch.search(query: trimmedQuery, force: true)
                            if appleAccess.isAuthorized {
                                appleSearch.search(trimmedQuery, force: true)
                            }
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)

                    if !trimmedQuery.isEmpty {
                        scopeChips
                    }

                    if trimmedQuery.isEmpty {
                        browseContent
                    } else {
                        searchResults
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .background(AppBackground())
            .hiddenNavigationBar()
            .task(id: trimmedQuery) {
                let current = trimmedQuery
                guard current.count >= 2 else { return }
                try? await Task.sleep(nanoseconds: 650_000_000)
                guard !Task.isCancelled else { return }
                service.search(query: current)
                musicSearch.search(query: current)
                if appleAccess.isAuthorized {
                    appleSearch.search(current)
                }
            }
        }
    }

    // MARK: - Обзор

    private var browseContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BrowseCategory.allCases) { item in
                        ChipButton(title: item.title, isSelected: category == item) {
                            category = item
                            loadCategoryIfNeeded(item)
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }

            switch category {
            case .charts:
                AppleChartsSection {
                    chartsSection
                }
            case .newReleases:
                NewReleasesView()
            case .genres:
                genresSection
            case .podcasts:
                podcastsSection
            case .audiobooks:
                audiobooksSection
            }
        }
        .onAppear {
            loadCategoryIfNeeded(category)
        }
    }

    private func loadCategoryIfNeeded(_ item: BrowseCategory) {
        switch item {
        case .charts:
            // Запасной чарт YouTube нужен, только пока нет доступа к Apple Music
            if !AppleMusicChartsModel.isAuthorized && service.trendingTracks.isEmpty && !service.isTrendingLoading {
                service.fetchTrendingMusic()
            }
        case .newReleases:
            break
        case .genres:
            if service.categoryTracks.isEmpty {
                service.fetchCategoryMusic(genre: selectedGenre.query)
            }
        case .podcasts:
            if service.podcastTracks.isEmpty {
                service.fetchPodcasts(category: podcastCategory)
            }
        case .audiobooks:
            if service.audiobookTracks.isEmpty {
                service.fetchAudiobooks(category: audiobookCategory)
            }
        }
    }

    // MARK: Чарты

    private var chartsSection: some View {
        let tracks = service.trendingTracks
        let queue = tracks.map { youTubePlayerTrack($0) }

        return VStack(alignment: .leading, spacing: 18) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ChartRegion.allCases) { region in
                        ChipButton(title: region.title, isSelected: service.selectedRegion == region) {
                            service.fetchTrendingMusic(region: region)
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }

            if tracks.isEmpty {
                loadingOrEmpty(isLoading: service.isTrendingLoading, message: "Проверьте интернет или выберите другой регион.") {
                    service.fetchTrendingMusic()
                }
            } else {
                SectionHeader(title: "Топ недели", subtitle: service.selectedRegion.title)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(tracks.prefix(8).enumerated()), id: \.element.id) { index, track in
                            Button {
                                play(queue[index], in: queue)
                            } label: {
                                ChartCard(
                                    track: track,
                                    rank: index + 1,
                                    isCurrent: status.isCurrent(track.id),
                                    isPlaying: status.isPlayingTrack(track.id)
                                )
                            }
                            .buttonStyle(PressableButtonStyle())
                            .contextMenu {
                                onlineMenu(for: track, playerTrack: queue[index])
                            }
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                }

                if tracks.count > 8 {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(tracks.enumerated().dropFirst(8)), id: \.element.id) { index, track in
                            onlineRow(track, playerTrack: queue[index], number: index + 1) {
                                play(queue[index], in: queue)
                            }
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                }
            }
        }
    }

    // MARK: Жанры

    private var genresSection: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        let tracks = service.categoryTracks
        let queue = tracks.map { youTubePlayerTrack($0) }

        return VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Genre.all) { genre in
                    Button {
                        selectedGenre = genre
                        service.fetchCategoryMusic(genre: genre.query)
                    } label: {
                        GenreTile(genre: genre, isSelected: selectedGenre == genre)
                    }
                    .buttonStyle(PressableButtonStyle())
                }
            }
            .padding(.horizontal, Metrics.screenPadding)

            SectionHeader(title: selectedGenre.title)

            if tracks.isEmpty {
                loadingOrEmpty(isLoading: service.isLoading, message: "Здесь появятся треки выбранного жанра.")
            } else {
                trackList(tracks, queue: queue)
            }
        }
    }

    // MARK: Подкасты

    private var podcastsSection: some View {
        let tracks = service.podcastTracks
        let queue = tracks.map { youTubePlayerTrack($0) }

        return VStack(alignment: .leading, spacing: 18) {
            categoryChips(podcastCategories, selected: podcastCategory) { value in
                podcastCategory = value
                service.fetchPodcasts(category: value)
            }

            if tracks.isEmpty {
                loadingOrEmpty(isLoading: service.isLoading, message: "Выберите тему, чтобы найти выпуски.")
            } else {
                trackList(tracks, queue: queue, showsDuration: true)
            }
        }
    }

    // MARK: Аудиокниги

    private var audiobooksSection: some View {
        let tracks = service.audiobookTracks
        let queue = tracks.map { youTubePlayerTrack($0, sourceName: "Аудиокниги") }

        return VStack(alignment: .leading, spacing: 18) {
            categoryChips(audiobookCategories, selected: audiobookCategory) { value in
                audiobookCategory = value
                service.fetchAudiobooks(category: value)
            }

            HStack(spacing: 8) {
                Image(systemName: "bookmark.fill")
                Text("Место остановки сохраняется автоматически")
            }
            .font(.appCaption)
            .foregroundColor(Palette.textSecondary)
            .padding(.horizontal, Metrics.screenPadding)

            if tracks.isEmpty {
                loadingOrEmpty(isLoading: service.isLoading, message: "Выберите жанр, чтобы найти книги.")
            } else {
                trackList(tracks, queue: queue, showsDuration: true)
            }
        }
    }

    // MARK: - Результаты поиска

    private var searchResults: some View {
        let localMatches = matchingLibraryTracks()
        let playlistMatches = playlists.playlists.filter { $0.name.localizedCaseInsensitiveContains(trimmedQuery) }
        let googleMatches = google.tracks.filter { $0.name.localizedCaseInsensitiveContains(trimmedQuery) }.prefix(5)
        let yandexMatches = yandex.tracks.filter { $0.name.localizedCaseInsensitiveContains(trimmedQuery) }.prefix(5)
        let telegramMatches = telegram.tracks.filter {
            $0.name.localizedCaseInsensitiveContains(trimmedQuery)
                || ($0.performer?.localizedCaseInsensitiveContains(trimmedQuery) ?? false)
        }.prefix(5)

        return VStack(alignment: .leading, spacing: 26) {
            if scope == .all && !localMatches.isEmpty {
                let queue = localMatches.map { $0.toPlayerTrack() }
                resultsBlock(title: "В медиатеке") {
                    ForEach(Array(localMatches.enumerated()), id: \.element.id) { index, track in
                        Button {
                            play(queue[index], in: queue)
                        } label: {
                            TrackRow(
                                artwork: track.artworkKey,
                                title: track.display.title,
                                subtitle: track.display.artist,
                                isCurrent: status.isCurrent(track.id),
                                isPlaying: status.isPlayingTrack(track.id)
                            ) {
                                Menu {
                                    TrackMenuItems(track: queue[index])
                                } label: {
                                    MoreMenuLabel()
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if scope == .all && !playlistMatches.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(title: "Мои плейлисты")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(playlistMatches) { playlist in
                                NavigationLink {
                                    PlaylistDetailView(playlistID: playlist.id)
                                } label: {
                                    PlaylistCard(playlist: playlist, width: 128)
                                }
                                .buttonStyle(PressableButtonStyle())
                            }
                        }
                        .padding(.horizontal, Metrics.screenPadding)
                    }
                }
            }

            if scope == .all && (!googleMatches.isEmpty || !yandexMatches.isEmpty || !telegramMatches.isEmpty) {
                resultsBlock(title: "В облаке") {
                    ForEach(Array(googleMatches), id: \.id) { track in
                        cloudResultRow(CloudTracks.playerTrack(track), source: "Google Диск") {
                            let queue = googleMatches.map { CloudTracks.playerTrack($0) }
                            play(CloudTracks.playerTrack(track), in: queue)
                        }
                    }
                    ForEach(Array(yandexMatches), id: \.id) { track in
                        cloudResultRow(CloudTracks.playerTrack(track), source: "Яндекс Диск") {
                            let queue = yandexMatches.map { CloudTracks.playerTrack($0) }
                            play(CloudTracks.playerTrack(track), in: queue)
                        }
                    }
                    ForEach(Array(telegramMatches), id: \.id) { track in
                        let display = CloudTracks.display(track)
                        Button {
                            CloudTracks.playTelegram(track)
                        } label: {
                            TrackRow(
                                artwork: CloudTracks.artworkKey(track),
                                title: display.title,
                                subtitle: "Telegram · \(display.artist)",
                                isCurrent: status.isCurrent("tg_\(track.id)"),
                                isPlaying: status.isPlayingTrack("tg_\(track.id)")
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if appleAccess.isAuthorized && scope != .channels && scope != .videos {
                // Всё, что видно, — из Apple Music; YouTube только для звука
                AppleSearchResultsView(model: appleSearch, scope: scope) { target in
                    scope = target
                }
                .onAppear {
                    appleSearch.search(trimmedQuery)
                }
                // Песни, которых нет в Apple Music, — с подписями и обложками YouTube
                if scope == .all || scope == .songs {
                    youTubeOnlySongs(limit: scope == .all ? 5 : 50)
                }
                // Каналы (лейблы, авторы) есть только на YouTube
                if scope == .all {
                    musicCarousel(.channels)
                }
            } else {
                switch scope {
                case .all:
                    topResultSection
                    musicCarousel(.artists)
                    musicCarousel(.channels)
                    songResults
                    musicCarousel(.albums)
                    musicCarousel(.playlists)
                    youTubeResults
                case .songs:
                    songResults
                case .videos:
                    youTubeResults
                case .albums, .artists, .channels, .playlists:
                    musicList(scope)
                }
            }
        }
    }

    // MARK: Фильтры и каталог YouTube Music

    private var scopeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MusicSearchScope.allCases) { item in
                    ChipButton(title: item.title, isSelected: scope == item) {
                        scope = item
                    }
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
    }

    /// «Лучший результат» YouTube Music — обычно официальная страница исполнителя
    @ViewBuilder
    private var topResultSection: some View {
        if let top = musicSearch.topResult {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Лучший результат", subtitle: "YouTube Music")
                MusicItemLink(item: top, plain: true) {
                    TopResultCard(item: top)
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
        }
    }

    /// Горизонтальная подборка (исполнители, альбомы, плейлисты) в общей выдаче
    @ViewBuilder
    private func musicCarousel(_ target: MusicSearchScope) -> some View {
        let items = Array(musicSearch.bucket(target).items.prefix(12))
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: target.title, subtitle: "YouTube Music", actionTitle: "Все") {
                    scope = target
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            MusicItemLink(item: item) {
                                MusicItemCard(item: item, width: 132)
                            }
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                }
            }
        }
    }

    /// Полный список альбомов, исполнителей или плейлистов с подгрузкой при прокрутке
    private func musicList(_ target: MusicSearchScope) -> some View {
        let bucket = musicSearch.bucket(target)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: target.title, subtitle: "YouTube Music")
                if bucket.isLoading {
                    ProgressView()
                        .padding(.trailing, Metrics.screenPadding)
                }
            }

            if bucket.items.isEmpty {
                if bucket.failed {
                    loadingOrEmpty(isLoading: false, message: "Проверьте интернет и попробуйте ещё раз.") {
                        musicSearch.search(query: trimmedQuery, force: true)
                    }
                } else if !bucket.isLoading {
                    Text("Ничего не найдено — попробуйте другой запрос")
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                        .padding(.horizontal, Metrics.screenPadding)
                }
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(bucket.items) { item in
                        MusicItemLink(item: item, plain: true) {
                            MusicItemRow(item: item)
                        }
                        .onAppear {
                            if item.id == bucket.items.last?.id {
                                musicSearch.loadMore(target)
                            }
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
        }
    }

    /// Песни из каталога YouTube Music: чистые названия, исполнители и длительность
    /// Песни YouTube Music, которых нет среди песен Apple Music в выдаче
    @ViewBuilder
    private func youTubeOnlySongs(limit: Int) -> some View {
        let appleSongs = appleSearch.results.songs
        let extra = service.songs.filter { track in
            let display = track.display
            let title = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(display.title))
            let artist = AppleMusicCatalog.normalized(AppleSongPlayback.primaryArtist(display.artist))
            guard !title.isEmpty else { return false }
            return !appleSongs.contains { song in
                let appleTitle = AppleMusicCatalog.normalized(AppleSongPlayback.cleanTitle(song.title))
                let appleArtist = AppleMusicCatalog.normalized(song.artist)
                let sameTitle = appleTitle == title || appleTitle.hasPrefix(title) || title.hasPrefix(appleTitle)
                return sameTitle && (artist.isEmpty || appleArtist.contains(artist) || artist.contains(appleArtist))
            }
        }
        let shown = Array(extra.prefix(limit))
        if !shown.isEmpty && !(appleSearch.isLoading && appleSongs.isEmpty) {
            let queue = shown.map { youTubePlayerTrack($0) }
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Ещё на YouTube", subtitle: "Нет в выдаче Apple Music — подписи и обложки из YouTube")
                LazyVStack(spacing: 2) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, track in
                        onlineRow(track, playerTrack: queue[index], showsDuration: true) {
                            play(queue[index], in: queue)
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
        }
    }

    private var songResults: some View {
        let songs = service.songs
        let queue = songs.map { youTubePlayerTrack($0) }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: "Песни", subtitle: "YouTube Music")
                if service.isSongsLoading {
                    ProgressView()
                        .padding(.trailing, Metrics.screenPadding)
                }
            }

            if songs.isEmpty {
                if !service.isSongsLoading {
                    Text("Песен не найдено — посмотрите видео ниже")
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                        .padding(.horizontal, Metrics.screenPadding)
                }
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, track in
                        onlineRow(track, playerTrack: queue[index], showsDuration: true) {
                            play(queue[index], in: queue)
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)

                if service.canLoadMoreSongs {
                    Button {
                        service.loadMoreSongs()
                    } label: {
                        HStack(spacing: 8) {
                            if service.isSongsLoading {
                                ProgressView()
                            }
                            Text("Ещё песни")
                        }
                    }
                    .buttonStyle(SecondaryCapsuleButtonStyle())
                    .padding(.horizontal, Metrics.screenPadding)
                    .disabled(service.isSongsLoading)
                }
            }
        }
    }

    private var youTubeResults: some View {
        let tracks = service.tracks
        let queue = tracks.map { youTubePlayerTrack($0) }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: "Видео", subtitle: "YouTube")
                if service.isLoading {
                    ProgressView()
                        .padding(.trailing, Metrics.screenPadding)
                }
            }

            if tracks.isEmpty {
                if let error = service.errorMessage, !service.isLoading {
                    loadingOrEmpty(isLoading: false, message: error) {
                        service.search(query: trimmedQuery)
                    }
                } else if !service.isLoading {
                    Text("Нажмите «Найти» на клавиатуре, чтобы искать онлайн")
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                        .padding(.horizontal, Metrics.screenPadding)
                }
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                        onlineRow(track, playerTrack: queue[index], showsDuration: true) {
                            play(queue[index], in: queue)
                        }
                        .onAppear {
                            // Бесконечная прокрутка: догружаем следующую страницу у конца списка
                            if track.id == tracks.last?.id && service.canLoadMore && !service.isLoading {
                                service.loadMore()
                            }
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)

                if service.isLoading {
                    HStack {
                        Spacer()
                        ProgressView()
                            .padding(.vertical, 12)
                        Spacer()
                    }
                }
            }
        }
    }

    private func matchingLibraryTracks() -> [LocalTrack] {
        let matches = store.tracks.filter { track in
            let display = track.display
            return display.title.localizedCaseInsensitiveContains(trimmedQuery)
                || display.artist.localizedCaseInsensitiveContains(trimmedQuery)
        }
        return Array(matches.prefix(6))
    }

    private func resultsBlock<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: title)
            LazyVStack(spacing: 2) {
                content()
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
    }

    private func cloudResultRow(_ track: PlayerTrack, source: String, onPlay: @escaping () -> Void) -> some View {
        Button(action: onPlay) {
            TrackRow(
                artwork: track.artworkKey,
                title: track.display.title,
                subtitle: "\(source) · \(track.display.artist)",
                isCurrent: status.isCurrent(track.id),
                isPlaying: status.isPlayingTrack(track.id)
            ) {
                Menu {
                    TrackMenuItems(
                        track: track,
                        onDownload: TrackActions.canDownload(track) ? { _ = TrackActions.download(track) } : nil
                    )
                } label: {
                    MoreMenuLabel()
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Общие куски

    private func trackList(_ tracks: [YouTubeTrack], queue: [PlayerTrack], showsDuration: Bool = false) -> some View {
        LazyVStack(spacing: 2) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                onlineRow(track, playerTrack: queue[index], showsDuration: showsDuration) {
                    play(queue[index], in: queue)
                }
            }
        }
        .padding(.horizontal, Metrics.screenPadding)
    }

    private func onlineRow(
        _ track: YouTubeTrack,
        playerTrack: PlayerTrack,
        number: Int? = nil,
        showsDuration: Bool = true,
        onPlay: @escaping () -> Void
    ) -> some View {
        let display = track.display
        let subtitle = showsDuration && track.duration > 0
            ? "\(display.artist) · \(Formatters.time(Double(track.duration)))"
            : display.artist

        return Button(action: onPlay) {
            TrackRow(
                artwork: track.artworkKey,
                title: display.title,
                subtitle: subtitle,
                isCurrent: status.isCurrent(track.id),
                isPlaying: status.isPlayingTrack(track.id),
                number: number
            ) {
                HStack(spacing: 0) {
                    LiveDownloadButton(trackID: track.id) {
                        HapticManager.shared.triggerImpact(style: .light)
                        DownloadManager.shared.downloadYouTubeTrack(track)
                    }
                    Menu {
                        onlineMenu(for: track, playerTrack: playerTrack)
                    } label: {
                        MoreMenuLabel()
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            onlineMenu(for: track, playerTrack: playerTrack)
        }
    }

    private func onlineMenu(for track: YouTubeTrack, playerTrack: PlayerTrack) -> some View {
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

    private func categoryChips(_ values: [String], selected: String, onSelect: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(values, id: \.self) { value in
                    ChipButton(title: value, isSelected: selected == value) {
                        onSelect(value)
                    }
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
    }

    @ViewBuilder
    private func loadingOrEmpty(isLoading: Bool, message: String, retry: (() -> Void)? = nil) -> some View {
        if isLoading {
            HStack {
                Spacer()
                ProgressView()
                    .padding(.vertical, 40)
                Spacer()
            }
        } else if let retry = retry {
            EmptyStateView(
                icon: "wifi.exclamationmark",
                title: "Не получилось загрузить",
                message: message,
                actionTitle: "Повторить",
                action: retry
            )
        } else {
            Text(message)
                .font(.appSubheadline)
                .foregroundColor(Palette.textSecondary)
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.vertical, 20)
        }
    }

    private func youTubePlayerTrack(_ track: YouTubeTrack, sourceName: String = "YouTube Music") -> PlayerTrack {
        PlayerTrack(
            id: track.id,
            title: track.title,
            artist: track.uploader,
            sourceName: sourceName,
            localURL: nil,
            remoteURL: nil,
            googleFileId: nil,
            localCoverURL: nil,
            duration: track.duration > 0 ? Double(track.duration) : nil
        )
    }

    private func play(_ track: PlayerTrack, in queue: [PlayerTrack]) {
        HapticManager.shared.triggerImpact(style: .medium)
        TrackActions.playOrToggle(track, in: queue)
    }
}

// MARK: - Жанры

struct Genre: Identifiable, Equatable {
    let title: String
    let query: String
    let icon: String
    let colors: [Color]

    var id: String { query }

    static let all: [Genre] = [
        Genre(title: "Поп", query: "Pop", icon: "sparkles", colors: [Color(red: 0.98, green: 0.66, blue: 0.76), Color(red: 0.80, green: 0.48, blue: 0.82)]),
        Genre(title: "Хип-хоп", query: "Hip-Hop", icon: "music.mic", colors: [Color(red: 1.0, green: 0.80, blue: 0.56), Color(red: 0.94, green: 0.56, blue: 0.48)]),
        Genre(title: "Электроника", query: "Electronic", icon: "waveform", colors: [Color(red: 0.58, green: 0.78, blue: 0.98), Color(red: 0.44, green: 0.50, blue: 0.92)]),
        Genre(title: "Рок", query: "Rock", icon: "guitars.fill", colors: [Color(red: 0.96, green: 0.64, blue: 0.60), Color(red: 0.76, green: 0.40, blue: 0.50)]),
        Genre(title: "Чилл и lo-fi", query: "Chill Lofi Beats", icon: "cup.and.saucer.fill", colors: [Color(red: 0.58, green: 0.88, blue: 0.78), Color(red: 0.36, green: 0.66, blue: 0.70)]),
        Genre(title: "Для тренировки", query: "Workout Beats", icon: "figure.run", colors: [Color(red: 0.78, green: 0.68, blue: 0.98), Color(red: 0.56, green: 0.46, blue: 0.88)])
    ]

    static func == (lhs: Genre, rhs: Genre) -> Bool {
        lhs.query == rhs.query
    }
}

private struct GenreTile: View {
    let genre: Genre
    let isSelected: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: genre.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: genre.icon)
                .font(.system(size: 40, weight: .semibold))
                .foregroundColor(.white.opacity(0.35))
                .rotationEffect(.degrees(-14))
                .offset(x: 10, y: 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            Text(genre.title)
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .shadow(color: Color.black.opacity(0.15), radius: 3, x: 0, y: 1)
                .padding(14)
        }
        .frame(height: 84)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(isSelected ? 1 : 0.5), lineWidth: isSelected ? 3 : 0.8)
        )
        .shadow(color: (genre.colors.last ?? Color.clear).opacity(isSelected ? 0.4 : 0.2), radius: isSelected ? 12 : 8, x: 0, y: 4)
        .scaleEffect(isSelected ? 1.02 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isSelected)
    }
}

// MARK: - Карточка чарта

private struct ChartCard: View {
    let track: YouTubeTrack
    let rank: Int
    let isCurrent: Bool
    let isPlaying: Bool

    @Environment(\.accent) private var accent

    var body: some View {
        let display = track.display

        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                ArtworkView(artwork: track.artworkKey, cornerRadius: 24, maxPixel: 500)
                    .frame(width: 170, height: 170)

                LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

                HStack(alignment: .bottom) {
                    Text("\(rank)")
                        .font(.system(size: 42, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .shadow(color: Color.black.opacity(0.3), radius: 6)
                    Spacer()
                    ZStack {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 32, height: 32)
                        if isCurrent {
                            PlayingBars(isAnimating: isPlaying, color: accent, height: 12)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(Palette.textPrimary)
                                .offset(x: 1)
                        }
                    }
                }
                .padding(12)
            }
            .frame(width: 170, height: 170)
            .shadow(color: Palette.shadow, radius: 12, x: 0, y: 6)

            VStack(alignment: .leading, spacing: 2) {
                Text(display.title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(isCurrent ? accent : Palette.textPrimary)
                    .lineLimit(1)
                Text(display.artist)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
        .frame(width: 170, alignment: .leading)
    }
}
