import UIKit
import UserNotifications

/// Что делают быстрые кнопки: в Пункте управления, на экране блокировки, на кнопке действия, в «Командах» и на виджете.
/// Музыкой они управляют в фоне (закрытое приложение iOS запускает сама), а Shazam, ссылка, поиск и ассистент
/// открывают приложение сразу на нужном месте
@MainActor
enum QuickActions {
    private static var player: AudioPlayerManager { .shared }
    private static var router: AppRouter { .shared }

    static func run(_ button: QuickButton) async {
        print("QuickActions: «\(button.title)»")
        switch button {
        case .shazam, .link, .search, .assistant:
            // Нажатие не держим: экран покажется, когда приложение выйдет вперёд
            opening?.cancel()
            opening = Task { await open(button) }
        case .wave:
            await inBackground { await playWave() }
        case .favorites:
            await inBackground { await playFavorites() }
        case .like:
            await inBackground { await like() }
        case .dislike:
            await inBackground { await dislike() }
        case .playPause:
            await inBackground { await playPause() }
        case .next:
            await inBackground { await next() }
        }
    }

    /// Кнопка «назад» на виджете
    static func previous() async {
        await inBackground {
            guard player.currentTrack != nil else { return }
            player.previousTrack()
            await waitForMusic()
        }
    }

    /// 👎 на виджете: песня та, что на нём показана, — виджет мог ещё не обновиться
    static func dislike(trackID: String, removesMark: Bool) async {
        await inBackground {
            guard let track = ([player.currentTrack].compactMap { $0 } + player.playlist).first(where: { $0.id == trackID }) else { return }
            if removesMark {
                Dislikes.shared.remove(track)
            } else {
                Dislikes.shared.mark(track)
                await waitForMusic()
            }
        }
    }

    // MARK: Музыка

    private static func playPause() async {
        guard player.currentTrack != nil else {
            await playWave()
            return
        }
        playOrPause()
        await waitForMusic()
    }

    private static func playOrPause() {
        // Прошлое нажатие музыки не дождалось. Для плеера она всё ещё загружается, и нажатие поставило бы паузу,
        // а человек пробует снова: ставим паузу сами и сразу включаем
        if unheardID != nil, unheardID == player.currentTrack?.id, player.playbackState == .loading {
            player.togglePlayPause()
        }
        player.togglePlayPause()
    }

    /// Песня, которая не зазвучала за всё время, что было у нажатия
    private static var unheardID: String? = nil

    /// «Моя волна», а без Apple Music — «Микс дня», как большая кнопка на главной
    private static func playWave() async {
        let isOn = AppleCatalog.isAvailable ? MyWave.shared.isActive : dailyMix == player.playlist.map { $0.id }
        if isOn, player.currentTrack != nil {
            playOrPause()
        } else if AppleCatalog.isAvailable {
            MyWave.shared.start()
        } else {
            let mix = Mixes.dailyMix(library: LibraryStore.shared.tracks, favorites: favorites, history: .shared)
            guard !mix.isEmpty else {
                router.showToast("Включать пока нечего: добавьте музыку в приложении", icon: "music.note")
                return
            }
            player.playInOrder(mix)
            dailyMix = player.playlist.map { $0.id }
        }
        await waitForMusic()
    }

    /// Очередь, которую эта кнопка собрала без Apple Music: второе нажатие ставит её на паузу
    private static var dailyMix: [String] = []

    private static func playFavorites() async {
        guard !favorites.isEmpty else {
            router.showToast("В избранном пока пусто. Ставьте ♥ песням, которые нравятся", icon: "heart")
            return
        }
        player.playShuffled(favorites.map { $0.toPlayerTrack() })
        await waitForMusic()
    }

    private static var favorites: [PlaylistTrack] {
        PlaylistManager.shared.playlists.first { $0.id == PlaylistManager.favoritesUUID }?.tracks ?? []
    }

    private static func next() async {
        guard player.currentTrack != nil else {
            await playWave()
            return
        }
        guard player.nextTrack() else {
            router.showToast("Это последняя песня в очереди", icon: "forward.end.fill")
            return
        }
        await waitForMusic()
    }

    // MARK: ♥ и 👎

