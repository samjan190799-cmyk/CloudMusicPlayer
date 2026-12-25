import SwiftUI
import Combine

/// Корневой экран: вкладки, плавающие мини-плеер и таб-бар из стекла, полноэкранный плеер и общие листы
struct ContentView: View {
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @ObservedObject private var surprise = SurpriseCenter.shared

    /// Вкладки создаются при первом открытии и дальше живут в фоне —
    /// так сохраняются прокрутка и навигация при переключении
    @State private var visitedTabs: Set<AppTab> = [.home]

    /// Высота плавающих панелей: контент получает такой отступ снизу и докручивается до конца
    private var bottomInset: CGFloat {
        Self.floatingPanelsHeight(hasTrack: status.hasTrack)
    }

    /// Таб-бар и (если что-то играет) мини-плеер — сколько места они занимают внизу
    static func floatingPanelsHeight(hasTrack: Bool) -> CGFloat {
        var height: CGFloat = AppTabBar.height + 14
        if hasTrack {
            height += MiniPlayerView.height + 10
        }
        return height
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            AppBackground()

            tabContent
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear.frame(height: bottomInset)
                }

            // Края прокрутки: под строкой состояния и под плавающими панелями содержимое растворяется в фоне,
            // чтобы не налезало на часы и не просвечивало в щели между плеером и вкладками
            ScrollEdgeFade(bottomHeight: bottomInset)
                .allowsHitTesting(false)

            bottomBar

            if router.isPlayerExpanded && status.hasTrack {
                NowPlayingView()
                    .transition(.move(edge: .bottom))
                    .zIndex(2)
            }

            // Табличка с названием при старте песни (можно выключить в настройках)
            TrackPlaqueOverlay()
                .zIndex(2.5)

