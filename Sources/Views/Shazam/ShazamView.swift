import SwiftUI

/// Shazam: узнать песню вокруг и сразу слушать, добавить в избранное или плейлист, скачать в медиатеку
struct ShazamView: View {
    @ObservedObject private var shazam = ShazamService.shared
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
                    case .result(let record):
                        resultCard(record)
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
        .onAppear {
            shazam.prepareHistory()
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

    private func resultCard(_ record: ShazamRecord) -> some View {
        VStack(spacing: 16) {
            // Обложка в рамке с паспарту в тон и свечением из самой обложки
            FramedArtwork(
                artwork: record.artworkKey,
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

            ShazamActions(song: record.song)
        }
        .padding(.vertical, 20)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .glass(cornerRadius: 28, tint: palette?.soft)
        .padding(.horizontal, Metrics.screenPadding)
    }

    private func messageCard(icon: String, title: String, message: String) -> some View {
        EmptyStateView(icon: icon, title: title, message: message, actionTitle: "Попробовать снова") {
            shazam.start()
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
                        ShazamHistoryRow(record: record)
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
        }
    }
}

private extension ShazamRecord {
    var artworkKey: ArtworkKey {
        ArtworkKey(
            id: "shazam:" + id,
            title: title,
            localCoverURL: nil,
            youTubeID: artworkURL == nil ? youTubeID : nil,
            remoteURL: artworkURL
        )
    }
}

// MARK: - Действия с найденной песней

/// Кнопки результата. Видны сразу: звук ещё ищется, а песню уже можно включить или добавить в избранное.
/// Отдельная вью: следит за поиском, загрузкой и избранным, не перерисовывая весь экран
private struct ShazamActions: View {
    let song: AppleSong

    @ObservedObject private var playback = AppleSongPlayback.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var playlists = PlaylistManager.shared
    @ObservedObject private var status = PlaybackStatus.shared

    var body: some View {
        let youTubeID = playback.youTubeID(for: song)
        let isPlaying = youTubeID.map(status.isPlayingTrack) ?? false
        let isFavorite = playback.isFavorite(song)
        let download = youTubeID.map { downloads.getDownloadStatus(for: $0) } ?? .notDownloaded

        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    HapticManager.shared.triggerImpact(style: .medium)
                    playback.play([song], at: 0)
                } label: {
                    Label(isPlaying ? "Пауза" : "Слушать", systemImage: isPlaying ? "pause.fill" : "play.fill")
                }
                .buttonStyle(PrimaryCapsuleButtonStyle())

                Button {
                    HapticManager.shared.triggerImpact(style: .light)
                    playback.toggleFavorite(song)
                } label: {
                    Label(isFavorite ? "В избранном" : "В избранное", systemImage: isFavorite ? "heart.fill" : "heart")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            HStack(spacing: 10) {
                Button {
                    HapticManager.shared.triggerImpact(style: .light)
                    playback.download(song)
                } label: {
                    libraryLabel(download)
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
                .disabled(!canDownload(download))

                Button {
                    playback.withPlayerTrack(song) { track in
                        AppRouter.shared.addToPlaylist(track.toPlaylistTrack())
                    }
                } label: {
                    Label("В плейлист", systemImage: "text.badge.plus")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)

            if playback.resolving.contains(song.id) {
                HStack(spacing: 10) {
                    ProgressView()
                    note("Ищем звук на YouTube…")
                }
                .padding(.top, 4)
            } else if let failure = playback.failures[song.id] {
                VStack(spacing: 10) {
                    note(failure)
                    Button("Искать ещё раз") {
                        playback.prepare(song)
                    }
                    .buttonStyle(SecondaryCapsuleButtonStyle())
                }
                .padding(.top, 4)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.appSubheadline)
            .foregroundColor(Palette.textSecondary)
            .multilineTextAlignment(.center)
    }

    /// Скачанную и ту, что уже качается, второй раз не скачать
    private func canDownload(_ status: DownloadStatus) -> Bool {
        switch status {
        case .notDownloaded, .failed: return true
        case .downloading, .downloaded: return false
        }
    }

    /// «В медиатеку» — скачать: скачанное сразу появляется в медиатеке и играет без интернета
    @ViewBuilder
    private func libraryLabel(_ status: DownloadStatus) -> some View {
        switch status {
        case .downloaded:
            Label("В медиатеке", systemImage: "checkmark")
        case .downloading(let progress):
            Label("\(Int(progress * 100))%", systemImage: "arrow.down.circle")
        case .notDownloaded, .failed:
            Label("В медиатеку", systemImage: "plus")
        }
    }
}

// MARK: - Строка истории

/// Нажатие включает песню; ♥, загрузка и меню — как в остальных списках
private struct ShazamHistoryRow: View {
    let record: ShazamRecord

    @ObservedObject private var playback = AppleSongPlayback.shared
    @ObservedObject private var status = PlaybackStatus.shared

    var body: some View {
        let song = record.song
        let youTubeID = playback.youTubeID(for: song)
        let date = Self.dateFormatter.string(from: record.foundAt)

        Button {
            HapticManager.shared.triggerImpact(style: .medium)
            playback.play([song], at: 0)
        } label: {
            TrackRow(
                artwork: record.artworkKey,
                title: record.title,
                subtitle: record.artist.isEmpty ? date : "\(record.artist) · \(date)",
                isCurrent: youTubeID.map(status.isCurrent) ?? false,
                isPlaying: youTubeID.map(status.isPlayingTrack) ?? false,
                song: song
            ) {
                HStack(spacing: 0) {
                    AppleSongFavoriteButton(song: song)
                    AppleSongDownloadButton(song: song)
                    Menu {
                        AppleSongMenu(song: song)
                        Divider()
                        Button(role: .destructive) {
                            ShazamService.shared.removeFromHistory(record)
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
