import SwiftUI

/// Главная: приветствие, поиск, «Моя волна» (и «Микс дня»), быстрые плитки, недавнее, альбомы, плейлисты и новинки
struct HomeView: View {
    @ObservedObject private var store = LibraryStore.shared
    @ObservedObject private var playlists = PlaylistManager.shared
    @ObservedObject private var history = ListeningHistory.shared
    @ObservedObject private var savedAlbums = SavedAlbumsManager.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @ObservedObject private var artwork = NowPlayingArtwork.shared
    @AppStorage("dynamicPlayerColor") private var dynamicColor = true

    @ObservedObject private var order = CustomOrder.shared

    @State private var showCreatePlaylist = false
    @State private var showImporter = false
    @State private var showSectionOrder = false

    /// Разделы в своём порядке (лист «Настроить главную»)
    private var sections: [HomeSection] {
        order.apply(HomeSection.allCases, key: CustomOrder.homeSections) { $0.rawValue }
    }

    private var library: [LocalTrack] {
        store.tracks
    }

    private var favorites: Playlist? {
        playlists.playlists.first(where: { $0.id == PlaylistManager.favoritesUUID })
    }

    /// Когда меняется, из чего выбирать, — «Песня дня» выбирается заново (если её ещё нет)
    private var songOfDaySignature: String {
        "\(store.tracks.count)|\(history.entries.count)|\(favorites?.tracks.count ?? 0)"
    }

    var body: some View {
        NavigationStack {
            let allTracks = library

            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                    VStack(alignment: .leading, spacing: 16) {
                        header(trackCount: allTracks.count)
                        searchPill
                    }

                    if allTracks.isEmpty && history.entries.isEmpty {
                        onboarding
                    }

                    AppleMusicPromptCard()

                    ForEach(sections) { section in
                        sectionView(section, library: allTracks)
                    }

                    sectionOrderButton
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .task(id: songOfDaySignature) {
                SongOfDay.shared.refresh()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
                SongOfDay.shared.refresh()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                SongOfDay.shared.refresh()
            }
            .background(AppBackground(glow: status.hasTrack && dynamicColor ? artwork.palette.soft : nil))
            .hiddenNavigationBar()
            .createPlaylistAlert(isPresented: $showCreatePlaylist)
            .sheet(isPresented: $showSectionOrder) {
                ReorderSheet(
                    title: "Разделы главной",
                    items: sections.map { ReorderItem(id: $0.rawValue, title: $0.title, icon: $0.icon) },
                    footer: "Тяните за «≡» справа: разделы встанут на главной в этом порядке.",
                    onMove: { order.set($0, for: CustomOrder.homeSections) },
                    onReset: { order.reset(CustomOrder.homeSections) }
                )
            }
            .sheet(isPresented: $showImporter) {
                AudioDocumentPicker { urls in
                    DeviceMediaScanner.shared.importFiles(from: urls)
                    AppRouter.shared.showToast("Импортируем \(Formatters.tracks(urls.count))", icon: "square.and.arrow.down.fill")
                }
                .ignoresSafeArea()
            }
        }
    }

    // MARK: - Разделы

    @ViewBuilder
    private func sectionView(_ section: HomeSection, library: [LocalTrack]) -> some View {
        switch section {
        case .wave:
            MyWaveHero {
                playDailyMix(library: library)
            }
        case .songOfDay:
            SongOfDayCard()
        case .radio:
            RadioSection()
        case .releases:
            FollowedReleasesSection()
        case .quickTiles:
            quickTiles(library: library)
        case .recent:
            recentSection
        case .albums:
            albumsSection
        case .playlists:
            playlistsSection
        case .top:
            topSection
        case .newInLibrary:
            newInLibrarySection(library)
        }
    }