    private static func like() async {
        guard var track = player.currentTrack else {
            router.showToast("Сейчас ничего не играет, ♥ ставить нечему", icon: "heart")
            return
        }
        if LiveRadio.isLive(track) {
            guard LiveRadio.shared.nowPlaying != nil else {
                router.showToast("Станция не сообщает, какая песня звучит", icon: "dot.radiowaves.left.and.right")
                return
            }
            // Что вышло, эфир скажет сам
            LiveRadio.shared.saveCurrentSong()
            await wait(20) { !LiveRadio.shared.savingSong }
            return
        }
        let title = short(NowPlayingAppleInfo.shared.display(for: track).title)
        if AppleSongPlayback.isPlaceholder(track.id) {
            // Песня из Apple Music, звук для неё ещё ищется
            let found = await AppleSongPlayback.shared.resolvePlaceholder(track.id)
            guard let song = found.track else {
                router.showToast(found.reachable ? "«\(title)» нет на YouTube, ♥ не поставить" : "YouTube не ответил, ♥ не поставлено", icon: "exclamationmark.triangle.fill")
                return
            }
            track = song
        }
        guard !PlaylistManager.shared.isTrackFavorite(trackId: track.id) else {
            router.showToast("«\(title)» уже в избранном", icon: "heart.fill")
            return
        }
        PlaylistManager.shared.addFavorite(track.toPlaylistTrack())
        router.showToast("♥ «\(title)» — в избранном", icon: "heart.fill")
    }

    private static func dislike() async {
        guard let track = player.currentTrack else {
            router.showToast("Сейчас ничего не играет, 👎 ставить нечему", icon: "hand.thumbsdown")
            return
        }
        guard Dislikes.canMark(track) else {
            router.showToast(LiveRadio.isLive(track) ? "👎 ставится песням, а это прямой эфир" : "👎 ставится песням, а это аудиокнига", icon: "hand.thumbsdown")
            return
        }
        // Второе касание двойного нажатия пришлось бы уже на следующую песню
        guard Date().timeIntervalSince(lastDislike) > 0.8 else { return }
        lastDislike = Date()
        if Dislikes.shared.contains(track) {
            player.nextTrack()
        } else {
            Dislikes.shared.mark(track)
        }
        await waitForMusic()
    }

    private static var lastDislike = Date.distantPast

    // MARK: Работа в фоне

    /// Сколько кнопок сейчас работает
    private static var running = 0

    private static func inBackground(_ work: @MainActor () async -> Void) async {
        running += 1
        router.messageOutlet = { answer($0) }
        await prepare()
        await work()
        running -= 1
        if running == 0 { router.messageOutlet = nil }
    }

    /// iOS могла запустить приложение только что или разбудить после долгого сна
    private static func prepare() async {
        // Плеер возвращает очередь с прошлого раза и заканчивает это следующим шагом главного потока.
        // Прошлая ошибка к этому нажатию не относится
        player.playbackErrorMessage = nil
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        StreamProxy.shared.wake()
        Task.detached(priority: .utility) { await YouTubeLinks.shared.warmUp() }
    }

    /// Дождаться звука: пока нажатие не закончено, iOS даёт приложению работать, а потом усыпит его, если оно молчит
    private static func waitForMusic() async {
        let deadline = Date().addingTimeInterval(24)
        var trouble: String? = nil
        var silentSince: Date? = nil
        while Date() < deadline {
            // Волна ещё подбирает песни, а в плеере пока прошлая
            if !MyWave.shared.isLoading {
                switch player.playbackState {
                case .playing, .paused:
                    unheardID = nil
                    return
                case .loading:
                    silentSince = nil
                case .stopped:
                    // Песня не включилась: плеер сам пробует следующую, самая долгая пауза перед ней — 8 с
                    if Date().timeIntervalSince(silentSince ?? Date()) > 10 { return }
                    silentSince = silentSince ?? Date()
                }
            }
            // На экране приложения это же сообщение показывает плеер
            if player.playbackErrorMessage != trouble {
                trouble = player.playbackErrorMessage
                if let trouble = trouble, isHidden { notify(trouble) }
            }
            await pause(0.2)
        }
        unheardID = player.currentTrack?.id
        if isHidden { notify("Музыка не загрузилась. Проверьте интернет и нажмите ещё раз") }
    }

    // MARK: Экраны

    private static var opening: Task<Void, Never>? = nil

