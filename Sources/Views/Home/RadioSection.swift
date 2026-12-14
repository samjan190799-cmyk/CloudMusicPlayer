import SwiftUI

/// «Радио» на главной: бесконечные станции по жанру и под настроение (как «Сет Моей волны»)
/// и настоящие эфирные радиостанции («Эфир»)
struct RadioSection: View {
    @ObservedObject private var radio = RadioPlayer.shared
    @ObservedObject private var access = AppleMusicAccess.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @ObservedObject private var playback = AppleSongPlayback.shared

    private enum Mode: String, CaseIterable, Identifiable {
        case genre
        case mood
        case live

        var id: String { rawValue }

        var title: String {
            switch self {
            case .genre: return "По жанру"
            case .mood: return "Под настроение"
            case .live: return "Эфир"
            }
        }
    }

    @AppStorage("radioMode") private var modeRaw = Mode.genre.rawValue
    @State private var showPlayed = false

    private var mode: Mode {
        // Подборки по жанру и настроению берутся из Apple Music, эфир работает и без него
        guard access.isAuthorized else { return .live }
        return Mode(rawValue: modeRaw) ?? .genre
    }

    private var modes: [Mode] {
        access.isAuthorized ? Mode.allCases : [.live]
    }

    private var stations: [RadioStation] {
        mode == .genre ? radio.genres : RadioStation.moods
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text("Радио")
                    .font(.appTitle)
                    .foregroundColor(Palette.textPrimary)
                Spacer()
                if mode == .live {
                    Button {
                        showPlayed = true
                    } label: {
                        Label("Что играло", systemImage: "clock.arrow.circlepath")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .foregroundColor(Palette.textSecondary)
                    }
                    .buttonStyle(PressableButtonStyle(scale: 0.95))
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            .sheet(isPresented: $showPlayed) {
                LivePlayedView()
            }

            if modes.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(modes) { item in
                            ChipButton(title: item.title, isSelected: mode == item) {
                                withAnimation(.easeInOut(duration: 0.2)) { modeRaw = item.rawValue }
                            }
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                    .padding(.vertical, 2)
                }
            }

            if mode == .live {
                LiveRadioShelf()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(stations) { station in
                            Button {
                                radio.toggle(station)
                            } label: {
                                RadioCard(
                                    station: station,
                                    isActive: radio.isPlaying(station),
                                    isPlaying: radio.isPlaying(station) && status.isPlaying,
                                    isLoading: radio.loadingStationID == station.id
                                )
                            }
                            .buttonStyle(PressableButtonStyle())
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                    .padding(.vertical, 4)
                }

                Text("Песни подбираются из Apple Music, звук — из YouTube. ♥ в плеере — в избранное.")
                    .font(.appCaption)
                    .foregroundColor(Palette.textTertiary)
                    .padding(.horizontal, Metrics.screenPadding)
            }
        }
        .onAppear {
            radio.loadGenresIfNeeded()
        }
    }
}

// MARK: - Эфир: настоящие радиостанции

/// Жанры эфира и станции выбранного жанра (каталог Radio Browser)
private struct LiveRadioShelf: View {
    @ObservedObject private var live = LiveRadio.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @ObservedObject private var charts = AppleMusicChartsModel.shared

    @AppStorage("liveRadioGenre") private var genreID = ""
    @State private var stations: [LiveStation] = []
    @State private var loadedGenreID: String? = nil
    @State private var failed = false
    /// Повторить загрузку каталога после сбоя
    @State private var attempt = 0

    private var genres: [LiveGenre] {
        let home = charts.homeRegion
        var list = LiveGenre.fixed
        if !home.isGlobal {
            let local = LiveGenre.popular(in: home.code)
            // «Русское» и «Популярное · Россия» — одно и то же
            list.removeAll { $0.countryCode == local.countryCode }
            list.insert(local, at: 0)
        }
        if !live.favoriteStations.isEmpty {
            list.insert(.favorites, at: 0)
        }
        return list
    }

    private var isFavoritesGenre: Bool {
        genre.id == LiveGenre.favorites.id
    }

    /// Станции на экране: любимые — сразу из памяти, остальные — из каталога
    private var shown: [LiveStation] {
        isFavoritesGenre ? live.favoriteStations : stations
    }

    private var isLoaded: Bool {
        isFavoritesGenre || loadedGenreID == genre.id
    }

