import SwiftUI

// MARK: - Модель страницы канала

@MainActor
final class ChannelPageModel: ObservableObject {
    let channelId: String
    private let seedTitle: String

    @Published private(set) var info: YouTubeChannelAPI.Info?
    @Published private(set) var videos: [YouTubeTrack] = []
    @Published private(set) var isLoading = false
    @Published private(set) var hasLoaded = false
    @Published private(set) var failed = false
    @Published private(set) var canLoadMore = false

    @Published private(set) var playlists: [MusicItem] = []
    @Published private(set) var isPlaylistsLoading = false
    @Published private(set) var playlistsLoaded = false

    private var videosToken: String?

    init(channelId: String, title: String) {
        self.channelId = channelId
        self.seedTitle = title
    }

    private var uploaderName: String {
        if let title = info?.title, !title.isEmpty { return title }
        return seedTitle
    }

    func load(force: Bool = false) async {
        if isLoading { return }
        if !videos.isEmpty && !force { return }
        isLoading = true
        failed = false
        let page = await YouTubeChannelAPI.channelVideos(id: channelId, uploader: seedTitle)
        isLoading = false
        guard let page = page else {
            failed = true
            return
        }
        hasLoaded = true
        info = page.info
        videos = page.videos
        videosToken = page.nextToken
        canLoadMore = page.nextToken != nil
        for track in page.videos {
            YouTubeService.shared.rememberTrack(track)
        }
    }

    func loadMore() async {
        guard !isLoading, let token = videosToken else { return }
        isLoading = true
        let page = await YouTubeChannelAPI.channelVideos(id: channelId, uploader: uploaderName, continuation: token)
        isLoading = false
        // При сбое токен остаётся — подгрузка повторится при следующей прокрутке
        guard let page = page else { return }
        let existing = Set(videos.map(\.id))
        let fresh = page.videos.filter { !existing.contains($0.id) }
        videos.append(contentsOf: fresh)
        videosToken = page.nextToken
        canLoadMore = page.nextToken != nil
        for track in fresh {
            YouTubeService.shared.rememberTrack(track)
        }
    }

    func loadPlaylists() async {
        if playlistsLoaded || isPlaylistsLoading { return }
        isPlaylistsLoading = true
        let page = await YouTubeChannelAPI.channelPlaylists(id: channelId)
        isPlaylistsLoading = false
        guard let page = page else { return }
        playlists = page.items
        playlistsLoaded = true
    }
}

// MARK: - Страница канала

/// Официальный канал или лейбл: все видео с подгрузкой, плейлисты, быстрые «в избранное» и «скачать»
struct YouTubeChannelView: View {
    let seed: MusicItem

    private enum Tab: String, CaseIterable, Identifiable {
        case videos
        case playlists

        var id: String { rawValue }

        var title: String {
            switch self {
            case .videos: return "Видео"
            case .playlists: return "Плейлисты"
            }
        }
    }

    @StateObject private var model: ChannelPageModel
    @State private var tab: Tab = .videos
    @State private var palette: ArtworkPalette? = nil

    private var pagePalette: ArtworkPalette? {
        palette ?? ArtworkColor.initialPalette(for: coverKey)
    }

    init(seed: MusicItem) {
        self.seed = seed
        _model = StateObject(wrappedValue: ChannelPageModel(channelId: seed.id, title: seed.title))
    }

    private var name: String {
        if let title = model.info?.title, !title.isEmpty { return title }
        return seed.title
    }