    private static func open(_ button: QuickButton) async {
        // Микрофон и буфер обмена iOS даёт только приложению на экране. Если за минуту оно так и не вышло
        // (передумали разблокировать iPhone), открывать уже нечего
        guard await wait(60, until: { UIApplication.shared.applicationState == .active }) else { return }
        if button == .shazam {
            // Песня рядом может кончиться: слушаем сразу, а экран покажется следом
            ShazamService.shared.start()
            guard !router.isShazamPresented else { return }
            await closeSheets()
            if !Task.isCancelled { router.isShazamPresented = true }
            return
        }
        await closeSheets()
        guard !Task.isCancelled else { return }
        router.collapsePlayer()
        switch button {
        case .link:
            openSearch()
            // Экран поиска строится заново, карточка песни должна появиться уже на нём
            await pause(0.4)
            openCopiedLink()
        case .search:
            openSearch()
            router.typingTab = .search
        default:
            router.selectedTab = .assistant
            router.typingTab = .assistant
        }
    }

    /// Чистый экран поиска: без прошлого запроса, открытых страниц и карточки по прошлой ссылке
    private static func openSearch() {
        PastedLinkModel.shared.isPageOpen = false
        PastedLinkModel.shared.clear()
        router.searchNumber += 1
        router.selectedTab = .search
    }

    /// Поверх открытого листа второй iOS не покажет. Часть листов открыта не из корня приложения — их закрывает UIKit
    private static func closeSheets() async {
        router.closeSheets()
        guard let root = rootController, root.presentedViewController != nil else { return }
        root.dismiss(animated: false)
        await wait(1.5) { root.presentedViewController == nil }
        // SwiftUI отмечает у себя, что лист закрыт
        await pause(0.1)
    }

    private static var rootController: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return (scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first)?.rootViewController
    }

    private static func openCopiedLink() {
        let link = PastedLinkModel.shared
        let board = UIPasteboard.general
        // Есть ли что вставить, iOS говорит без спроса, а перед чтением спрашивает разрешение — поэтому читаем один раз
        guard board.hasStrings || board.hasURLs else {
            link.open("")
            return
        }
        guard let text = board.hasStrings ? board.string : board.url?.absoluteString else {
            router.showToast("Ссылку можно вставить кнопкой под строкой поиска", icon: "link")
            return
        }
        link.open(text)
    }

    // MARK: Ответ

    private static var isHidden: Bool {
        UIApplication.shared.applicationState == .background
    }

    /// Сообщение приложения, которое на экране сейчас не увидят: true — показали иначе
    private static func answer(_ toast: AppRouter.Toast) -> Bool {
        switch UIApplication.shared.applicationState {
        case .active:
            return false
        case .background:
            notify(toast.message)
        default:
            // Поверх приложения ещё открыт Пункт управления: под ним сообщение успело бы исчезнуть
            Task {
                guard await wait(30, until: { UIApplication.shared.applicationState == .active }) else { return }
                router.showToast(toast.message, icon: toast.icon, action: toast.action)
            }
        }
        return true
    }

    private static let answerID = "quick-action"
    private static var answerNumber = 0
    private static var answerWork = UIBackgroundTaskIdentifier.invalid

    /// Короткий ответ без звука, который сам исчезает. Без разрешения на уведомления iOS его просто не покажет
    private static func notify(_ text: String) {
        answerNumber += 1
        let number = answerNumber
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.body = text
        center.add(UNNotificationRequest(identifier: answerID, content: content, trigger: nil))

        // Убираем его сами, а приложение без музыки iOS сразу усыпила бы — просим ещё несколько секунд
        endAnswerWork()
        answerWork = UIApplication.shared.beginBackgroundTask { endAnswerWork() }
        Task {
            await pause(6)
            guard number == answerNumber else { return }
            center.removeDeliveredNotifications(withIdentifiers: [answerID])
            endAnswerWork()
        }
    }

    private static func endAnswerWork() {
        guard answerWork != .invalid else { return }
        UIApplication.shared.endBackgroundTask(answerWork)
        answerWork = .invalid
    }

    // MARK: Мелочи

    private static func short(_ title: String) -> String {
        title.count > 40 ? title.prefix(39).trimmingCharacters(in: .whitespaces) + "…" : title
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// true — дождались
    @discardableResult
    private static func wait(_ seconds: Double, until isReady: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !Task.isCancelled {
            if isReady() { return true }
            await pause(0.1)
        }
        return false
    }
}
