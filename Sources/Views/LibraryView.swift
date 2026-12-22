import SwiftUI

/// Главный экран (Медиатека): плейлисты с обложками и список всех треков в стиле Obsidian Glass
struct LibraryView: View {
    @ObservedObject var downloadManager = DownloadManager.shared
    @ObservedObject var playerManager = AudioPlayerManager.shared
    @ObservedObject var playlistManager = PlaylistManager.shared
    @ObservedObject var deviceScanner = DeviceMediaScanner.shared

    @State private var searchText = ""
    @State private var selectedTrackForPlaylist: PlaylistTrack? = nil
    @State private var showingCreatePlaylistAlert = false
    @State private var newPlaylistName = ""
    @State private var showDocumentPicker = false

    var filteredLocalTracks: [LocalTrack] {
        if searchText.isEmpty {
            return downloadManager.localTracks
        } else {
            return downloadManager.localTracks.filter { track in
                track.title.localizedCaseInsensitiveContains(searchText) ||
                (track.artist?.localizedCaseInsensitiveContains(searchText) ?? false)
            }
        }
    }

    private var headerSubtitle: String {
        let tracks = TrackFormat.tracksCount(downloadManager.localTracks.count)
        let lists = playlistManager.playlists.count
        return lists > 0 ? "\(tracks) · плейлистов: \(lists)" : tracks
    }

    var body: some View {
        NavigationView {
            ZStack {
                // Глубокий обсидиановый фон
                AmbientBackgroundView()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 26) {
                        headerView

                        playlistsSection

                        localTracksSection
                    }
                    .padding(.bottom, 130)
                }
            }
            .navigationBarHidden(true)
            .sheet(item: $selectedTrackForPlaylist) { track in
                AddToPlaylistView(track: track)
            }
            .sheet(isPresented: $showingCreatePlaylistAlert) {
                CreatePlaylistDialog(isPresented: $showingCreatePlaylistAlert, playlistName: $newPlaylistName) {
                    playlistManager.createPlaylist(name: newPlaylistName)
                    newPlaylistName = ""
                }
            }
            .sheet(isPresented: $showDocumentPicker) {
                AudioDocumentPicker { urls in
                    deviceScanner.importFiles(from: urls)
                }
            }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
    }

    // MARK: - Хедер

    private var headerView: some View {
        ScreenHeader(title: "Медиатека", subtitle: headerSubtitle) {
            HStack(spacing: 10) {
                HeaderCircleButton(systemName: "square.and.arrow.down") {
                    showDocumentPicker = true
                }

                if let first = filteredLocalTracks.first {
                    HeaderCircleButton(systemName: "play.fill", filled: true) {
                        playTrack(first)
                    }
                }

                HeaderCircleButton(systemName: "plus") {
                    showingCreatePlaylistAlert = true
                }
            }
        }
    }

    // MARK: - Плейлисты

    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Плейлисты", count: playlistManager.playlists.count)

            if playlistManager.playlists.isEmpty {
                emptyPlaylistsCard
                    .padding(.horizontal, 24)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(playlistManager.playlists) { playlist in
                            NavigationLink(destination: PlaylistDetailView(playlist: playlist)) {
                                LibraryPlaylistCardView(playlist: playlist)
                            }
                            .buttonStyle(SpringScaleButtonStyle(scale: 0.96))
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 6)
                }
            }
        }
    }

    private var emptyPlaylistsCard: some View {
        HStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 50, height: 50)

                Image(systemName: "music.note.list")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Нет плейлистов")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundColor(.white)

                Text("Соберите треки в свои подборки")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.5))
            }

            Spacer()

            Button(action: {
                HapticManager.shared.triggerImpact(style: .light)
                showingCreatePlaylistAlert = true
            }) {
                Text("Создать")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.white)
                    .clipShape(Capsule())
            }
            .buttonStyle(SpringScaleButtonStyle())
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    // MARK: - Треки

    private var localTracksSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Все треки", count: filteredLocalTracks.count)

            if !downloadManager.localTracks.isEmpty {
                GlassSearchField(text: $searchText, placeholder: "Поиск по названию и исполнителю")
            }

            if downloadManager.localTracks.isEmpty {
                EmptyStateCard(
                    icon: "music.note.house",
                    title: "Медиатека пуста",
                    message: "Скачивайте музыку из облака и YouTube или импортируйте файлы кнопкой сверху."
                )
                .padding(.horizontal, 24)
            } else if filteredLocalTracks.isEmpty {
                EmptyStateCard(
                    icon: "magnifyingglass",
                    title: "Ничего не найдено",
                    message: "Попробуйте изменить запрос."
                )
                .padding(.horizontal, 24)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredLocalTracks) { track in
                        trackRow(track)
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }

    private func trackRow(_ track: LocalTrack) -> some View {
        let isCurrent = playerManager.currentTrack?.id == track.id
        let isPlaying = isCurrent && playerManager.playbackState == .playing
        return TrackListRow(
            trackId: track.id,
            title: track.title,
            subtitle: track.artist ?? "Неизвестный исполнитель",
            sourceName: track.source == .youtube ? "YouTube" : track.source.displayName,
            coverURL: track.localCoverURL,
            duration: track.duration,
            isCurrent: isCurrent,
            isPlaying: isPlaying,
            onTap: {
                HapticManager.shared.triggerSelection()
                playTrack(track)
            }
        ) {
            Button(action: {
                HapticManager.shared.triggerSelection()
                selectedTrackForPlaylist = track.toPlaylistTrack(customSourceName: "Медиатека")
            }) {
                RowIconButtonLabel(systemName: "plus")
            }
            .buttonStyle(SpringScaleButtonStyle())
        }
    }

    private func playTrack(_ track: LocalTrack) {
        let playerTrack = track.toPlayerTrack(customSourceName: "Медиатека")
        let allPlayerTracks = filteredLocalTracks.map {
            $0.toPlayerTrack(customSourceName: "Медиатека")
        }
        playerManager.play(track: playerTrack, in: allPlayerTracks)
    }
}