    /// Внизу главной: поменять порядок разделов
    private var sectionOrderButton: some View {
        Button {
            HapticManager.shared.triggerSelection()
            showSectionOrder = true
        } label: {
            Label("Настроить главную", systemImage: "arrow.up.arrow.down")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundColor(Palette.textSecondary)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(Capsule().fill(Palette.highlight))
                .overlay(Capsule().strokeBorder(Palette.glassEdge, lineWidth: 0.8))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.96))
        .frame(maxWidth: .infinity)
        .accessibilityHint("Поменять порядок разделов главной")
    }

    // MARK: - Шапка

    private func header(trackCount: Int) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(greeting)
                    .font(.appLargeTitle)
                    .foregroundColor(Palette.textPrimary)
                    // Тайное место: долгое нажатие на приветствие — встроенный сюрприз (если он есть)
                    .onLongPressGesture(minimumDuration: 1.2) {
                        SurpriseCenter.shared.openBuiltIn()
                    }
                Text(trackCount > 0 ? "В медиатеке \(Formatters.tracks(trackCount))" : "Ваша музыка — без подписок")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Palette.textSecondary)
            }
            Spacer()
            CircleIconButton(systemName: "shazam.logo.fill", size: 44, iconSize: 20) {
                AppRouter.shared.isShazamPresented = true
            }
            .accessibilityLabel("Shazam: узнать песню")
        }
        .padding(.horizontal, Metrics.screenPadding)
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Доброе утро"
        case 12..<17: return "Добрый день"
        case 17..<23: return "Добрый вечер"
        default: return "Доброй ночи"
        }
    }

    /// Строка поиска — ведёт на вкладку «Поиск»
    private var searchPill: some View {
        Button {
            AppRouter.shared.select(.search)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.textTertiary)
                Text("Треки, альбомы, каналы")
                    .font(.appBody)
                    .foregroundColor(Palette.textTertiary)
                Spacer()
                SearchArrow()
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .frame(height: 48)
            .controlBackground(cornerRadius: 24)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
        .padding(.horizontal, Metrics.screenPadding)
        .accessibilityLabel("Поиск")
    }

    // MARK: - Микс дня

    /// «Микс дня» из медиатеки, избранного и истории (кнопка на карточке «Моей волны»)
    private func playDailyMix(library: [LocalTrack]) {
        let favoriteTracks = favorites?.tracks ?? []
        let mix = Mixes.dailyMix(library: library, favorites: favoriteTracks, history: history)
        guard !mix.isEmpty else {
            AppRouter.shared.showToast("Добавьте музыку, чтобы собрать микс", icon: "sparkles")
            return
        }
        HapticManager.shared.triggerImpact(style: .medium)
        AudioPlayerManager.shared.playInOrder(mix)
    }

    // MARK: - Быстрые плитки

    private func quickTiles(library: [LocalTrack]) -> some View {
        let favoriteTracks = favorites?.tracks ?? []
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

        return LazyVGrid(columns: columns, spacing: 12) {
            if let favorites = favorites {
                NavigationLink {
                    PlaylistDetailView(playlistID: favorites.id)
                } label: {
                    QuickTile(
                        title: "Избранное",
                        subtitle: Formatters.tracks(favoriteTracks.count),
                        icon: "heart.fill",
                        colors: [Color(red: 0.98, green: 0.62, blue: 0.72), Color(red: 0.62, green: 0.50, blue: 0.92)]
                    )
                }
                .buttonStyle(PressableButtonStyle())
            }

            NavigationLink {
                DownloadsView()
            } label: {
                DownloadsQuickTile()
            }
            .buttonStyle(PressableButtonStyle())

            Button {
                guard !library.isEmpty else {
                    AppRouter.shared.showToast("Медиатека пока пуста", icon: "music.note")
                    return
                }
                HapticManager.shared.triggerImpact(style: .medium)
                AudioPlayerManager.shared.playShuffled(library.map { $0.toPlayerTrack() })
            } label: {
                QuickTile(
                    title: "Перемешать всё",
                    subtitle: Formatters.tracks(library.count),
                    icon: "shuffle",
                    colors: [Color(red: 1.0, green: 0.78, blue: 0.52), Color(red: 0.95, green: 0.52, blue: 0.48)]
                )
            }
            .buttonStyle(PressableButtonStyle())

            Button {
                showImporter = true
            } label: {
                QuickTile(
                    title: "Импорт файлов",
                    subtitle: "MP3, M4A, FLAC",
                    icon: "square.and.arrow.down.fill",
                    colors: [Color(red: 0.56, green: 0.80, blue: 0.98), Color(red: 0.46, green: 0.54, blue: 0.94)]
                )
            }
            .buttonStyle(PressableButtonStyle())
        }
        .padding(.horizontal, Metrics.screenPadding)
    }

    // MARK: - Первый запуск

    private var onboarding: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("С чего начать")
                .font(.appTitle)
                .foregroundColor(Palette.textPrimary)

            OnboardingRow(icon: "magnifyingglass", title: "Найдите музыку", subtitle: "Песни, альбомы, исполнители и каналы YouTube") {
                AppRouter.shared.select(.search)
            }
            OnboardingRow(icon: "square.and.arrow.down.fill", title: "Импортируйте файлы", subtitle: "MP3, M4A, FLAC и другие из приложения «Файлы»") {
                showImporter = true
            }
            SignInRow()
        }
        .padding(.horizontal, Metrics.screenPadding)
    }

    // MARK: - Недавно

    @ViewBuilder
    private var recentSection: some View {
        let recent = history.recentTracks(limit: 6)
        if !recent.isEmpty {
            let queue = recent.map { $0.toPlayerTrack() }
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Недавно")
                VStack(spacing: 4) {
                    ForEach(Array(recent.enumerated()), id: \.element.id) { index, track in
                        let display = track.display
                        Button {
                            TrackActions.playOrToggle(queue[index], in: queue)
                        } label: {
                            TrackRow(
                                artwork: track.artworkKey,
                                title: display.title,
                                subtitle: display.artist,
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
        }
    }

    // MARK: - Альбомы

    @ViewBuilder
    private var albumsSection: some View {
        let items = savedAlbums.collections
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Ваши альбомы", actionTitle: "Все") {
                    AppRouter.shared.select(.library)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items.prefix(15)) { collection in
                            NavigationLink {
                                SavedCollectionDestination(collection: collection)
                            } label: {
                                MusicItemCard(item: collection.musicItem, width: 150, artwork: collection.artworkKey)
                            }
                            .buttonStyle(PressableButtonStyle())
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - Плейлисты

    private var playlistsSection: some View {
        let userPlaylists = playlists.playlists.filter { $0.id != PlaylistManager.favoritesUUID }

        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "Ваши плейлисты",
                actionTitle: userPlaylists.isEmpty ? nil : "Все",
                action: userPlaylists.isEmpty ? nil : { AppRouter.shared.select(.library) }
            )
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(userPlaylists) { playlist in
                        NavigationLink {
                            PlaylistDetailView(playlistID: playlist.id)
                        } label: {
                            PlaylistCard(playlist: playlist)
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                    Button {
                        showCreatePlaylist = true
                    } label: {
                        NewPlaylistCard()
                    }
                    .buttonStyle(PressableButtonStyle())
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Часто слушаете

    @ViewBuilder
    private var topSection: some View {
        let top = history.topTracks(limit: 5)
        if top.count >= 3 {
            let queue = top.map { $0.toPlayerTrack() }
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Часто слушаете")
                VStack(spacing: 4) {
                    ForEach(Array(top.enumerated()), id: \.element.id) { index, track in
                        let display = track.display
                        Button {
                            TrackActions.playOrToggle(queue[index], in: queue)
                        } label: {
                            TrackRow(
                                artwork: track.artworkKey,
                                title: display.title,
                                subtitle: display.artist,
                                isCurrent: status.isCurrent(track.id),
                                isPlaying: status.isPlayingTrack(track.id),
                                number: index + 1,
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
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
        }
    }

    // MARK: - Новое в медиатеке

    @ViewBuilder
    private func newInLibrarySection(_ allTracks: [LocalTrack]) -> some View {
        let newest = Array(allTracks.sorted { $0.inLibrarySince > $1.inLibrarySince }.prefix(12))
        if !newest.isEmpty {
            let queue = newest.map { $0.toPlayerTrack() }
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Новое в медиатеке", actionTitle: "Все") {
                    AppRouter.shared.select(.library)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(newest.enumerated()), id: \.element.id) { index, track in
                            let display = track.display
                            Button {
                                TrackActions.playOrToggle(queue[index], in: queue)
                            } label: {
                                MediaCard(
                                    artwork: track.artworkKey,
                                    title: display.title,
                                    subtitle: display.artist,
                                    isCurrent: status.isCurrent(track.id),
                                    isPlaying: status.isPlayingTrack(track.id)
                                )
                            }
                            .buttonStyle(PressableButtonStyle())
                            .contextMenu {
                                TrackMenuItems(track: queue[index])
                            }
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

// MARK: - Плитка быстрого доступа

private struct QuickTile: View {
    let title: String
    let subtitle: String
    let icon: String
    let colors: [Color]

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 46, height: 46)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .glass(cornerRadius: 20)
    }
}

/// Плитка «Скачанное» — отдельная вью, чтобы прогресс загрузок не перерисовывал всю главную
private struct DownloadsQuickTile: View {
    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        QuickTile(
            title: "Скачанное",
            subtitle: downloads.activeDownloads.isEmpty
                ? Formatters.tracks(downloads.localTracks.count)
                : "Загружается: \(downloads.activeDownloads.count)",
            icon: "arrow.down.circle.fill",
            colors: [Color(red: 0.52, green: 0.86, blue: 0.74), Color(red: 0.28, green: 0.64, blue: 0.68)]
        )
    }
}

// MARK: - Строка онбординга

/// Отдельный вид: аккаунт меняется при каждой сверке, и главная перерисовывалась бы вместе с ним целиком
private struct SignInRow: View {
    @ObservedObject private var account = Account.shared

    var body: some View {
        if !account.isIn {
            OnboardingRow(icon: "laptopcomputer.and.iphone", title: "Войдите в аккаунт", subtitle: "Песни с другого вашего устройства появятся и здесь") {
                AppRouter.shared.accountToOpen = .init()
            }
        }
    }
}

private struct OnboardingRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let action: () -> Void

    @Environment(\.accent) private var accent

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(accent)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(accent.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.appRowTitle)
                        .foregroundColor(Palette.textPrimary)
                    Text(subtitle)
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Palette.textTertiary)
            }
            .padding(14)
            .glass(cornerRadius: 22)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
    }
}

/// Разделы главной, которые можно переставлять («Настроить главную»)
enum HomeSection: String, CaseIterable, Identifiable {
    case wave
    case songOfDay
    case radio
    case releases
    case quickTiles
    case recent
    case albums
    case playlists
    case top
    case newInLibrary

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wave: return "Моя волна"
        case .songOfDay: return "Песня дня"
        case .radio: return "Радио"
        case .releases: return "Новое у ваших исполнителей"
        case .quickTiles: return "Избранное, скачанное и импорт"
        case .recent: return "Недавно"
        case .albums: return "Ваши альбомы"
        case .playlists: return "Ваши плейлисты"
        case .top: return "Часто слушаете"
        case .newInLibrary: return "Новое в медиатеке"
        }
    }

    var icon: String {
        switch self {
        case .wave: return "waveform"
        case .songOfDay: return "sun.max"
        case .radio: return "dot.radiowaves.left.and.right"
        case .releases: return "bell.badge"
        case .quickTiles: return "square.grid.2x2"
        case .recent: return "clock"
        case .albums: return "square.stack"
        case .playlists: return "music.note.list"
        case .top: return "flame"
        case .newInLibrary: return "sparkles"
        }
    }
}
