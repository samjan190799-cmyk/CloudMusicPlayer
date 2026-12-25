import SwiftUI
import MediaPlayer
import AVKit

/// Полноэкранный плеер. Обложка занимает верх экрана и плавно перетекает в фон своего цвета —
/// у каждого трека получается свой экран. Вместо полосы прогресса — «волна».
/// Свайп вниз — свернуть, свайп по обложке влево/вправо — переключить трек, двойной тап — в избранное.
struct NowPlayingView: View {
    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var artwork = NowPlayingArtwork.shared
    @ObservedObject private var extender = CoverExtender.shared
    @ObservedObject private var playlists = PlaylistManager.shared
    @ObservedObject private var dislikes = Dislikes.shared
    @AppStorage("dynamicPlayerColor") private var dynamicColor = true
    @AppStorage(MotionArtwork.settingKey) private var motionEnabled = true
    /// Обложка во весь экран (от края до края сверху) вместо квадрата посередине
    @AppStorage(NowPlayingView.fullScreenArtworkKey) private var fullScreenArtwork = true
    @ObservedObject private var motion = MotionArtworkCenter.shared
    @ObservedObject private var appleInfo = NowPlayingAppleInfo.shared
    @ObservedObject private var radio = RadioPlayer.shared
    @ObservedObject private var live = LiveRadio.shared
    @ObservedObject private var wave = MyWave.shared
    @ObservedObject private var equalizer = Equalizer.shared
    @Environment(\.accent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    @State private var dragOffset: CGFloat = 0
    @State private var artworkOffset: CGFloat = 0
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showPlayedLive = false
    @State private var showEqualizer = false
    /// Страница исполнителя, открытая из плеера
    @State private var artistDestination: ArtistDestination? = nil
    @State private var artistChoices: [String] = []
    @State private var showArtistChoice = false
    @State private var openingArtist = false
    /// Надпись-источник сверху («Моя волна · …», «Радио · …»): видна 4 с после открытия, смены песни
    /// и тапа по обложке, потом исчезает. Кнопки и название не прячутся
    @State private var sourceVisible = true
    @State private var sourceHideWork: DispatchWorkItem? = nil

    /// Палитра экрана — из обложки (или спокойная нейтральная, если динамический цвет выключен)
    private var palette: ArtworkPalette {
        dynamicColor ? artwork.palette : ArtworkPalette.neutral
    }

    /// Цвет активных кнопок (перемешивание, повтор, скорость, таймер)
    private var highlight: Color {
        dynamicColor ? palette.contrast : accent
    }

    var body: some View {
        ZStack {
            backgroundLayer

            GeometryReader { proxy in
                if let track = player.currentTrack {
                    let topInset = proxy.safeAreaInsets.top
                    let fullHeight = proxy.size.height + topInset + proxy.safeAreaInsets.bottom
                    // Во весь экран — если под квадратом во всю ширину помещается управление (на SE — прежний вид)
                    if fullScreenArtwork && fullHeight - proxy.size.width >= 400 {
                        fullBleedLayout(track: track, size: proxy.size, topInset: topInset, bottomInset: proxy.safeAreaInsets.bottom)
                    } else {
                        let coverHeight = max(min(proxy.size.height - 380, proxy.size.width * 1.05), 220)

                        ZStack(alignment: .top) {
                            heroBackdrop(for: track, width: proxy.size.width, height: coverHeight + topInset + 90)
                                .offset(y: -topInset)

                            content(track: track, coverHeight: coverHeight, width: proxy.size.width)
                        }
                    }
                }
            }
        }
        .offset(y: dragOffset)
        .gesture(dismissGesture)
        .sheet(isPresented: $showLyrics) {
            LyricsView(palette: palette)
        }
        .sheet(isPresented: $showPlayedLive) {
            LivePlayedView()
        }
        .sheet(isPresented: $showEqualizer) {
            NavigationStack {
                EqualizerView(showsDoneButton: true)
            }
            .themed()
        }
        .sheet(item: $artistDestination) { destination in
            ArtistSheet(destination: destination)
        }
        .confirmationDialog("Чья страница?", isPresented: $showArtistChoice, titleVisibility: .visible) {
            ForEach(artistChoices, id: \.self) { name in
                Button(name) { openArtist(name) }
            }
        }
        .sheet(isPresented: $showQueue) {
            QueueView()
                .themed()
        }
    }

    // MARK: - Фон

    private var backgroundLayer: some View {
        LinearGradient(
            stops: [
                .init(color: palette.tint, location: 0),
                .init(color: palette.tint, location: 0.3),
                .init(color: palette.deep, location: 0.78),
                .init(color: palette.deep, location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: palette)
    }

    /// Размытая обложка на весь верх — растворяется в цвете фона (сама обложка лежит поверх ровным квадратом)
    private func heroBackdrop(for track: PlayerTrack, width: CGFloat, height: CGFloat) -> some View {
        NowPlayingArtworkView(track: track, cornerRadius: 0)
            .frame(width: width, height: height)
            .blur(radius: 46)
            .scaleEffect(1.2)
            .opacity(0.9)
            .frame(width: width, height: height)
            .clipped()
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.55),
                        .init(color: .black.opacity(0), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .allowsHitTesting(false)
    }

    /// Обложка: скруглённый квадрат с мягкой тенью; свайп влево/вправо переключает трек
    private func coverView(for track: PlayerTrack, side: CGFloat) -> some View {
        let isActive = player.playbackState == .playing || player.playbackState == .loading
        let isPlaying = player.playbackState == .playing
        let animate = motionEnabled && !reduceMotion

        return ZStack {
            NowPlayingArtworkView(track: track, cornerRadius: 0)
                .frame(width: side, height: side)
                .modifier(KenBurnsEffect(isActive: animate && isPlaying, side: side))

            // Видео-обложка Apple Music, если она есть у альбома
            if animate, motion.trackID == track.id, let video = motion.squareVideo {
                MotionVideoCover(url: video, isPlaying: isPlaying)
                    .frame(width: side, height: side)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8)
        )
        .shadow(color: palette.deep.opacity(0.45), radius: isActive ? 30 : 16, x: 0, y: isActive ? 18 : 8)
        .scaleEffect(isActive ? 1.0 : 0.88)
        .animation(.spring(response: 0.55, dampingFraction: 0.7), value: isActive)
        .offset(x: artworkOffset)
        .rotationEffect(.degrees(Double(artworkOffset) / 40))
        .contentShape(Rectangle())
        .gesture(artworkGesture)
        .onTapGesture(count: 2) {
            if LiveRadio.isLive(track) {
                live.saveCurrentSong()
            } else {
                playlists.toggleFavorite(track: track.toPlaylistTrack())
            }
            HapticManager.shared.triggerNotification(type: .success)
        }
        .accessibilityLabel("Обложка. Смахните, чтобы переключить трек")
    }

    // MARK: - Контент

    private func content(track: PlayerTrack, coverHeight: CGFloat, width: CGFloat) -> some View {
        // Подписи из Apple Music (если трек нашёлся в каталоге), звук — из источника
        let display = appleInfo.display(for: track)
        let areaHeight = max(coverHeight - 50, 150)
        let side = max(min(width - 64, areaHeight - 24), 130)

        return VStack(spacing: 0) {
            header(for: track)
                .padding(.top, 6)

            coverView(for: track, side: side)
                .frame(height: areaHeight)

            controlsBlock(track: track, display: display)
                .padding(.horizontal, 24)

            Spacer(minLength: 8)
        }
    }

    /// Название, прогресс, управление, громкость и нижние кнопки — общие для обоих видов плеера
    private func controlsBlock(track: PlayerTrack, display: TrackText.Display) -> some View {
        VStack(spacing: 18) {
            titleRow(track: track, display: display)
            if LiveRadio.isLive(track) {
                liveStrip(for: track)
            } else {
                waveform(for: track)
            }
            transportControls
            volumeRow
            bottomActions
        }
    }

    // MARK: - Обложка во весь экран

    static let fullScreenArtworkKey = "fullScreenArtwork"

    /// Обложка растянута на весь экран (от часов до самого низа, по бокам обрезается), поверх — шапка и
    /// управление; снизу — затемнение в тон обложки, чтобы читались название и кнопки
    private func fullBleedLayout(track: PlayerTrack, size: CGSize, topInset: CGFloat, bottomInset: CGFloat) -> some View {
        let display = appleInfo.display(for: track)
        let width = size.width
        let totalHeight = size.height + topInset + bottomInset

        return VStack(spacing: 0) {
            header(for: track)
                .padding(.top, 6)
            Spacer(minLength: 0)
            controlsBlock(track: track, display: display)
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
        }
        .onAppear { revealSource() }
        .onChange(of: player.currentTrack?.id) { _ in revealSource() }
        // Обложка загрузилась — дорисовка ИИ (если включена и ещё не готова)
        .task(id: "\(artwork.trackID ?? "")|\(artwork.image != nil)") {
            prepareExtension(track: track, width: width, topInset: topInset)
        }
        .frame(width: width, height: size.height)
        // Обложка — подложкой: не влияет на раскладку и уходит под строку состояния и полосу внизу
        .background(alignment: .top) {
            ZStack {
                palette.deep
                    .animation(.easeInOut(duration: 0.6), value: palette)
                fullBleedCover(for: track, width: width, height: totalHeight, topInset: topInset)
            }
            .frame(width: width, height: totalHeight)
            .offset(y: -topInset)
        }
    }

    private func fullBleedCover(for track: PlayerTrack, width: CGFloat, height: CGFloat, topInset: CGFloat) -> some View {
        let isActive = player.playbackState == .playing || player.playbackState == .loading
        let isPlaying = player.playbackState == .playing
        let animate = motionEnabled && !reduceMotion

        // Сама обложка — целиком, во всю ширину (не увеличена), под шапкой. Без размытия: выше и ниже квадрата
        // экран продолжается цветом её собственных краёв (у каждой обложки — свой), переход в него мягкий;
        // если край однотонный (фон, бумага, небо) — переход короткий, и обложка будто занимает весь экран
        let side = min(width, height * 0.5)
        let edges = artwork.trackID == track.id ? artwork.edges : nil
        // Пёстрый верх (облака, узор) цветом не продолжишь — полоса над ним выглядела размытой.
        // Такая обложка поднимается под самую строку состояния (под кнопками — её же картинка), переход короткий.
        // Ровный верх (фон, бумага) — под шапкой, выше продолжается его цветом
        let busyTop = edges?.topUniform == false
        let coverTop = busyTop ? topInset : topInset + 56
        let topColor = edges?.top ?? palette.tint
        let bottomColor = edges?.bottom ?? palette.deep
        let topFade = busyTop ? 0.07 : 0.05
        let bottomFade = edges?.bottomUniform == true ? 0.12 : 0.32
        // Смена цвета сверху на цвет снизу — за обложкой, её не видно
        let switchStart = min(0.97, (coverTop + side * 0.35) / height)
        let switchEnd = min(0.98, max(switchStart + 0.01, (coverTop + side * 0.65) / height))
        // Дорисованная ИИ обложка 9:16 (квадрат в ней — на месте `topInset + 56`), если готова
        let extended = artwork.trackID == track.id ? extender.image(for: extensionKey(track: track, width: width, topInset: topInset)) : nil

        return ZStack(alignment: .top) {
            if let extended = extended {
                bottomColor
                    .frame(width: width, height: height)
                Image(uiImage: extended)
                    .resizable()
                    .frame(width: width, height: width * 16 / 9)
                    .modifier(KenBurnsEffect(isActive: animate && isPlaying, side: width))
                    .frame(width: width, height: width * 16 / 9)
                    .clipped()
                    // Если экран выше 9:16 — низ картинки мягко уходит в цвет нижнего края
                    .mask(
                        LinearGradient(
                            stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .transition(.opacity)
            } else {
            LinearGradient(
                stops: [
                    .init(color: topColor, location: 0),
                    .init(color: topColor, location: switchStart),
                    .init(color: bottomColor, location: switchEnd),
                    .init(color: bottomColor, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(width: width, height: height)
            .animation(.easeInOut(duration: 0.6), value: edges)

            // Обложка: медленный «наезд камеры», края сверху и снизу растворяются в цвете своих краёв
            ZStack {
                NowPlayingArtworkView(track: track, cornerRadius: 0, showsTitle: false)
                    .frame(width: side, height: side)
                    .modifier(KenBurnsEffect(isActive: animate && isPlaying, side: side))

                // Видео-обложка Apple Music: вертикальная (3:4), если есть, иначе квадратная
                if animate, motion.trackID == track.id, let video = motion.tallVideo ?? motion.squareVideo {
                    MotionVideoCover(url: video, isPlaying: isPlaying)
                        .frame(width: side, height: side)
                }
            }
            .frame(width: side, height: side)
            .clipped()
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: topFade),
                        .init(color: .black, location: 1 - bottomFade),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: width, height: side)
            .offset(y: coverTop)
            }
        }
        .animation(.easeInOut(duration: 0.8), value: extended != nil)
        .frame(width: width, height: height)
        .clipped()
        // На паузе притухает только картинка, затемнения поверх остаются прежними
        .brightness(isActive ? 0 : -0.06)
        .animation(.easeInOut(duration: 0.4), value: isActive)
        // Сверху — лёгкое затемнение под белые часы и кнопки: заметнее, только если верх обложки светлый
        .overlay(alignment: .top) {
            LinearGradient(colors: [Color.black.opacity(edges?.topIsLight == true ? 0.26 : 0.1), Color.black.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 170)
                .allowsHitTesting(false)
        }
        // Снизу — затемнение в тон обложки под название, волну и кнопки
        .overlay {
            LinearGradient(
                stops: [
                    .init(color: palette.deep.opacity(0), location: 0.34),
                    .init(color: palette.deep.opacity(0.5), location: 0.56),
                    .init(color: palette.deep.opacity(0.78), location: 0.76),
                    .init(color: palette.deep.opacity(0.9), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .animation(.easeInOut(duration: 0.6), value: palette)
            .allowsHitTesting(false)
        }
        .offset(x: artworkOffset)
        .contentShape(Rectangle())
        .gesture(artworkGesture)
        .onTapGesture(count: 2) {
            if LiveRadio.isLive(track) {
                live.saveCurrentSong()
            } else {
                playlists.toggleFavorite(track: track.toPlaylistTrack())
            }
            HapticManager.shared.triggerNotification(type: .success)
        }
        // Один тап — показать (или спрятать) надпись сверху
        .onTapGesture { toggleSource() }
        .accessibilityLabel("Обложка. Смахните, чтобы переключить трек")
    }

    /// Ключ дорисовки: обложка + место квадрата на экране (доля ширины)
    private func extensionKey(track: PlayerTrack, width: CGFloat, topInset: CGFloat) -> String {
        CoverExtender.key(cacheID: track.artworkKey.cacheID, coverTop: width > 0 ? (topInset + 56) / width : 0)
    }

    private func prepareExtension(track: PlayerTrack, width: CGFloat, topInset: CGFloat) {
        guard width > 0, let image = artwork.image, artwork.trackID == track.id, !LiveRadio.isLive(track) else { return }
        extender.prepare(key: extensionKey(track: track, width: width, topInset: topInset), cover: image,
                         coverTop: (topInset + 56) / width)
    }

    /// Показать надпись сверху; через 4 с она снова исчезнет (при VoiceOver — не исчезает)
    private func revealSource() {
        if !sourceVisible {
            withAnimation(.easeOut(duration: 0.3)) { sourceVisible = true }
        }
        sourceHideWork?.cancel()
        guard !voiceOver else { return }
        let work = DispatchWorkItem {
            withAnimation(.easeInOut(duration: 0.6)) { sourceVisible = false }
        }
        sourceHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    private func toggleSource() {
        if sourceVisible {
            sourceHideWork?.cancel()
            withAnimation(.easeInOut(duration: 0.4)) { sourceVisible = false }
        } else {
            revealSource()
        }
    }

    // MARK: Шапка

    private func header(for track: PlayerTrack) -> some View {
        VStack(spacing: 8) {
            Capsule()
                .fill(Color.white.opacity(0.7))
                .frame(width: 38, height: 5)
                .shadow(color: Color.black.opacity(0.15), radius: 2)

            HStack {
                glassCircle(systemName: "chevron.down") {
                    AppRouter.shared.collapsePlayer()
                }
                .accessibilityLabel("Свернуть плеер")

                Spacer()

                // Источник — только когда он что-то говорит (радио, волна, эфир, файлы); «YouTube Music» не пишем
                if let source = sourceTitle(for: track) {
                    Text(source)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(Palette.textPrimary)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(Capsule().fill(.ultraThinMaterial))
                        .overlay(Capsule().strokeBorder(Palette.glassEdge, lineWidth: 0.6))
                        // Появляется на 4 с (открытие, новая песня, тап по обложке) и исчезает
                        .opacity(sourceVisible ? 1 : 0)
                }

                Spacer()

                Menu {
                    moreMenu(for: track)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(Palette.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(.ultraThinMaterial))
                        .overlay(Circle().strokeBorder(Palette.glassEdge, lineWidth: 0.6))
                }
                .accessibilityLabel("Ещё")
            }
            .padding(.horizontal, 18)
        }
    }

    private func glassCircle(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(Palette.textPrimary)
                .frame(width: 40, height: 40)
                .background(Circle().fill(.ultraThinMaterial))
                .overlay(Circle().strokeBorder(Palette.glassEdge, lineWidth: 0.6))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.9))
    }

    @ViewBuilder
    private func moreMenu(for track: PlayerTrack) -> some View {
        if LiveRadio.isLive(track) {
            liveMenu
        } else {
            trackMenu(for: track)
        }
        Divider()
        Button {
            showEqualizer = true
        } label: {
            Label(equalizer.isEnabled ? "Эквалайзер: \(equalizer.presetTitle)" : "Эквалайзер", systemImage: "slider.vertical.3")
        }
    }

    @ViewBuilder
    private var liveMenu: some View {
        if let song = live.nowPlaying {
            Button {
                live.saveCurrentSong()
            } label: {
                Label("Сохранить «\(song)»", systemImage: "heart")
            }
        }
        Button {
            showPlayedLive = true
        } label: {
            Label("Что играло", systemImage: "clock.arrow.circlepath")
        }
        if let track = player.currentTrack {
            Button {
                SongSharing.share(track)
            } label: {
                Label(live.nowPlaying == nil ? "Поделиться станцией" : "Поделиться эфиром", systemImage: "square.and.arrow.up")
            }
        }
        Button {
            showQueue = true
        } label: {
            Label("Другие станции", systemImage: "dot.radiowaves.left.and.right")
        }
    }

    @ViewBuilder
    private func trackMenu(for track: PlayerTrack) -> some View {
        let isFavorite = playlists.isTrackFavorite(trackId: track.id)

        Button {
            playlists.toggleFavorite(track: track.toPlaylistTrack())
        } label: {
            Label(isFavorite ? "Убрать из избранного" : "В избранное", systemImage: isFavorite ? "heart.slash" : "heart")
        }

        Button {
            AppRouter.shared.addToPlaylist(track.toPlaylistTrack())
        } label: {
            Label("Добавить в плейлист", systemImage: "text.badge.plus")
        }

        if TrackActions.canDownload(track) {
            Button {
                _ = TrackActions.download(track)
            } label: {
                Label("Скачать", systemImage: "arrow.down.circle")
            }
        }

        Button {
            AppRouter.shared.showStory(track)
        } label: {
            Label("История трека", systemImage: "text.book.closed")
        }

        if SimilarSeed.canSearch(track) {
            Button {
                AppRouter.shared.showSimilar(SimilarSeed(track))
            } label: {
                Label("Искать похожую", systemImage: "wand.and.stars")
            }
        }

        Button {
            SongSharing.share(track)
        } label: {
            Label("Поделиться песней", systemImage: "square.and.arrow.up")
        }

        Button {
            showQueue = true
        } label: {
            Label("Очередь", systemImage: "list.bullet")
        }
    }

    private func sourceTitle(for track: PlayerTrack) -> String? {
        if LiveRadio.isLive(track) { return "Прямой эфир" }
        if wave.isActive { return "Моя волна · \(wave.style.title)" }
        if let station = radio.activeStation, radio.isPlaying(station) {
            return "Радио · \(station.title)"
        }
        let name = track.sourceName
        if name.contains("YouTube") || name.contains("Apple Music") { return nil }
        if name.contains("Google") { return "Google Диск" }
        if name.contains("Яндекс") { return "Яндекс Диск" }
        if name.contains("Telegram") { return "Telegram" }
        if name == "Аудиокниги" { return "Аудиокнига" }
        return name.isEmpty ? "Медиатека" : name
    }

    // MARK: Название

    private func titleRow(track: PlayerTrack, display: TrackText.Display) -> some View {
        let isLive = LiveRadio.isLive(track)
        let isFavorite = !isLive && playlists.isTrackFavorite(trackId: track.id)

        return HStack(alignment: .center, spacing: 10) {
            if isLive {
                let isFavoriteStation = live.isFavorite(track.id)
                roundButton(systemName: isFavoriteStation ? "star.fill" : "star", isActive: isFavoriteStation) {
                    live.toggleFavorite(track: track)
                }
                .accessibilityLabel(isFavoriteStation ? "Убрать из любимых станций" : "В любимые станции")
            } else if Dislikes.canMark(track) {
                // Песня больше не включится сама, играет следующая; второе нажатие у отмеченной снимает отметку
                let isDisliked = dislikes.contains(track)
                roundButton(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown", isActive: isDisliked) {
                    dislikes.toggle(track)
                }
                .accessibilityLabel(isDisliked ? "Снять отметку «не нравится»" : "Не нравится")
            } else {
                roundButton(systemName: "text.book.closed", isActive: false) {
                    AppRouter.shared.showStory(track)
                }
                .accessibilityLabel("История трека")
            }

            VStack(spacing: 4) {
                Text(display.title)
                    .font(.system(size: 24, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                artistButton(track: track, artist: display.artist)
            }
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .shadow(color: Color.black.opacity(0.15), radius: 6, x: 0, y: 2)
            .id(track.id)

            if isLive {
                roundButton(systemName: live.savingSong ? "hourglass" : "heart", isActive: false) {
                    HapticManager.shared.triggerImpact(style: .medium)
                    live.saveCurrentSong()
                }
                .disabled(live.nowPlaying == nil || live.savingSong)
                .opacity(live.nowPlaying == nil ? 0.4 : 1)
                .accessibilityLabel("Сохранить звучащую песню в избранное")
            } else {
                roundButton(systemName: isFavorite ? "heart.fill" : "heart", isActive: isFavorite) {
                    HapticManager.shared.triggerImpact(style: .medium)
                    playlists.toggleFavorite(track: track.toPlaylistTrack())
                }
                .accessibilityLabel(isFavorite ? "Убрать из избранного" : "В избранное")
            }
        }
    }

    // MARK: Прямой эфир

    /// Вместо перемотки: «играющая» волна, отметка «В эфире» и что сейчас звучит
    private func liveStrip(for track: PlayerTrack) -> some View {
        VStack(spacing: 8) {
            LiveWaveform(
                bars: Self.waveBars(seed: track.id, count: 54),
                duration: 0,
                scrubValue: nil,
                isPlaying: player.playbackState == .playing,
                animate: !reduceMotion,
                live: true
            )
            .frame(height: 46)
            .accessibilityHidden(true)

            HStack(spacing: 6) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 8, height: 8)
                    .opacity(player.playbackState == .playing ? 1 : 0.4)
                Text("В ЭФИРЕ")
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                Spacer()
                if player.isBuffering || player.playbackState == .loading {
                    Text("Подключаемся…")
                } else if live.nowPlaying == nil {
                    Text("Станция не сообщает название песни")
                        .lineLimit(1)
                }
            }
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundColor(Color.white.opacity(0.75))
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Исполнитель → его страница

    /// Имя исполнителя — кнопка: открывает его страницу (у нескольких — сначала выбор)
    @ViewBuilder
    private func artistButton(track: PlayerTrack, artist: String) -> some View {
        let label = Text(artist)
            .font(.system(size: 16, weight: .semibold))
            .foregroundColor(Color.white.opacity(0.78))
            .lineLimit(1)
        // У эфира и аудиокниг вместо исполнителя — станция и автор книги
        if LiveRadio.isLive(track) || track.sourceName == "Аудиокниги" || artist.isEmpty {
            label
        } else {
            Button {
                let names = ArtistResolver.names(in: artist)
                HapticManager.shared.triggerSelection()
                if names.count > 1 {
                    artistChoices = names
                    showArtistChoice = true
                } else if let name = names.first {
                    openArtist(name)
                }
            } label: {
                HStack(spacing: 4) {
                    label
                    if openingArtist {
                        ProgressView()
                            .scaleEffect(0.6)
                            .tint(.white)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Color.white.opacity(0.55))
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Исполнитель \(artist). Открыть страницу")
        }
    }

    private func openArtist(_ name: String) {
        guard !openingArtist, let track = player.currentTrack else { return }
        openingArtist = true
        let songID = currentAppleSongID(for: track)
        Task {
            let destination = await ArtistResolver.resolve(name: name, appleSongID: songID)
            await MainActor.run {
                openingArtist = false
                if let destination = destination {
                    artistDestination = destination
                } else {
                    AppRouter.shared.showToast("Не нашли страницу «\(name)»", icon: "exclamationmark.triangle.fill")
                }
            }
        }
    }

    /// id песни Apple Music для текущего трека — тогда исполнители берутся точно, без поиска по имени
    private func currentAppleSongID(for track: PlayerTrack) -> String? {
        if AppleSongPlayback.isPlaceholder(track.id) {
            return String(track.id.dropFirst(AppleSongPlayback.placeholderPrefix.count))
        }
        if let song = AppleSongPlayback.shared.playingSong(forTrackID: track.id) {
            return song.id
        }
        // Подписи Apple Music у трека YouTube: в ссылке на песню есть её id (…?i=123)
        if let link = appleInfo.cached(for: track.id)?.url,
           let id = URLComponents(string: link)?.queryItems?.first(where: { $0.name == "i" })?.value {
            return id
        }
        return nil
    }

    private func roundButton(systemName: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(isActive ? highlight : .white)
                .scaleEffect(isActive ? 1.08 : 1.0)
                .animation(.spring(response: 0.3, dampingFraction: 0.5), value: isActive)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.white.opacity(isActive ? 0.26 : 0.16)))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.85))
    }

    // MARK: Волна (прогресс и перемотка)

    private func waveform(for track: PlayerTrack) -> some View {
        let bars = Self.waveBars(seed: track.id, count: 54)
        let duration = max(player.duration, 0)
        let value = isScrubbing ? scrubValue : player.currentTime

        return VStack(spacing: 8) {
            GeometryReader { proxy in
                LiveWaveform(
                    bars: bars,
                    duration: duration,
                    scrubValue: isScrubbing ? scrubValue : nil,
                    isPlaying: player.playbackState == .playing,
                    animate: !reduceMotion
                )
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            guard duration > 0 else { return }
                            if !isScrubbing {
                                HapticManager.shared.triggerSelection()
                            }
                            withAnimation(.easeOut(duration: 0.12)) {
                                isScrubbing = true
                            }
                            let ratio = min(max(gesture.location.x / proxy.size.width, 0), 1)
                            scrubValue = Double(ratio) * duration
                        }
                        .onEnded { _ in
                            guard duration > 0 else { return }
                            player.seek(to: scrubValue)
                            withAnimation(.easeOut(duration: 0.2)) {
                                isScrubbing = false
                            }
                        }
                )
            }
            .frame(height: 46)
            .animation(.easeOut(duration: 0.15), value: isScrubbing)
            .accessibilityElement()
            .accessibilityLabel("Перемотка")
            .accessibilityValue("\(Formatters.time(value)) из \(Formatters.time(duration))")

            HStack {
                Text(Formatters.time(value))
                Spacer()
                if player.isBuffering || player.playbackState == .loading {
                    Text("Загрузка…")
                }
                Spacer()
                Text("-" + Formatters.time(max(duration - value, 0)))
            }
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundColor(Color.white.opacity(isScrubbing ? 0.95 : 0.7))
        }
    }

    /// Стабильная «волна» трека: своя у каждого, тише в начале и в конце
    static func waveBars(seed: String, count: Int) -> [CGFloat] {
        var state = StableHash.value(seed)
        var previous: CGFloat = 0.5
        var values: [CGFloat] = []
        values.reserveCapacity(count)
        for index in 0..<count {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let random = CGFloat((state >> 33) % 1000) / 1000
            let position = CGFloat(index) / CGFloat(max(count - 1, 1))
            let envelope = 0.5 + 0.5 * sin(position * .pi)
            let value = (previous * 0.4 + random * 0.6) * envelope
            previous = value
            values.append(min(max(value * 1.3, 0.14), 1))
        }
        return values
    }

    // MARK: Кнопки управления

    /// Аудиокниги и длинные записи (> 20 мин): крайние кнопки перематывают −15/+30 с
    private var isLongForm: Bool {
        player.currentTrack?.sourceName == "Аудиокниги" || player.duration > 20 * 60
    }

    private var transportControls: some View {
        HStack {
            if isLongForm {
                sideButton(systemName: "gobackward.15", isActive: false) {
                    HapticManager.shared.triggerImpact(style: .light)
                    player.skipBackward15()
                }
                .accessibilityLabel("Назад на 15 секунд")
            } else {
                sideButton(systemName: "shuffle", isActive: player.isShuffleEnabled) {
                    HapticManager.shared.triggerSelection()
                    player.toggleShuffle()
                }
                .accessibilityLabel(player.isShuffleEnabled ? "Перемешивание включено" : "Перемешивание выключено")
            }

            Spacer()

            Button {
                HapticManager.shared.triggerImpact(style: .light)
                player.previousTrack()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 26))
                    .foregroundColor(.white)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(PressableButtonStyle(scale: 0.85))
            .accessibilityLabel("Предыдущий трек")

            Spacer()

            Button {
                HapticManager.shared.triggerImpact(style: .medium)
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(dynamicColor ? palette.contrast : Color.white)
                        .frame(width: 78, height: 78)
                        .shadow(color: Color.black.opacity(0.22), radius: 14, x: 0, y: 8)
                    if player.playbackState == .loading {
                        ProgressView()
                            .tint(palette.deep)
                    } else {
                        Image(systemName: player.playbackState == .playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(palette.deep)
                            .offset(x: player.playbackState == .playing ? 0 : 2)
                    }
                }
            }
            .buttonStyle(PressableButtonStyle(scale: 0.9))
            .accessibilityLabel(player.playbackState == .playing ? "Пауза" : "Воспроизвести")

            Spacer()

            Button {
                HapticManager.shared.triggerImpact(style: .light)
                player.nextTrack()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 26))
                    .foregroundColor(.white)
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(PressableButtonStyle(scale: 0.85))
            .accessibilityLabel("Следующий трек")

            Spacer()

            if isLongForm {
                sideButton(systemName: "goforward.30", isActive: false) {
                    HapticManager.shared.triggerImpact(style: .light)
                    player.skipForward30()
                }
                .accessibilityLabel("Вперёд на 30 секунд")
            } else {
                sideButton(systemName: player.repeatMode == .one ? "repeat.1" : "repeat", isActive: player.repeatMode != .none) {
                    HapticManager.shared.triggerSelection()
                    player.toggleRepeatMode()
                }
                .accessibilityLabel(repeatLabel)
            }
        }
    }

    private func sideButton(systemName: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(isActive ? highlight : Color.white.opacity(0.75))
                .frame(width: 44, height: 44)
                // Включённое (перемешивание, повтор) — с подложкой: светлый цвет в тон обложки сам по себе
                // мало отличается от белого
                .background(Circle().fill(Color.white.opacity(isActive ? 0.2 : 0)))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.85))
    }

    private var repeatLabel: String {
        switch player.repeatMode {
        case .none: return "Повтор выключен"
        case .all: return "Повтор очереди"
        case .one: return "Повтор трека"
        }
    }

    // MARK: Громкость

    private var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 12))
            SystemVolumeSlider()
                .frame(height: 30)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 12))
        }
        .foregroundColor(Color.white.opacity(0.65))
    }

    // MARK: Нижние действия

    private var bottomActions: some View {
        HStack {
            Menu {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                    Button {
                        player.setPlaybackRate(Float(rate))
                    } label: {
                        if abs(Double(player.playbackRate) - rate) < 0.01 {
                            Label(rateTitle(rate), systemImage: "checkmark")
                        } else {
                            Text(rateTitle(rate))
                        }
                    }
                }
            } label: {
                Text(rateTitle(Double(player.playbackRate)))
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .foregroundColor(player.playbackRate == 1.0 ? Color.white.opacity(0.8) : highlight)
                    .frame(width: 56, height: 40)
            }
            .accessibilityLabel("Скорость воспроизведения")

            Spacer()

            Menu {
                ForEach([5, 15, 30, 45, 60], id: \.self) { minutes in
                    Button("\(minutes) мин") {
                        player.setSleepTimer(minutes: minutes)
                        AppRouter.shared.showToast("Таймер сна: \(minutes) мин", icon: "moon.fill")
                    }
                }
                if player.sleepTimerTimeRemaining != nil {
                    Divider()
                    Button("Выключить таймер", role: .destructive) {
                        player.setSleepTimer(minutes: 0)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: player.sleepTimerTimeRemaining == nil ? "moon" : "moon.fill")
                        .font(.system(size: 18))
                    if let remaining = player.sleepTimerTimeRemaining {
                        Text(Formatters.time(remaining))
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .monospacedDigit()
                    }
                }
                .foregroundColor(player.sleepTimerTimeRemaining == nil ? Color.white.opacity(0.8) : highlight)
                .frame(minWidth: 56, minHeight: 40)
            }
            .accessibilityLabel("Таймер сна")

            Spacer()

            AirPlayButton()
                .frame(width: 56, height: 40)
                .accessibilityLabel("AirPlay")

            Spacer()

            Button {
                showLyrics = true
            } label: {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.8))
                    .frame(width: 56, height: 40)
            }
            .accessibilityLabel("Текст песни")

            Spacer()

            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.8))
                    .frame(width: 56, height: 40)
            }
            .accessibilityLabel("Очередь")
        }
        .padding(.horizontal, 4)
        .background(
            Capsule()
                .fill(Color.white.opacity(0.12))
        )
    }

    private func rateTitle(_ rate: Double) -> String {
        var text = String(format: "%.2f", rate)
        while text.hasSuffix("0") {
            text.removeLast()
        }
        if text.hasSuffix(".") {
            text.removeLast()
        }
        return text + "×"
    }

    // MARK: - Жесты

    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dy = value.translation.height
                if dy > 0 && abs(dy) > abs(value.translation.width) {
                    dragOffset = dy
                }
            }
            .onEnded { value in
                finishVerticalDrag(value)
            }
    }

    private var artworkGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dx) > abs(dy) {
                    artworkOffset = dx * 0.6
                } else if dy > 0 {
                    dragOffset = dy
                }
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dx) > abs(dy) {
                    if abs(dx) > 90 {
                        HapticManager.shared.triggerImpact(style: .light)
                        if dx < 0 {
                            player.nextTrack()
                        } else {
                            player.previousTrack()
                        }
                    }
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) {
                        artworkOffset = 0
                    }
                } else {
                    finishVerticalDrag(value)
                }
            }
    }

    private func finishVerticalDrag(_ value: DragGesture.Value) {
        let shouldDismiss = value.translation.height > 150 || value.predictedEndTranslation.height > 380
        if shouldDismiss {
            AppRouter.shared.collapsePlayer()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                dragOffset = 0
            }
        } else {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                dragOffset = 0
            }
        }
    }
}

// MARK: - Системная громкость (MPVolumeView)

struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = .white
        view.setVolumeThumbImage(Self.thumbImage(), for: .normal)
        styleSlider(in: view)
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        styleSlider(in: uiView)
    }

    private func styleSlider(in view: MPVolumeView) {
        guard let slider = view.subviews.compactMap({ $0 as? UISlider }).first else { return }
        slider.minimumTrackTintColor = .white
        slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.25)
    }

    private static func thumbImage() -> UIImage {
        let size = CGSize(width: 14, height: 14)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
        }
    }
}

// MARK: - Кнопка AirPlay

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = UIColor.white.withAlphaComponent(0.8)
        picker.activeTintColor = .white
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
