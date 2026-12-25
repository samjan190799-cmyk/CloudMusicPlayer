import SwiftUI

/// Какой список радио переставляется в листе «Порядок»
enum RadioReorderTarget: String, Identifiable {
    case liveGenres
    case liveStations
    case radioList

    var id: String { rawValue }
}

/// «Радио» на главной: бесконечные станции по жанру и под настроение (как «Сет Моей волны»)
/// и настоящие эфирные радиостанции («Эфир»)
struct RadioSection: View {
    @ObservedObject private var radio = RadioPlayer.shared
    @ObservedObject private var access = AppleMusicAccess.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @ObservedObject private var playback = AppleSongPlayback.shared
    @ObservedObject private var order = CustomOrder.shared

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
    /// Перестановка: эфир — в его полке, подборки Apple Music — здесь
    @State private var liveReorder: RadioReorderTarget? = nil
    @State private var radioReorder: RadioReorderTarget? = nil
    @State private var draggingRadio: String? = nil

    private var mode: Mode {
        // Без Apple Music у песен по жанру нет обложек и пометок Explicit, а эфир работает и без него
        guard access.isAuthorized else { return .live }
        return Mode(rawValue: modeRaw) ?? .genre
    }

    private var modes: [Mode] {
        access.isAuthorized ? Mode.allCases : [.live]
    }

    private var orderKey: String {
        mode == .genre ? CustomOrder.radioGenres : CustomOrder.radioMoods
    }

    /// Станции в своём порядке (перетаскивание)
    private var stations: [RadioStation] {
        order.apply(mode == .genre ? radio.genres : RadioStation.moods, key: orderKey) { $0.id }
    }

    private func moveRadio(_ dragging: String, over target: String) {
        order.set(CustomOrder.moving(dragging, over: target, in: stations.map { $0.id }), for: orderKey)
    }

    private var reorderMenu: some View {
        Menu {
            if mode == .live {
                Button {
                    liveReorder = .liveStations
                } label: {
                    Label("Порядок станций", systemImage: "dot.radiowaves.left.and.right")
                }
                Button {
                    liveReorder = .liveGenres
                } label: {
                    Label("Порядок жанров", systemImage: "tag")
                }
            } else {
                Button {
                    radioReorder = .radioList
                } label: {
                    Label(mode == .genre ? "Порядок жанров" : "Порядок настроений", systemImage: "arrow.up.arrow.down")
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Palette.textSecondary)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Palette.highlight))
                .overlay(Circle().strokeBorder(Palette.glassEdge, lineWidth: 0.8))
        }
        .accessibilityLabel("Изменить порядок")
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
                reorderMenu
            }
            .padding(.horizontal, Metrics.screenPadding)
            .sheet(isPresented: $showPlayed) {
                LivePlayedView()
            }
            .sheet(item: $radioReorder) { _ in
                ReorderSheet(
                    title: mode == .genre ? "Жанры радио" : "Настроения",
                    items: stations.map { ReorderItem(id: $0.id, title: $0.title, subtitle: $0.caption) },
                    onMove: { order.set($0, for: orderKey) },
                    onReset: { order.reset(orderKey) }
                )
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
                LiveRadioShelf(reorder: $liveReorder)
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
                            .reorderable(id: station.id, dragging: $draggingRadio) { dragging, target in
                                moveRadio(dragging, over: target)
                            }
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                    .padding(.vertical, 4)
                }

                Text("Станция не кончается и подстраивается под вас: ♥ — больше похожего, 👎 — меньше. Зажмите карточку и тяните, чтобы поменять порядок.")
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
    @ObservedObject private var order = CustomOrder.shared

    /// Лист «Порядок» (кнопка ⇅ в заголовке «Радио»)
    @Binding var reorder: RadioReorderTarget?

    @AppStorage("liveRadioGenre") private var genreID = ""
    @State private var draggingGenre: String? = nil
    @State private var draggingStation: String? = nil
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
        // Свой порядок жанров (перетаскивание)
        return order.apply(list, key: CustomOrder.liveGenres) { $0.id }
    }

    private var isFavoritesGenre: Bool {
        genre.id == LiveGenre.favorites.id
    }

    /// Станции на экране: любимые — сразу из памяти, остальные — из каталога (в своём порядке)
    private var shown: [LiveStation] {
        isFavoritesGenre ? live.favoriteStations : order.apply(stations, key: CustomOrder.liveStations(genre.id)) { $0.id }
    }

    private func moveGenre(_ dragging: String, over target: String) {
        order.set(CustomOrder.moving(dragging, over: target, in: genres.map { $0.id }), for: CustomOrder.liveGenres)
    }

    private func setStationOrder(_ ids: [String]) {
        if isFavoritesGenre {
            live.setFavoriteOrder(ids)
        } else {
            order.set(ids, for: CustomOrder.liveStations(genre.id))
        }
    }

    private func moveStation(_ dragging: String, over target: String) {
        setStationOrder(CustomOrder.moving(dragging, over: target, in: shown.map { $0.id }))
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
                        .reorderable(id: item.id, dragging: $draggingGenre) { dragging, target in
                            moveGenre(dragging, over: target)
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
                            .reorderable(id: station.id, dragging: $draggingStation) { dragging, target in
                                moveStation(dragging, over: target)
                            }
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.vertical, 4)
            }

            Text("Настоящие радиостанции в прямом эфире. «Вперёд» в плеере — следующая станция, ♥ — сохранить звучащую песню, ★ (или долгое нажатие на станцию) — в «Мои станции». Зажмите станцию или жанр и тяните, чтобы поменять порядок.")
                .font(.appCaption)
                .foregroundColor(Palette.textTertiary)
                .padding(.horizontal, Metrics.screenPadding)
        }
        .onAppear {
            charts.refreshHomeRegion()
        }
        .sheet(item: $reorder) { target in
            if target == .liveGenres {
                ReorderSheet(
                    title: "Жанры эфира",
                    items: genres.map { ReorderItem(id: $0.id, title: $0.title) },
                    onMove: { order.set($0, for: CustomOrder.liveGenres) },
                    onReset: { order.reset(CustomOrder.liveGenres) }
                )
            } else {
                ReorderSheet(
                    title: genre.title,
                    items: shown.map { ReorderItem(id: $0.id, title: $0.name, subtitle: $0.subtitle) },
                    footer: shown.isEmpty ? "Станции этого жанра ещё не загрузились." : nil,
                    onMove: { setStationOrder($0) },
                    onReset: isFavoritesGenre ? nil : { order.reset(CustomOrder.liveStations(genre.id)) }
                )
            }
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let selection = colorScheme.selection(accent)
        Button(action: {
            HapticManager.shared.triggerSelection()
            action()
        }) {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundColor(isSelected ? selection : Palette.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(
                    Capsule().fill(isSelected ? selection.opacity(0.15) : Palette.highlight)
                )
                .overlay(Capsule().strokeBorder(isSelected ? selection.opacity(0.5) : Palette.glassEdge, lineWidth: 0.8))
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
                        .strokeBorder(isActive ? accent : Palette.stroke, lineWidth: isActive ? 2.5 : 1)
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
        .accessibilityLabel("\(station.caption): \(station.title)")
    }
}