            if let toast = router.toast {
                VStack {
                    ToastView(toast: toast)
                        // Сообщение с кнопкой закрывает собой верх экрана — касание мимо кнопки его убирает
                        .onTapGesture { router.hideToast() }
                        .padding(.top, 8)
                        .padding(.horizontal, 12)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(3)
                .allowsHitTesting(toast.action != nil)
            }

            // Тайный сюрприз — поверх всего (см. SurpriseCenter)
            if let note = surprise.presenting {
                SurpriseOverlay(note: note) {
                    surprise.finish()
                }
                .zIndex(10)
            }
        }
        // Панели остаются внизу под клавиатурой, а не всплывают над ней
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: status.hasTrack)
        .sheet(item: $router.addToPlaylistTrack) { track in
            AddToPlaylistView(track: track)
                .themed()
        }
        .sheet(item: $router.storyTrack) { track in
            TrackStoryView(track: track)
                .themed()
        }
        .sheet(item: $router.similarSeed) { seed in
            SimilarSongsView(seed: seed)
                .themed()
        }
        .sheet(isPresented: $router.isShazamPresented) {
            ShazamView()
                .themed()
        }
        .sheet(item: $router.releaseToOpen) { album in
            NavigationStack {
                AppleAlbumView(seed: album)
            }
            .themed()
        }
        .onChange(of: router.selectedTab) { tab in
            visitedTabs.insert(tab)
        }
        .onReceive(DownloadManager.shared.$downloadErrorMessage.compactMap { $0 }.receive(on: DispatchQueue.main)) { message in
            router.showToast(message, icon: "exclamationmark.triangle.fill")
        }
        .onChange(of: status.hasTrack) { hasTrack in
            if !hasTrack {
                router.isPlayerExpanded = false
            }
        }
    }

    // MARK: - Вкладки

    private var tabContent: some View {
        ZStack {
            ForEach(AppTab.allCases) { tab in
                if visitedTabs.contains(tab) || router.selectedTab == tab {
                    tabView(for: tab)
                        .opacity(router.selectedTab == tab ? 1 : 0)
                        .allowsHitTesting(router.selectedTab == tab)
                        .accessibilityHidden(router.selectedTab != tab)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func tabView(for tab: AppTab) -> some View {
        switch tab {
        case .home:
            HomeView()
        case .search:
            ExploreView()
        case .assistant:
            AssistantView()
        case .library:
            LibraryView()
        case .settings:
            SettingsView()
        }
    }

    // MARK: - Плавающие панели

    private var bottomBar: some View {
        VStack(spacing: 10) {
            PlaybackErrorBanner()

            if status.hasTrack {
                MiniPlayerView()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            AppTabBar()
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }
}

// MARK: - Баннер ошибки воспроизведения

/// Понятное сообщение, если трек не удалось загрузить. Тап — скрыть.
struct PlaybackErrorBanner: View {
    @ObservedObject private var player = AudioPlayerManager.shared

    var body: some View {
        VStack(spacing: 0) {
            if let message = player.playbackErrorMessage {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(Color(red: 0.92, green: 0.55, blue: 0.12))
                    Text(message)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Palette.textTertiary)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .glass(cornerRadius: 18, shadow: true)
                .contentShape(Rectangle())
                .onTapGesture {
                    player.playbackErrorMessage = nil
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Скрыть сообщение")
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: player.playbackErrorMessage)
    }
}

// MARK: - Таб-бар

/// Плавающая капсула: у выбранной вкладки — подпись и заливка (днём чёрная, ночью — акцент)
struct AppTabBar: View {
    static let height: CGFloat = 64

    @ObservedObject private var router = AppRouter.shared
    @Environment(\.accent) private var accent
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases) { tab in
                let isSelected = router.selectedTab == tab
                Button {
                    if !isSelected {
                        router.select(tab)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 17, weight: .semibold))
                        if isSelected {
                            Text(tab.title)
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .foregroundColor(isSelected ? .white : Palette.textSecondary)
                    .padding(.horizontal, isSelected ? 14 : 0)
                    .frame(maxWidth: isSelected ? nil : .infinity)
                    .frame(height: 46)
                    .background(
                        Capsule()
                            .fill(isSelected ? colorScheme.selection(accent) : Color.clear)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(PressableButtonStyle(scale: 0.92))
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 9)
        .frame(height: Self.height)
        .glass(cornerRadius: Self.height / 2, shadow: true)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: router.selectedTab)
    }
}

// MARK: - Края прокрутки

/// У верхнего края (строка состояния) и у нижнего (за таб-баром и мини-плеером) содержимое плавно
/// растворяется в фоне. Фон однотонный, поэтому это просто его цвет: матовое стекло на белом
/// давало серую полосу, на почти чёрном — светлую
struct ScrollEdgeFade: View {
    /// Высота плавающих панелей снизу (без системного отступа)
    let bottomHeight: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let homeIndicator = proxy.safeAreaInsets.bottom
            let bottom = bottomHeight + homeIndicator + 18
            // С мини-плеером наглухо закрыт весь таб-бар и щель над ним: в щели просвечивала полоска обложек
            let tabBar = ContentView.floatingPanelsHeight(hasTrack: false)
            let bottomSolid = bottomHeight > tabBar ? (tabBar + 4 + homeIndicator) / bottom : 0.35

            VStack(spacing: 0) {
                fade(from: .top, solidPart: 0.5)
                    .frame(height: proxy.safeAreaInsets.top + 14)
                Spacer(minLength: 0)
                fade(from: .bottom, solidPart: bottomSolid)
                    .frame(height: bottom)
            }
            .ignoresSafeArea(edges: [.top, .bottom])
        }
    }

    private func fade(from edge: VerticalEdge, solidPart: CGFloat) -> some View {
        let solid = edge == .top ? UnitPoint.top : UnitPoint.bottom
        let clear = edge == .top ? UnitPoint.bottom : UnitPoint.top
        return LinearGradient(
            stops: [
                .init(color: Palette.background, location: 0),
                .init(color: Palette.background, location: solidPart),
                .init(color: Palette.background.opacity(0), location: 1)
            ],
            startPoint: solid,
            endPoint: clear
        )
    }
}
