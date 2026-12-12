import SwiftUI
import Combine

/// Корневой экран: вкладки, плавающий мини-плеер, полноэкранный плеер и общие листы
struct ContentView: View {
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var status = PlaybackStatus.shared

    /// Вкладки создаются при первом открытии и дальше живут в фоне —
    /// так сохраняются прокрутка и навигация при переключении
    @State private var visitedTabs: Set<AppTab> = [.home]

    var body: some View {
        ZStack {
            Palette.background
                .ignoresSafeArea()

            // Нижняя панель — часть раскладки: контент заканчивается над мини-плеером
            // и ничего не просвечивает сквозь него
            VStack(spacing: 0) {
                tabContent
                bottomBar
            }
            // Таб-бар и мини-плеер остаются внизу под клавиатурой, а не всплывают над ней
            .ignoresSafeArea(.keyboard, edges: .bottom)

            if router.isPlayerExpanded && status.hasTrack {
                NowPlayingView()
                    .transition(.move(edge: .bottom))
                    .zIndex(2)
            }

            if let toast = router.toast {
                VStack {
                    ToastView(toast: toast)
                        .padding(.top, 8)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(3)
                .allowsHitTesting(false)
            }
        }
        .sheet(item: $router.addToPlaylistTrack) { track in
            AddToPlaylistView(track: track)
                .themed()
        }
        .sheet(item: $router.storyTrack) { track in
            TrackStoryView(track: track)
                .themed()
        }
        .sheet(isPresented: $router.isSettingsPresented) {
            SettingsView()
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
        .clipped()
    }

    @ViewBuilder
    private func tabView(for tab: AppTab) -> some View {
        switch tab {
        case .home:
            HomeView()
        case .search:
            ExploreView()
        case .library:
            LibraryView()
        case .cloud:
            CloudHubView()
        }
    }

    // MARK: - Нижняя панель (мини-плеер + таб-бар)

    private var bottomBar: some View {
        VStack(spacing: 0) {
            PlaybackErrorBanner()

            if status.hasTrack {
                MiniPlayerView()
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            AppTabBar()
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: status.hasTrack)
        // Сплошной фон без прозрачности и тонкая линия сверху — граница с контентом
        .background(
            Palette.background
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Palette.stroke)
                        .frame(height: 0.5)
                }
                .ignoresSafeArea(edges: .bottom)
        )
    }
}

// MARK: - Баннер ошибки воспроизведения

/// Показывает понятное сообщение, если трек не удалось загрузить. Тап — скрыть.
struct PlaybackErrorBanner: View {
    @ObservedObject private var player = AudioPlayerManager.shared

    var body: some View {
        VStack(spacing: 0) {
            if let message = player.playbackErrorMessage {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(Color(red: 1.0, green: 0.75, blue: 0.25))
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
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Palette.backgroundRaised)
                        .shadow(color: Color.black.opacity(0.4), radius: 14, x: 0, y: 6)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Palette.stroke, lineWidth: 1)
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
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

struct AppTabBar: View {
    @ObservedObject private var router = AppRouter.shared
    @Environment(\.accent) private var accent

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                let isSelected = router.selectedTab == tab
                Button {
                    if !isSelected {
                        router.select(tab)
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 19, weight: .semibold))
                            .frame(height: 24)
                        Text(tab.title)
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundColor(isSelected ? accent : Palette.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle(scale: 0.9))
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
    }
}
