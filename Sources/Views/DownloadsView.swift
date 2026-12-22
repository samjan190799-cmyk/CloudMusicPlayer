import SwiftUI

/// Вкладка Загрузок: офлайн-файлы, активные загрузки и занятая память в стиле Obsidian Glass
struct DownloadsView: View {
    @ObservedObject var downloadManager = DownloadManager.shared
    @ObservedObject var playerManager = AudioPlayerManager.shared
    @State private var searchText = ""
    @State private var selectedTrackForPlaylist: PlaylistTrack? = nil

    // Общий размер скачанных файлов
    var totalStorageSize: Int64 {
        downloadManager.localTracks.reduce(0) { $0 + $1.size }
    }

    // Фильтрованные треки
    var filteredTracks: [LocalTrack] {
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
        downloadManager.localTracks.isEmpty
            ? "Офлайн"
            : "Офлайн · \(formatBytes(totalStorageSize))"
    }

    var body: some View {
        NavigationView {
            ZStack {
                // Глубокий обсидиановый фон
                AmbientBackgroundView()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        headerView

                        if !downloadManager.localTracks.isEmpty {
                            storageDashboard
                        }

                        let activeList = downloadManager.activeDownloadsList
                        if !activeList.isEmpty {
                            activeDownloadsSection(activeList: activeList)
                        }

                        if downloadManager.localTracks.isEmpty {
                            EmptyStateCard(
                                icon: "arrow.down.circle",
                                title: "Нет скачанной музыки",
                                message: "Откройте «Облако» или «YouTube» и скачайте треки для прослушивания без интернета."
                            )
                            .padding(.horizontal, 24)
                        } else {
                            downloadedTracksSection
                        }
                    }
                    .padding(.bottom, 130)
                }
            }
            .navigationBarHidden(true)
            .sheet(item: $selectedTrackForPlaylist) { track in
                AddToPlaylistView(track: track)
            }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
    }

    // MARK: - Хедер

    private var headerView: some View {
        ScreenHeader(title: "Загрузки", subtitle: headerSubtitle) {
            if let first = filteredTracks.first {
                HeaderCircleButton(systemName: "play.fill", filled: true) {
                    playLocalTrack(first)
                }
            }
        }
    }

    // MARK: - Панель статистики памяти

    private var storageDashboard: some View {
        HStack(spacing: 0) {
            statColumn(
                icon: "waveform",
                value: "\(downloadManager.localTracks.count)",
                caption: "файлов"
            )

            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1, height: 38)

            statColumn(
                icon: "internaldrive",
                value: formatBytes(totalStorageSize),
                caption: "занято на устройстве"
            )
        }
        .padding(.vertical, 16)
        .glassCard(cornerRadius: 24)
        .padding(.horizontal, 24)
    }

    private func statColumn(icon: String, value: String, caption: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 40, height: 40)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white.opacity(0.9))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(caption)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.5))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Активные загрузки

    private func activeDownloadsSection(activeList: [ActiveDownload]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "Загружаются сейчас", count: activeList.count)

            VStack(spacing: 10) {
                ForEach(activeList, id: \.id) { download in
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .stroke(Color.white.opacity(0.14), lineWidth: 3)
                                .frame(width: 42, height: 42)

                            Circle()
                                .trim(from: 0, to: max(0.02, download.progress))
                                .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                .frame(width: 42, height: 42)
                                .rotationEffect(.degrees(-90))
                                .animation(.easeOut(duration: 0.3), value: download.progress)

                            Text("\(Int(download.progress * 100))")
                                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundColor(.white)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(download.title)
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text("Скачивание · \(download.source.displayName)")
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.5))
                                .lineLimit(1)
                        }

                        Spacer()
                    }
                    .padding(12)
                    .glassCard(cornerRadius: 20, highlighted: true)
                }
            }
            .padding(.horizontal, 24)
        }
    }

    // MARK: - Список скачанных треков

    private var downloadedTracksSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(title: "Скачанные файлы", count: filteredTracks.count)

            GlassSearchField(text: $searchText, placeholder: "Поиск среди скачанных")

            if filteredTracks.isEmpty {
                EmptyStateCard(
                    icon: "magnifyingglass",
                    title: "Ничего не найдено",
                    message: "Попробуйте изменить запрос."
                )
                .padding(.horizontal, 24)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredTracks) { track in
                        downloadedTrackRow(track)
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }

    private func downloadedTrackRow(_ track: LocalTrack) -> some View {
        let isCurrent = playerManager.currentTrack?.id == track.id
        let isPlaying = isCurrent && playerManager.playbackState == .playing
        let artist = track.artist ?? "Скачанный файл"

        return TrackListRow(
            trackId: track.id,
            title: track.title,
            subtitle: "\(artist) · \(formatBytes(track.size))",
            sourceName: track.source == .youtube ? "YouTube" : track.source.displayName,
            coverURL: track.localCoverURL,
            duration: track.duration,
            isCurrent: isCurrent,
            isPlaying: isPlaying,
            onTap: {
                HapticManager.shared.triggerSelection()
                playLocalTrack(track)
            }
        ) {
            Menu {
                Button(action: {
                    selectedTrackForPlaylist = track.toPlaylistTrack(customSourceName: "Загрузки")
                }) {
                    Label("Добавить в плейлист", systemImage: "plus.circle")
                }

                Button(role: .destructive, action: {
                    withAnimation {
                        downloadManager.deleteTrack(trackId: track.id)
                    }
                }) {
                    Label("Удалить файл", systemImage: "trash")
                }
            } label: {
                RowIconButtonLabel(systemName: "ellipsis")
            }
        }
    }

    // MARK: - Вспомогательные методы

    private func playLocalTrack(_ track: LocalTrack) {
        let allPlayerTracks = filteredTracks.map {
            $0.toPlayerTrack(customSourceName: "Загрузки")
        }
        if let target = allPlayerTracks.first(where: { $0.id == track.id }) {
            playerManager.play(track: target, in: allPlayerTracks)
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