    private var genre: LiveGenre {
        genres.first { $0.id == genreID } ?? genres[0]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(genres) { item in
                        LiveGenreChip(title: item.title, isSelected: item.id == genre.id) {
                            genreID = item.id
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.vertical, 2)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    if !isLoaded {
                        ForEach(0..<4, id: \.self) { _ in
                            LiveStationPlaceholder()
                        }
                    } else if shown.isEmpty {
                        Button {
                            loadedGenreID = nil
                            attempt += 1
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(failed ? "Каталог радиостанций не ответил. Проверьте интернет." : "В этом жанре пока нет станций")
                                    .font(.appCaption)
                                    .foregroundColor(Palette.textSecondary)
                                    .multilineTextAlignment(.leading)
                                Label("Повторить", systemImage: "arrow.clockwise")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .frame(width: 280, height: 150, alignment: .leading)
                        }
                        .buttonStyle(PressableButtonStyle())
                    } else {
                        ForEach(shown) { station in
                            Button {
                                tap(station)
                            } label: {
                                LiveStationCard(
                                    station: station,
                                    isActive: status.currentID == station.trackID,
                                    isPlaying: status.currentID == station.trackID && status.isPlaying,
                                    isFavorite: live.isFavorite(station.trackID)
                                )
                            }
                            .buttonStyle(PressableButtonStyle())
                            .contextMenu {
                                Button {
                                    live.toggleFavorite(station)
                                } label: {
                                    if live.isFavorite(station.trackID) {
                                        Label("Убрать из любимых станций", systemImage: "star.slash")
                                    } else {
                                        Label("В любимые станции", systemImage: "star")
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.vertical, 4)
            }

            Text("Настоящие радиостанции в прямом эфире. «Вперёд» в плеере — следующая станция, ♥ — сохранить звучащую песню, ★ (или долгое нажатие на станцию) — в «Мои станции».")
                .font(.appCaption)
                .foregroundColor(Palette.textTertiary)
                .padding(.horizontal, Metrics.screenPadding)
        }
        .onAppear {
            charts.refreshHomeRegion()
        }
        .task(id: "\(genre.id)#\(attempt)") {
            let current = genre
            failed = false
            // Любимые станции — без запроса к каталогу
            guard current.id != LiveGenre.favorites.id else { return }
            let list = await live.stations(for: current)
            guard current.id == genre.id else { return }
            stations = list
            failed = list.isEmpty
            loadedGenreID = current.id
        }
    }

    private func tap(_ station: LiveStation) {
        let player = AudioPlayerManager.shared
        if player.currentTrack?.id == station.trackID, player.playbackState != .stopped {
            if player.playbackState != .loading {
                HapticManager.shared.triggerImpact(style: .light)
                player.togglePlayPause()
            }
            return
        }
        live.play(station, in: shown)
    }
}

/// Небольшая «таблетка» жанра эфира
private struct LiveGenreChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accent) private var accent

    var body: some View {
        Button(action: {
            HapticManager.shared.triggerSelection()
            action()
        }) {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundColor(isSelected ? accent : Palette.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(
                    Capsule().fill(isSelected ? accent.opacity(0.15) : Palette.highlight)
                )
                .overlay(Capsule().strokeBorder(isSelected ? accent.opacity(0.5) : Palette.glassEdge, lineWidth: 0.8))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Карточка радиостанции: логотип, название, страна и битрейт
private struct LiveStationCard: View {
    let station: LiveStation
    let isActive: Bool
    let isPlaying: Bool
    var isFavorite = false

    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.white)
                    ArtworkView(
                        artwork: ArtworkKey(id: station.trackID, title: station.name, localCoverURL: nil, youTubeID: nil, remoteURL: station.faviconURL),
                        cornerRadius: 18,
                        maxPixel: 260,
                        symbol: "dot.radiowaves.left.and.right"
                    )
                }
                .frame(width: 120, height: 120)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(isActive ? accent : Color.clear, lineWidth: 2.5)
                )
                .overlay(alignment: .topLeading) {
                    if isFavorite {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.orange))
                            .padding(7)
                    }
                }

                Group {
                    if isActive {
                        PlayingBars(isAnimating: isPlaying, color: .white, height: 12)
                    } else {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
                .frame(width: 30, height: 30)
                .background(Circle().fill(isActive ? accent : Color.black.opacity(0.55)))
                .padding(7)
            }

            Text(station.name)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Palette.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if !station.subtitle.isEmpty {
                Text(station.subtitle)
                    .font(.appCaption)
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(width: 120, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Радиостанция \(station.name)")
    }
}

private struct LiveStationPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Palette.highlight)
                .frame(width: 120, height: 120)
            RoundedRectangle(cornerRadius: 4)
                .fill(Palette.highlight)
                .frame(width: 96, height: 12)
            RoundedRectangle(cornerRadius: 4)
                .fill(Palette.highlight)
                .frame(width: 70, height: 10)
        }
        .redacted(reason: .placeholder)
    }
}

/// Карточка станции: градиент, подпись и большая кнопка с названием
private struct RadioCard: View {
    let station: RadioStation
    let isActive: Bool
    let isPlaying: Bool
    let isLoading: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: station.colors, startPoint: .topLeading, endPoint: .bottomTrailing))

            // Мягкие «волны» поверх градиента
            Circle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 120, height: 120)
                .offset(x: 140, y: -34)
            Circle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 90, height: 90)
                .offset(x: 170, y: 38)

            VStack(alignment: .leading, spacing: 4) {
                Text(isActive ? "Сейчас играет" : station.caption)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.85))
                HStack(spacing: 8) {
                    Group {
                        if isLoading {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.8)
                        } else if isActive {
                            PlayingBars(isAnimating: isPlaying, color: .white, height: 14)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 15, weight: .bold))
                        }
                    }
                    .frame(width: 18)
                    Text(station.title)
                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundColor(.white)
            }
            .padding(.horizontal, 18)
        }
        .frame(width: 210, height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(isActive ? 0.7 : 0.15), lineWidth: isActive ? 2 : 1)
        )
        .shadow(color: (station.colors.last ?? .black).opacity(0.35), radius: 10, x: 0, y: 6)
        .accessibilityLabel("\(station.caption): \(station.title)")
    }
}