    private var coverKey: ArtworkKey {
        ArtworkKey(
            id: seed.id,
            title: name,
            localCoverURL: nil,
            youTubeID: nil,
            remoteURL: model.info?.avatarURL ?? seed.thumbnailURL
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                header

                tabChips

                switch tab {
                case .videos:
                    videosContent
                case .playlists:
                    playlistsContent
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
        .task(id: tab) {
            if tab == .playlists {
                await model.loadPlaylists()
            }
        }
    }

    // MARK: Шапка

    private var header: some View {
        let key = coverKey

        return VStack(spacing: 16) {
            ArtworkView(artwork: key, cornerRadius: 85, maxPixel: 450, symbol: "music.mic") { image in
                let loaded = ArtworkColor.palette(from: image, cacheKey: key.cacheID)
                if loaded != palette {
                    withAnimation(.easeInOut(duration: 0.5)) { palette = loaded }
                }
            }
            .frame(width: 170, height: 170)
            .shadow(color: (pagePalette?.accent ?? Palette.shadow).opacity(0.35), radius: 28, x: 0, y: 16)

            VStack(spacing: 6) {
                Eyebrow(text: "Канал", color: (pagePalette?.ink ?? Palette.textSecondary).opacity(0.8))
                Text(name)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(Palette.textPrimary)
                    .multilineTextAlignment(.center)

                let subtitle = subtitleLine
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.appCaption)
                        .foregroundColor(Palette.textTertiary)
                        .multilineTextAlignment(.center)
                }

                if let description = model.info?.description, !description.isEmpty {
                    Text(description)
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
        .padding(.top, 8)
    }

    private var subtitleLine: String {
        var parts: [String] = []
        if let subscribers = model.info?.subscribers, !subscribers.isEmpty {
            parts.append(subscribers)
        } else if !seed.subtitle.isEmpty {
            parts.append(seed.subtitle)
        }
        return parts.joined(separator: " • ")
    }

    private var tabChips: some View {
        HStack(spacing: 8) {
            ForEach(Tab.allCases) { item in
                ChipButton(title: item.title, isSelected: tab == item) {
                    tab = item
                }
            }
            Spacer()
        }
        .padding(.horizontal, Metrics.screenPadding)
    }

    // MARK: Видео

    @ViewBuilder
    private var videosContent: some View {
        if model.videos.isEmpty {
            if model.failed && !model.isLoading {
                EmptyStateView(
                    icon: "wifi.exclamationmark",
                    title: "Не получилось загрузить",
                    message: "Проверьте интернет и попробуйте ещё раз.",
                    actionTitle: "Повторить"
                ) {
                    Task { await model.load(force: true) }
                }
            } else if model.hasLoaded && !model.isLoading {
                EmptyStateView(
                    icon: "play.rectangle",
                    title: "Видео не найдены",
                    message: "На этом канале нет доступных видео."
                )
            } else {
                HStack {
                    Spacer()
                    ProgressView()
                        .padding(.vertical, 40)
                    Spacer()
                }
            }
        } else {
            let queue = model.videos.map { $0.playerTrack() }

            VStack(alignment: .leading, spacing: 14) {
                PlayShuffleButtons {
                    AudioPlayerManager.shared.playInOrder(queue)
                } onShuffle: {
                    AudioPlayerManager.shared.playShuffled(queue)
                }
                .padding(.horizontal, Metrics.screenPadding)

                Text("Нажмите ♥, чтобы добавить трек в избранное — он сразу скачается в медиатеку")
                    .font(.appCaption)
                    .foregroundColor(Palette.textTertiary)
                    .padding(.horizontal, Metrics.screenPadding)

                MusicTrackList(tracks: model.videos, onReachEnd: {
                    if model.canLoadMore {
                        Task { await model.loadMore() }
                    }
                })
                .padding(.horizontal, Metrics.screenPadding)

                if model.canLoadMore {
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

    // MARK: Плейлисты

    @ViewBuilder
    private var playlistsContent: some View {
        if model.playlists.isEmpty {
            if model.isPlaylistsLoading || !model.playlistsLoaded {
                HStack {
                    Spacer()
                    ProgressView()
                        .padding(.vertical, 40)
                    Spacer()
                }
            } else {
                EmptyStateView(
                    icon: "music.note.list",
                    title: "Плейлистов нет",
                    message: "У этого канала нет публичных плейлистов."
                )
            }
        } else {
            let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                ForEach(model.playlists) { item in
                    MusicItemLink(item: item) {
                        MusicItemCard(item: item, width: 156)
                    }
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
    }
}
