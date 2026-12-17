import SwiftUI
import MusicKit

/// Вкладка «Чарты»: чарт Apple Music, музыка играет из YouTube.
/// Без доступа к Apple Music показываем карточку доступа и запасной чарт YouTube.
struct AppleChartsSection<Fallback: View>: View {
    @ObservedObject private var charts = AppleMusicChartsModel.shared
    @ObservedObject private var playback = AppleSongPlayback.shared
    @ObservedObject private var access = AppleMusicAccess.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @Environment(\.accent) private var accent

    /// Лист «Мой регион»
    @State private var showRegionPicker = false

    private let fallback: Fallback

    init(@ViewBuilder fallback: () -> Fallback) {
        self.fallback = fallback()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if access.status == .authorized {
                regionButton
                regionChips
                chartContent
            } else {
                accessCard
                fallback
            }
        }
        .sheet(isPresented: $showRegionPicker) {
            NavigationStack {
                RegionSettingsView(isSheet: true)
            }
            .themed()
        }
        .onAppear {
            access.refresh()
            charts.loadIfNeeded()
        }
        .onChange(of: access.status) { newStatus in
            if newStatus == .authorized {
                charts.loadIfNeeded()
            }
        }
    }

    // MARK: Регионы

    /// Всегда на виду: страна чартов и вход в выбор своей страны (тот же «Мой регион», что в настройках)
    private var regionButton: some View {
        Button {
            HapticManager.shared.triggerSelection()
            showRegionPicker = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "globe")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Мой регион")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Palette.textSecondary)
                    Text(charts.homeRegion.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Palette.textPrimary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text("Выбрать")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(accent)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.textTertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surfaceStrong))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.stroke, lineWidth: 1))
            .padding(.horizontal, Metrics.screenPadding)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
        .accessibilityLabel("Мой регион: \(charts.homeRegion.title). Выбрать другой")
    }

    private var regionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(charts.regions) { region in
                    ChipButton(title: region.title, isSelected: charts.region == region) {
                        charts.select(region)
                    }
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
    }

    // MARK: Чарт

    @ViewBuilder
    private var chartContent: some View {
        let songs = charts.songs

        if songs.isEmpty {
            if charts.isLoading {
                HStack {
                    Spacer()
                    ProgressView()
                        .padding(.vertical, 40)
                    Spacer()
                }
            } else {
                EmptyStateView(
                    icon: "wifi.exclamationmark",
                    title: "Не получилось загрузить",
                    message: charts.errorMessage ?? "Проверьте интернет или выберите другой регион.",
                    actionTitle: "Повторить",
                    action: { charts.load(force: true) }
                )
            }
        } else {
            SectionHeader(title: "Чарт Apple Music", subtitle: "\(charts.region.title) · играет из YouTube")

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(Array(songs.prefix(8).enumerated()), id: \.element.id) { index, song in
                        Button {
                            charts.play(at: index)
                        } label: {
                            AppleChartCard(
                                song: song,
                                rank: index + 1,
                                isCurrent: isCurrent(song),
                                isPlaying: isPlaying(song),
                                isResolving: playback.resolving.contains(song.id)
                            )
                        }
                        .buttonStyle(PressableButtonStyle())
                        .contextMenu {
                            menuItems(for: song)
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }

            if songs.count > 8 {
                LazyVStack(spacing: 2) {
                    ForEach(Array(songs.enumerated().dropFirst(8)), id: \.element.id) { index, song in
                        row(song, number: index + 1) {
                            charts.play(at: index)
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
        }
    }

    private func row(_ song: AppleSong, number: Int, onPlay: @escaping () -> Void) -> some View {
        AppleSongRow(song: song, number: number, onPlay: onPlay)
    }

    @ViewBuilder
    private func menuItems(for song: AppleSong) -> some View {
        AppleSongMenu(song: song)
    }

    private func isCurrent(_ song: AppleSong) -> Bool {
        guard let id = playback.youTubeID(for: song) else { return false }
        return status.isCurrent(id)
    }

    private func isPlaying(_ song: AppleSong) -> Bool {
        guard let id = playback.youTubeID(for: song) else { return false }
        return status.isPlayingTrack(id)
    }

    // MARK: Доступ к Apple Music

    private var accessCard: some View {
        let denied = access.status == .denied || access.status == .restricted

        return HStack(alignment: .top, spacing: 14) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 44, height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(colors: [accent, accent.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
                )

            VStack(alignment: .leading, spacing: 4) {
                Text("Чарты Apple Music")
                    .font(.appRowTitle)
                    .foregroundColor(Palette.textPrimary)
                Text(denied
                     ? "Доступ к Apple Music запрещён. Разрешите его в настройках iOS — чарты появятся здесь, а музыка будет играть из YouTube."
                     : "Покажем настоящий топ Apple Music по странам, а музыка будет играть из YouTube. Подписка не нужна.")
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button(denied ? "Открыть настройки" : "Разрешить") {
                    access.requestAccess()
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Capsule().fill(accent))
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .glass(cornerRadius: Metrics.cardRadius)
        .padding(.horizontal, Metrics.screenPadding)
    }
}

// MARK: - Карточка чарта

private struct AppleChartCard: View {
    let song: AppleChartSong
    let rank: Int
    let isCurrent: Bool
    let isPlaying: Bool
    let isResolving: Bool

    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                ArtworkView(artwork: song.artworkKey, cornerRadius: 24, maxPixel: 500)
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
                        if isResolving {
                            ProgressView()
                                .scaleEffect(0.7)
                                .tint(Palette.textPrimary)
                        } else if isCurrent {
                            PlayingBars(isAnimating: isPlaying, color: accent, height: 12)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(Color.black.opacity(0.85))
                                .offset(x: 1)
                        }
                    }
                }
                .padding(12)
            }
            .frame(width: 170, height: 170)
            .shadow(color: Palette.shadow, radius: 12, x: 0, y: 6)

            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(isCurrent ? accent : Palette.textPrimary)
                    .lineLimit(1)
                Text(song.artist)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
        }
        .frame(width: 170, alignment: .leading)
    }
}