// MARK: - Карточка плейлиста (квадратная обложка + подпись)

private struct LibraryPlaylistCardView: View {
    let playlist: Playlist

    private let side: CGFloat = 164

    private var isFavorites: Bool {
        playlist.id == PlaylistManager.favoritesUUID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                cover
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(AppTheme.glassBorder, lineWidth: 0.9)
                    )
                    .shadow(color: Color.black.opacity(0.4), radius: 12, x: 0, y: 7)

                ZStack {
                    Circle().fill(Color.white)
                    Image(systemName: "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.black)
                        .offset(x: 1)
                }
                .frame(width: 34, height: 34)
                .shadow(color: Color.black.opacity(0.35), radius: 6, x: 0, y: 3)
                .padding(10)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Text(TrackFormat.tracksCount(playlist.tracks.count))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.5))
            }
            .frame(width: side, alignment: .leading)
        }
    }

    @ViewBuilder
    private var cover: some View {
        if let coverURL = playlist.coverURL,
           let uiImage = UIImage(contentsOfFile: coverURL.path) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
        } else if let first = playlist.tracks.first, !isFavorites {
            TrackThumbnail(
                trackId: first.id,
                sourceName: first.sourceName,
                localCoverURL: first.localCoverURL,
                size: side,
                cornerRadius: 0
            )
            .overlay(
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.35)],
                    startPoint: .center,
                    endPoint: .bottom
                )
            )
        } else {
            ZStack {
                LinearGradient(
                    colors: isFavorites
                        ? [Color(white: 0.34), Color(white: 0.10)]
                        : [Color(white: 0.20), Color(white: 0.06)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Image(systemName: isFavorites ? "heart.fill" : "music.note.list")
                    .font(.system(size: 46, weight: .light))
                    .foregroundColor(.white.opacity(isFavorites ? 0.85 : 0.3))
            }
        }
    }
}
