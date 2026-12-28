import SwiftUI

/// Вкладки приложения
enum AppTab: Int, CaseIterable, Identifiable {
    case home
    case search
    case assistant
    case library
    case settings

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: return "Главная"
        case .search: return "Поиск"
        case .assistant: return "Ассистент"
        case .library: return "Медиатека"
        case .settings: return "Настройки"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .assistant: return "sparkles"
        case .library: return "square.stack.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

extension View {
    /// Экран открыли быстрой кнопкой, чтобы писать: показать клавиатуру, когда он встанет на место
    func onTypingRequest(in tab: AppTab, perform showKeyboard: @escaping () -> Void) -> some View {
        onReceive(AppRouter.shared.$typingTab) { requested in
            guard requested == tab else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                AppRouter.shared.typingTab = nil
                showKeyboard()
            }
        }
    }
}

/// Глобальная навигация: вкладки, плеер, общие листы и всплывающие уведомления
final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let icon: String
        var action: ToastAction? = nil

        static func == (lhs: Toast, rhs: Toast) -> Bool { lhs.id == rhs.id }
    }

    /// Кнопка в сообщении, например «Вернуть»
    struct ToastAction {
        let title: String
        let perform: () -> Void
    }

    @Published var selectedTab: AppTab = .home
    @Published var isPlayerExpanded = false
    /// Экран Shazam: узнать песню вокруг
    @Published var isShazamPresented = false
    @Published var addToPlaylistTrack: PlaylistTrack? = nil
    /// Трек, для которого открыта «История трека»
    @Published var storyTrack: PlayerTrack? = nil
    /// Песня, для которой открыт лист «Похожие на …»
    @Published var similarSeed: SimilarSeed? = nil
    /// Релиз из уведомления «Новый релиз» — открывается листом
    @Published var releaseToOpen: AppleAlbumItem? = nil
    /// «Вход» листом: по ссылке с экрана нового устройства или из пустой медиатеки
    @Published var accountToOpen: AccountSheet.Request? = nil
    @Published var toast: Toast? = nil
    /// Меняется, когда поиск надо открыть чистым: экран строится заново
    @Published var searchNumber = 0
    /// Вкладка, где сразу нужна клавиатура
    @Published var typingTab: AppTab? = nil
    /// Забирает сообщение, если на экране его сейчас не увидят (см. `QuickActions`): true — забрало
    var messageOutlet: ((Toast) -> Bool)? = nil

    private var toastWorkItem: DispatchWorkItem?

    private init() {}

    func select(_ tab: AppTab) {
        HapticManager.shared.triggerSelection()
        withAnimation(.easeInOut(duration: 0.18)) {
            selectedTab = tab
        }
    }

    func expandPlayer() {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
            isPlayerExpanded = true
        }
    }

    func collapsePlayer() {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) {
            isPlayerExpanded = false
        }
    }

    func addToPlaylist(_ track: PlaylistTrack) {
        closingSongSheet { self.addToPlaylistTrack = track }
    }

    func showStory(_ track: PlayerTrack) {
        closingSongSheet { self.storyTrack = track }
    }

    /// «Искать похожую»: лист с песнями того же исполнителя и похожих на него
    func showSimilar(_ seed: SimilarSeed) {
        HapticManager.shared.triggerSelection()
        // В самом листе «Похожие» просто меняется песня
        if similarSeed != nil {
            similarSeed = seed
        } else {
            closingSongSheet { self.similarSeed = seed }
        }
    }

    func closeSheets() {
        isShazamPresented = false
        addToPlaylistTrack = nil
        storyTrack = nil
        similarSeed = nil
        releaseToOpen = nil
        accountToOpen = nil
    }

    /// Листы показывает корень приложения, по одному: пока открыт лист с песнями (Shazam, «Похожие», релиз),
    /// другой не появится. Поэтому сначала закрываем его, а когда он уедет — открываем нужный
    private func closingSongSheet(_ open: @escaping () -> Void) {
        guard isShazamPresented || similarSeed != nil || releaseToOpen != nil else {
            open()
            return
        }
        isShazamPresented = false
        similarSeed = nil
        releaseToOpen = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: open)
    }

    func showToast(_ message: String, icon: String = "checkmark.circle.fill", action: ToastAction? = nil) {
        // Сообщения приходят и из фоновых задач — интерфейс меняем только на главном потоке
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.showToast(message, icon: icon, action: action) }
            return
        }
        let new = Toast(message: message, icon: icon, action: action)
        if messageOutlet?(new) == true { return }
        toastWorkItem?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            toast = new
        }
        let workItem = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.25)) {
                self?.toast = nil
            }
        }
        toastWorkItem = workItem
        // Длинное сообщение должно успеть прочитаться, а до кнопки надо ещё дотянуться
        let seconds = action == nil ? min(max(1.8, Double(message.count) * 0.055), 5) : 6
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: workItem)
    }

    func hideToast() {
        toastWorkItem?.cancel()
        withAnimation(.easeOut(duration: 0.25)) {
            toast = nil
        }
    }

    /// Нажата кнопка в сообщении
    func runToastAction(_ action: ToastAction) {
        hideToast()
        action.perform()
    }
}
