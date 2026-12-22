import SwiftUI

/// Shazam: узнать песню вокруг и сразу слушать, скачать в медиатеку, добавить в избранное или плейлист
struct ShazamView: View {
    @ObservedObject private var shazam = ShazamService.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent

    @State private var palette: ArtworkPalette? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 26) {
                    listenButton
                        .padding(.top, 8)

                    statusText

                    switch shazam.state {
                    case .searching(let record):
                        resultCard(record, isSearching: true)
                    case .result(let record):
                        resultCard(record, isSearching: false)
                    case .notFound:
                        messageCard(
                            icon: "questionmark.circle",
                            title: "Не удалось узнать песню",
                            message: "Поднесите iPhone ближе к источнику звука и попробуйте ещё раз."
                        )
                    case .failed(let message):
                        messageCard(icon: "exclamationmark.triangle", title: "Что-то пошло не так", message: message)
                    case .idle, .listening:
                        EmptyView()
                    }

                    historySection
                }
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
            .artworkAccent(palette)
            .background(AppBackground(palette: palette))
            .navigationTitle("Shazam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") {
                        dismiss()
                    }
                }
            }
        }
        .onDisappear {
            shazam.cancel()
        }
        .onChange(of: shazam.state) { state in
            if case .idle = state {
                palette = nil
            } else if case .listening = state {
                palette = nil
            }
        }
    }

    // MARK: Кнопка

    private var listenButton: some View {
        let isListening = shazam.isListening

        return TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isListening)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    let phase = (time / 1.8 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
                    Circle()
                        .stroke(accent.opacity(isListening ? (1 - phase) * 0.55 : 0), lineWidth: 2.5)
                        .frame(width: 180 + CGFloat(phase) * 110, height: 180 + CGFloat(phase) * 110)
                }

                Button {
                    if isListening {
                        shazam.cancel()
                    } else {
                        shazam.start()
                    }
                } label: {
                    Image(systemName: "shazam.logo.fill")
                        .font(.system(size: 92, weight: .regular))
                        .foregroundColor(.white)
                        .frame(width: 180, height: 180)
                        .background(
                            Circle()
                                .fill(accent)
                                .shadow(color: accent.opacity(0.45), radius: 24, x: 0, y: 12)
                        )
                        .scaleEffect(isListening ? 1.0 + 0.03 * CGFloat(sin(time * 4)) : 1.0)
                }
                .buttonStyle(PressableButtonStyle(scale: 0.94))
                .accessibilityLabel(isListening ? "Остановить" : "Узнать песню")
            }
            .frame(width: 300, height: 300)
        }
    }

    private var statusText: some View {
        let text: String
        switch shazam.state {
        case .listening:
            text = "Слушаю… Поднесите iPhone к музыке"
        case .searching:
            text = "Нашли! Ищем песню в YouTube Music…"
        case .result:
            text = "Нажмите ещё раз, чтобы узнать другую песню"
        default:
            text = "Нажмите, чтобы узнать, что играет"
        }
        return Text(text)
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .foregroundColor(Palette.textSecondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, -10)
    }

    // MARK: Результат

    private func artworkKey(for record: ShazamRecord) -> ArtworkKey {
        ArtworkKey(
            id: "shazam:" + record.id,
            title: record.title,
            localCoverURL: nil,
            youTubeID: record.artworkURL == nil ? record.youTubeID : nil,
            remoteURL: record.artworkURL
        )
    }

    private func resultCard(_ record: ShazamRecord, isSearching: Bool) -> some View {
        let key = artworkKey(for: record)

        return VStack(spacing: 16) {
            // Обложка в рамке с паспарту в тон и свечением из самой обложки
            FramedArtwork(
                artwork: key,
                cornerRadius: 20,
                maxPixel: 600,
                mat: 10,
                glowRadius: 24,
                onPalette: { loaded in
                    if loaded != palette {
                        withAnimation(.easeInOut(duration: 0.5)) { palette = loaded }
                    }
                }
            )
            .frame(width: 220, height: 220)

            VStack(spacing: 5) {
                Eyebrow(text: "Найдено Shazam", color: accent)
                Text(record.title)
                    .font(.appHeroTitle)
                    .foregroundColor(Palette.textPrimary)
                    .multilineTextAlignment(.center)
                if !record.artist.isEmpty {
                    Text(record.artist)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(Palette.textSecondary)
                        .multilineTextAlignment(.center)
                }
            }

            if isSearching {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Ищем в YouTube Music…")
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                }
                .padding(.vertical, 8)
            } else if let track = record.youTubeTrack {
                ShazamActions(track: track, onAddToPlaylist: { addToPlaylist(track) })
            } else {
                Text("Эту песню не нашли в YouTube Music. Попробуйте найти её в поиске по названию.")
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .glass(cornerRadius: 28, tint: palette?.soft)
        .padding(.horizontal, Metrics.screenPadding)
    }

    private func messageCard(icon: String, title: String, message: String) -> some View {
        EmptyStateView(icon: icon, title: title, message: message, actionTitle: "Попробовать снова") {
            shazam.start()
        }
    }

    /// Лист «В плейлист» показывает корень приложения — сначала закрываем Shazam
    private func addToPlaylist(_ track: YouTubeTrack) {
        let playlistTrack = track.playerTrack().toPlaylistTrack()
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            AppRouter.shared.addToPlaylist(playlistTrack)
        }
    }

    // MARK: История

    @ViewBuilder
    private var historySection: some View {
        let records = shazam.history
        if !records.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Недавно найденные")
                VStack(spacing: 4) {
                    ForEach(records) { record in
                        historyRow(record)
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
        }
    }

    private func historyRow(_ record: ShazamRecord) -> some View {
        let track = record.youTubeTrack
        let playerTrack = track?.playerTrack()
        let subtitle = record.artist.isEmpty
            ? Self.dateFormatter.string(from: record.foundAt)
            : "\(record.artist) · \(Self.dateFormatter.string(from: record.foundAt))"

        return Button {
            if let playerTrack = playerTrack {
                HapticManager.shared.triggerImpact(style: .medium)
                TrackActions.playOrToggle(playerTrack, in: [playerTrack])
            }
        } label: {
            TrackRow(
                artwork: artworkKey(for: record),
                title: record.title,
                subtitle: subtitle,
                isCurrent: track.map { status.isCurrent($0.id) } ?? false,
                isPlaying: track.map { status.isPlayingTrack($0.id) } ?? false
            ) {
                HStack(spacing: 0) {
                    if let track = track {
                        LiveDownloadButton(trackID: track.id) {
                            HapticManager.shared.triggerImpact(style: .light)
                            DownloadManager.shared.downloadYouTubeTrack(track)
                        }
                    }
                    Menu {
                        if let playerTrack = playerTrack {
                            TrackMenuItems(track: playerTrack)
                            Divider()
                        }
                        Button(role: .destructive) {
                            shazam.removeFromHistory(record)
                        } label: {
                            Label("Убрать из истории", systemImage: "trash")
                        }
                    } label: {
                        MoreMenuLabel()
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMM, HH:mm"
        return formatter
    }()
}

// MARK: - Действия с найденной песней

/// Кнопки результата. Отдельная вью: следит за прогрессом загрузки и избранным, не перерисовывая весь экран.
private struct ShazamActions: View {
    let track: YouTubeTrack
    let onAddToPlaylist: () -> Void

    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var playlists = PlaylistManager.shared

    var body: some View {
        let playerTrack = track.playerTrack()
        let isFavorite = playlists.isTrackFavorite(trackId: track.id)
        let downloadStatus = downloads.getDownloadStatus(for: track.id)

        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    HapticManager.shared.triggerImpact(style: .medium)
                    TrackActions.playOrToggle(playerTrack, in: [playerTrack])
                } label: {
                    Label("Слушать", systemImage: "play.fill")
                }
                .buttonStyle(PrimaryCapsuleButtonStyle())

                Button {
                    addToLibrary()
                } label: {
                    libraryLabel(downloadStatus)
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
                .disabled(isInLibrary(downloadStatus))
            }

            HStack(spacing: 12) {
                Button {
                    playlists.toggleFavorite(track: playerTrack.toPlaylistTrack())
                    HapticManager.shared.triggerImpact(style: .light)
                } label: {
                    Label(isFavorite ? "В избранном" : "В избранное", systemImage: isFavorite ? "heart.fill" : "heart")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())

                Button(action: onAddToPlaylist) {
                    Label("В плейлист", systemImage: "text.badge.plus")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }
        }
    }

    private func isInLibrary(_ status: DownloadStatus) -> Bool {
        if case .downloaded = status { return true }
        return false
    }

    @ViewBuilder
    private func libraryLabel(_ status: DownloadStatus) -> some View {
        switch status {
        case .downloaded:
            Label("В медиатеке", systemImage: "checkmark")
        case .downloading(let progress):
            Label("\(Int(progress * 100))%", systemImage: "arrow.down.circle")
        default:
            Label("В медиатеку", systemImage: "plus")
        }
    }

    /// «В медиатеку» — скачиваем песню: скачанное сразу появляется в медиатеке и играет без интернета
    private func addToLibrary() {
        switch downloads.getDownloadStatus(for: track.id) {
        case .downloaded, .downloading:
            return
        default:
            break
        }
        DownloadManager.shared.downloadYouTubeTrack(track)
        HapticManager.shared.triggerNotification(type: .success)
        AppRouter.shared.showToast("Скачиваем «\(track.title)» в медиатеку", icon: "arrow.down.circle.fill")
    }
}
