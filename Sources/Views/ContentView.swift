import SwiftUI

/// Основной контейнер с вкладками в стиле Liquid Glass 2026 (Точно по референсному дизайну)
struct ContentView: View {
    @State private var selectedTab = 1 // 0: Explore, 1: Recent, 2: Search, 3: History, 4: Profile
    @State private var isPlayerExpanded = false
    @ObservedObject var playerManager = AudioPlayerManager.shared
    @Namespace private var tabSelection
    
    init() {
        let appearance = UITabBarAppearance()
        appearance.configureWithTransparentBackground()
        UITabBar.appearance().standardAppearance = appearance
        if #available(iOS 15.0, *) {
            UITabBar.appearance().scrollEdgeAppearance = appearance
        }
    }
    
    var body: some View {
        ZStack(alignment: .bottom) {
            // Динамический глубокий обсидиановый фон
            AmbientBackgroundView()
            
            // Контент активной вкладки
            Group {
                switch selectedTab {
                case 0:
                    LibraryView()
                case 1:
                    DownloadsView()
                case 2:
                    CloudHubView(selectedTab: $selectedTab)
                case 3:
                    YouTubeView()
                case 4:
                    SettingsView()
                default:
                    LibraryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 90)
            .ignoresSafeArea(edges: .top)
            
            // Полноценный стеклянный Мини-плеер + плавающий стеклянный TabBar внизу
            VStack(spacing: 8) {
                if let message = playerManager.playbackErrorMessage {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.yellow)
                        Text(message)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .liquidGlass(cornerRadius: 16, opacity: 0.65)
                    .onTapGesture { playerManager.playbackErrorMessage = nil }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                
                if playerManager.currentTrack != nil {
                    MiniPlayerView(isPlayerExpanded: $isPlayerExpanded)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                
                // Кастомный парящий стеклянный TabBar (Liquid Glass)
                customTabBar
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: playerManager.playbackErrorMessage)
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .fullScreenCover(isPresented: $isPlayerExpanded) {
            PlayerDetailView(isPlayerExpanded: $isPlayerExpanded)
        }
        .preferredColorScheme(.dark)
    }
    
    // MARK: - Кастомный стеклянный TabBar (Liquid Glass)
    
    private var customTabBar: some View {
        HStack(spacing: 2) {
            tabButton(title: "Медиатека", icon: "music.note.house.fill", index: 0)
            tabButton(title: "Загрузки", icon: "arrow.down.circle.fill", index: 1)
            tabButton(title: "Облако", icon: "cloud.fill", index: 2)
            tabButton(title: "YouTube", icon: "play.rectangle.fill", index: 3)
            tabButton(title: "Настройки", icon: "gearshape.fill", index: 4)
        }
        .padding(6)
        .background(
            ZStack {
                VisualEffectBlur(material: .systemUltraThinMaterialDark)
                Color.black.opacity(0.35)
                LinearGradient(
                    colors: [Color.white.opacity(0.10), Color.white.opacity(0.02)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(AppTheme.glassBorder, lineWidth: 0.9)
        )
        .shadow(color: Color.black.opacity(0.55), radius: 22, x: 0, y: 10)
    }
    
    private func tabButton(title: String, icon: String, index: Int) -> some View {
        let isSelected = selectedTab == index
        
        return Button(action: {
            guard selectedTab != index else { return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) {
                selectedTab = index
            }
            HapticManager.shared.triggerSelection()
        }) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: isSelected ? .semibold : .regular))
                    .frame(height: 22)
                
                Text(title)
                    .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(isSelected ? .white : Color.white.opacity(0.42))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                ZStack {
                    if isSelected {
                        Capsule()
                            .fill(Color.white.opacity(0.16))
                            .overlay(
                                Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.8)
                            )
                            .matchedGeometryEffect(id: "tab-selection", in: tabSelection)
                    }
                }
            )
            .contentShape(Capsule())
        }
        .buttonStyle(SpringScaleButtonStyle(scale: 0.95))
    }
}
