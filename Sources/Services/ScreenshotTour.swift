import CryptoKit
import SwiftUI
import UIKit

/// Фототур для CI: приложение само обходит экраны в светлой и тёмной теме, а workflow
/// (.github/workflows/app-screenshots.yml) снимает скриншот на каждой строке `TOUR SHOT <имя>`.
/// Перед обходом — тестовые данные: 6 песен-тонов в медиатеке, история, избранное, мини-плеер на паузе.
/// С аргументом `-accountServer http://127.0.0.1:8790` (server/dev.mts на том же Mac) — ещё вход и второе устройство.
/// Запуск — аргумент `-ScreenshotTour YES`; в конце приложение завершается. `-ScreenshotTour seed` — только данные,
/// дальше приложение живёт как обычно (так его берёт проверка кнопок и виджета, Tools/ControlCheck).
@MainActor
enum ScreenshotTour {
    static let launchArgument = "-ScreenshotTour"

    nonisolated static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

    /// Вымышленные исполнители и названия — у импортированных файлов имя «Исполнитель - Название»
    private static let songs = [
        ("Северный ветер", "Ночной город"), ("Лето", "Тёплый свет"), ("Mira Vale", "Paper Moon"),
        ("Оркестр тишины", "Сны наяву"), ("Blue Harbor", "Late Train"), ("Тихие окна", "Дорога домой")
    ]

    /// Ролик Blender Foundation со свободной лицензией: его «находит» Shazam, на него же ведёт ссылка из приложения YouTube
    private static let videoID = "aqz-KE-bpKQ"
    private static let videoLink = "https://youtu.be/\(videoID)?si=tour"

    static func run() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        try? FileManager.default.removeItem(at: folder)
        emit("TOUR START")
        // Кадры имеют смысл, только если приложение на экране (а не в фоне за домашним экраном)
        let active = await waitFor(30) { UIApplication.shared.applicationState == .active }
        emit("TOUR STATE \(active ? "active" : "not-active")")
        let isTour = UserDefaults.standard.string(forKey: "ScreenshotTour") != "seed"
        if isTour { await visitEmpty() }
        await seed()
        guard isTour else { return }
        for mode in [AppearanceMode.light, .dark] {
            UserDefaults.standard.set(mode.rawValue, forKey: AppearanceMode.storageKey)
            await visitScreens(suffix: mode.rawValue)
            await visitAccount(suffix: mode.rawValue)
            if #available(iOS 17.0, *) { await pressQuickButtons(suffix: mode.rawValue) }
        }
        UserDefaults.standard.set(AppearanceMode.system.rawValue, forKey: AppearanceMode.storageKey)
        emit("TOUR DONE")
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        exit(0)
    }

    // MARK: Данные

    private static func seed() async {
        var urls: [URL] = []
        for (index, song) in songs.enumerated() {
            guard let tone = AppSelfTest.makeTone(index: index, seconds: 40) else { continue }
            let named = FileManager.default.temporaryDirectory.appendingPathComponent("\(song.0) - \(song.1).caf")
            try? FileManager.default.removeItem(at: named)
            guard (try? FileManager.default.moveItem(at: tone, to: named)) != nil else { continue }
            urls.append(named)
        }
        DeviceMediaScanner.shared.importFiles(from: urls)
        _ = await waitFor(25) { LibraryStore.shared.tracks.count >= urls.count }

        let player = AudioPlayerManager.shared
        let tracks = LibraryStore.shared.tracks.map { $0.toPlayerTrack() }
        if tracks.count >= 2 {
            player.isMuted = true
            // Две песни в историю, одна — в избранное; мини-плеер остаётся на паузе
            player.play(track: tracks[1], in: tracks)
            _ = await waitFor(10) { player.playbackState == .playing }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            player.play(track: tracks[0], in: tracks)
            _ = await waitFor(10) { player.playbackState == .playing }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            let favorite = tracks[0].toPlaylistTrack()
            if !PlaylistManager.shared.isTrackFavorite(trackId: favorite.id) {
                PlaylistManager.shared.toggleFavorite(track: favorite)
            }
            if player.playbackState == .playing { player.togglePlayPause() }
        }
        SongOfDay.shared.refresh()

        let found = ShazamRecord(id: "tour", title: "Big Buck Bunny", artist: "Blender Foundation", artworkURLString: nil,
                                 appleMusicURLString: nil, youTubeID: videoID, youTubeDuration: 635, foundAt: Date())
        if let track = found.youTubeTrack { AppleSongPlayback.shared.preset(track, for: found.song.id) }
        UserDefaults.standard.set(try? JSONEncoder().encode(found), forKey: ShazamService.rehearsalKey)

        // Ссылка в буфере обмена: кнопка вставки на экране поиска включается, только когда есть что вставить
        UIPasteboard.general.string = videoLink
        emit("TOUR SEEDED tracks=\(tracks.count)")
    }

    // MARK: Экраны

    /// Приложение только что установили: песен ещё нет
    private static func visitEmpty() async {
        AppRouter.shared.select(.library)
        await shot("empty-library")
        AppRouter.shared.select(.home)
        await shot("empty-home")
    }

    private static func visitScreens(suffix: String) async {
        let router = AppRouter.shared
        router.isPlayerExpanded = false
        router.storyTrack = nil

        let tabs: [(AppTab, String)] = [(.home, "home"), (.search, "search"), (.assistant, "assistant"), (.settings, "settings")]
        for (tab, name) in tabs {
            router.select(tab)
            await shot("\(name)-\(suffix)")
        }

        router.select(.search)
        let link = PastedLinkModel.shared
        link.open(videoLink)
        let opened = await waitFor(20) {
            if case .song = link.state { return true }
            return false
        }
        emit("TOUR LINK opened=\(opened)")
        await shot("link-\(suffix)")
        // Канал по имени: ссылка сама открывает страницу
        link.open("https://youtube.com/@BlenderOfficial?si=tour")
        let pageOpened = await waitFor(20) { link.isPageOpen }
        emit("TOUR LINK page=\(pageOpened)")
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        await shot("link-page-\(suffix)")
        link.isPageOpen = false
        try? await Task.sleep(nanoseconds: 900_000_000)
        link.clear()

        UserDefaults.standard.set(false, forKey: "libraryGallery")
        router.select(.library)
        await shot("library-\(suffix)")
        UserDefaults.standard.set(true, forKey: "libraryGallery")
        await shot("library-gallery-\(suffix)")
        UserDefaults.standard.set(false, forKey: "libraryGallery")

        // Плеер открываем отдельно от смены вкладки и даём ему лишнее время: первый раз он строится дольше,
        // и в светлом проходе снимок однажды поймал главную вместо плеера
        router.select(.home)
        try? await Task.sleep(nanoseconds: 700_000_000)
        router.expandPlayer()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        if !router.isPlayerExpanded { router.expandPlayer() }
        emit("TOUR PLAYER expanded=\(router.isPlayerExpanded) hasTrack=\(AudioPlayerManager.shared.currentTrack != nil)")
        await shot("player-\(suffix)")
        router.collapsePlayer()
        try? await Task.sleep(nanoseconds: 900_000_000)

        if let track = AudioPlayerManager.shared.currentTrack {
            router.showStory(track)
            await shot("story-\(suffix)")
            router.storyTrack = nil
            try? await Task.sleep(nanoseconds: 1_200_000_000)
        }
    }

    // MARK: Вход

    private static let (login, password) = ("mira", "paper moon 77")

    /// Магнитола с тем же логином — обычными запросами к тому же серверу
    @MainActor
    private struct Car {
        private(set) var token = ""

        @discardableResult
        func ask(_ name: String, _ body: [String: Any]) async -> [String: Any] {
            guard let url = URL(string: "\(AccountServer.address)/api/v1/\(name)") else { return [:] }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            guard let (data, _) = try? await URLSession.shared.data(for: request) else { return [:] }
            return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }

        mutating func enter() async {
            let device = ["name": "Магнитола", "kind": "car", "key": "tour-car"]
            token = await ask("signin", ["login": login, "password": password, "device": device])["token"] as? String ?? ""
        }

        func send(_ changes: [String: Any]) async -> [String: Any] {
            await ask("sync", ["have": "", "now": Date().milliseconds, "changes": changes])
        }

        static func song(_ number: Int, _ title: String, _ artist: String) -> [String: Any] {
            ["video": String(format: "tour%07d", number), "title": title, "artist": artist, "seconds": 180 + number, "at": Date().milliseconds - number * 60_000]
        }
    }

    /// Ответ «своей Apple» с того же сервера: настоящую в симуляторе не спросить, там нет аккаунта Apple
    private static func appleProof(of person: String) async -> AppleProof? {
        let nonce = UUID().uuidString
        let mark = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
        guard let url = URL(string: "\(AccountServer.address)/dev/apple?who=\(person)&nonce=\(mark)"),
              let (data, _) = try? await URLSession.shared.data(from: url), let token = String(data: data, encoding: .utf8) else { return nil }
        return AppleProof(token: token, nonce: nonce)
    }

    private static func visitAccount(suffix: String) async {
        guard UserDefaults.standard.string(forKey: "accountServer") != nil else { return }
        func check(_ isRight: Bool, _ what: String) { emit("TOUR ACCOUNT \(isRight ? "ok" : "FAILED"): \(what)") }
        let (router, account) = (AppRouter.shared, Account.shared)
        func close() async {
            router.accountToOpen = nil
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        var hearts: Int { PlaylistManager.shared.playlists.first { $0.id == PlaylistManager.favoritesUUID }?.tracks.count ?? 0 }
        let own = hearts

        router.accountToOpen = .init()
        await shot("account-out-\(suffix)")
        await close()
        router.accountToOpen = .init(showsCode: true)
        await shot("account-code-\(suffix)")
        let isNew = suffix == AppearanceMode.light.rawValue
        let trouble = isNew ? await account.signUp(login: login, password: password) : await account.signIn(login: login, password: password)
        check(trouble == nil && account.isIn && AccountVault.session() != nil, "вход \(trouble ?? "")")

        // В машине поставили ♥, собрали плейлист и скачали песни — здесь это появляется само
        var car = Car()
        await car.enter()
        let songs = [Car.song(1, "Late Train Home", "Blue Harbor"), Car.song(2, "Северное лето", "Северный ветер"), Car.song(3, "Огни трассы", "Тихие окна"),
                     Car.song(4, "Glass Garden", "Mira Vale"), Car.song(5, "Рассвет над рекой", "Лето")]
        // Магнитола вошла заново — о скачанном она рассказывает каждый раз, как и настоящая
        var changes: [String: Any] = ["songs": ["add": songs]]
        if isNew {
            let list: [String: Any] = ["id": UUID().uuidString.lowercased(), "name": "В дорогу", "at": Date().milliseconds, "songs": Array(songs.suffix(3))]
            changes["favorites"] = ["add": Array(songs.prefix(2))]
            changes["playlists"] = ["add": [list]]
        }
        _ = await car.send(changes)
        let isSynced = await account.sync()
        check(isSynced && hearts == own + (isNew ? 2 : 0), "♥ из машины: было \(own), стало \(hearts)")
        check(PlaylistManager.shared.playlists.contains { $0.name == "В дорогу" && $0.tracks.count == 3 }, "плейлист из машины")
        check(account.devices.map { $0.kind }.sorted() == (isNew ? ["car", "iphone"] : ["car", "iphone", "tablet"])
            && account.elsewhere.first?.songs.count == songs.count, "устройства \(account.devices.map { $0.name })")
        let library = await car.send([:])["library"] as? [String: Any]
        let shared = (library?["favorites"] as? [Any])?.count ?? -1
        check(shared == hearts, "♥ с iPhone в машине: \(shared)")
        await listenTogether(car, suffix: suffix, check: check)
        await shot("account-in-\(suffix)")
        if let list = topView().flatMap({ scrollView(in: $0) }) {
            list.setContentOffset(CGPoint(x: 0, y: max(list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height, 0)), animated: false)
            await shot("account-in-end-\(suffix)")
        }
        await close()

        // Новое устройство показало код, и на него навели камеру: открывается вопрос
        let tablet = Car()
        let asked = await tablet.ask("link/start", ["device": ["name": "Планшет", "kind": "tablet", "key": "tour-tablet"]])
        let (code, secret) = (asked["code"] as? String ?? "", asked["secret"] as? String ?? "")
        if let link = URL(string: "cloudplayer-link://connect?code=\(code)") { _ = await UIApplication.shared.open(link) }
        let isOpened = await waitFor(8) { router.accountToOpen?.code == code }
        check(isOpened, "ссылка открыла вопрос")
        await shot("account-connect-\(suffix)")
        let isEarly = await tablet.ask("link/claim", ["code": code, "secret": secret])["token"] == nil
        let refusal = await account.confirm(code)
        let isLetIn = await tablet.ask("link/claim", ["code": code, "secret": secret])["token"] != nil
        check(isEarly && refusal == nil && isLetIn, "новое устройство вошло только после разрешения \(refusal ?? "")")
        await close()

        if let other = account.elsewhere.first, let root = topView()?.window?.rootViewController {
            let page = UIHostingController(rootView: NavigationStack { SharedSongsView(title: other.device.name, songs: other.songs, about: "Эти песни скачаны на «\(other.device.name)»") }.themed())
            root.present(page, animated: false)
            await shot("account-elsewhere-\(suffix)")
            page.dismiss(animated: false)
        }

        let before = hearts
        let problem = await account.signOut(keepsSongs: true)
        check(problem == nil && !account.isIn && AccountVault.session() == nil && hearts == before, "вышли, а песни остались \(problem ?? "")")

        // Без логина: через Apple
        guard let apple = await appleProof(of: "tour-\(suffix)") else { return check(false, "ответ Apple") }
        let first = await account.enter(with: apple)
        check(first == .isNew && !account.isIn, "через Apple впервые — сначала вопрос")
        let second = await account.enter(with: apple, creates: true)
        let isSaved = await account.sync()
        check(second == .done && isSaved && account.login == "" && account.hasApple == true && hearts == before, "вход с Apple \(second)")
        router.accountToOpen = .init()
        await shot("account-apple-\(suffix)")
        if let list = topView().flatMap({ scrollView(in: $0) }) {
            list.setContentOffset(CGPoint(x: 0, y: max(list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height, 0)), animated: false)
            await shot("account-apple-end-\(suffix)")
        }
        await close()
        let named = await account.setLogin("apple-\(suffix)", password: password)
        await account.sync()
        check(named == nil && account.login == "apple-\(suffix)", "логин к аккаунту Apple \(named ?? "")")
        let deleted = await account.delete()
        check(deleted == nil && !account.isIn && hearts == before, "аккаунт удалён, песни остались \(deleted ?? "")")
    }

    /// Дальше — ни одной просьбы сверить: сделанное в машине появляется само, пока приложение на экране, а своё само уходит
    private static func listenTogether(_ car: Car, suffix: String, check: (Bool, String) -> Void) async {
        let (radio, account) = (LiveRadio.shared, Account.shared)
        func stations() async -> [String] {
            let library = await car.send([:])["library"] as? [String: Any]
            return (library?["stations"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        }
        account.opened()
        _ = await waitFor(5) { !account.isBusy }

        let road: [String: Any] = ["id": "tour-road-\(suffix)", "name": "Радио «Дорога»", "url": "https://radio.example/road.mp3", "country": "Armenia", "code": "AM", "bitrate": 128]
        var from = Date()
        _ = await car.send(["stations": ["was": [], "now": [road]], "extras": ["set": ["filter.dark": "false"]]])
        let isHere = await waitFor(12) { radio.favoriteStations.contains { $0.id == "tour-road-\(suffix)" } }
        check(isHere, "станция из машины появилась сама через \(Int(Date().timeIntervalSince(from) * 1000)) мс")
        check(UserDefaults.standard.object(forKey: ContentFilter.darkKey) as? Bool == false, "и настройка тоже")

        radio.toggleFavorite(LiveStation(id: "tour-own-\(suffix)", name: "Своя волна", streamURL: "http://radio.example/own.mp3", favicon: nil, tags: "", country: "Armenia", countryCode: "AM", codec: "MP3", bitrate: 128, votes: 0))
        from = Date()
        var isThere = false
        while !isThere, Date().timeIntervalSince(from) < 12 { isThere = await stations().first == "tour-own-\(suffix)" }
        check(isThere, "★ с iPhone в машине через \(Int(Date().timeIntervalSince(from) * 1000)) мс")
        let theirs = await stations()
        check(theirs == radio.favoriteStations.map(\.id), "станции одни и те же: \(theirs)")
    }

    /// Самое верхнее, что сейчас на экране
    private static func topView() -> UIView? {
        var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        while let next = top?.presentedViewController { top = next }
        return top?.view
    }

    /// Быстрые кнопки, которые открывают приложение: те же команды, что iOS по нажатию
    @available(iOS 17.0, *)
    private static func pressQuickButtons(suffix: String) async {
        let router = AppRouter.shared
        guard let root = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController }).first else { return }
        let help = HelpSheet.Flag()
        let host = UIHostingController(rootView: HelpSheet(flag: help))
        root.addChild(host)
        root.view.addSubview(host.view)
        help.isShown = true
        _ = await waitFor(5) { root.presentedViewController != nil }
        let sheet = root.presentedViewController
        await shot("quick-page-\(suffix)")
        if let list = sheet.flatMap({ scrollView(in: $0.view) }) {
            let bottom = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
            list.setContentOffset(CGPoint(x: 0, y: max(bottom, 0)), animated: false)
            await shot("quick-page-end-\(suffix)")
        }

        _ = try? await RecognizeSongIntent().perform()
        let listens = await waitFor(6) { router.isShazamPresented && root.presentedViewController != nil && root.presentedViewController !== sheet }
        await shot("quick-shazam-\(suffix)")
        emit("TOUR QUICK shazam=\(listens) state=\(ShazamService.shared.state) otherSheetOpen=\(help.isShown)")

        router.expandPlayer()
        _ = try? await SearchMusicIntent().perform()
        let searches = await waitFor(6) { router.selectedTab == .search && router.typingTab == nil }
        await shot("quick-search-\(suffix)")
        emit("TOUR QUICK search=\(searches) typing=\(isTyping) shazamClosed=\(!router.isShazamPresented) playerClosed=\(!router.isPlayerExpanded)")

        _ = try? await OpenAssistantIntent().perform()
        let asks = await waitFor(6) { router.selectedTab == .assistant && router.typingTab == nil }
        await shot("quick-assistant-\(suffix)")
        emit("TOUR QUICK assistant=\(asks) typing=\(isTyping)")

        let link = PastedLinkModel.shared
        _ = try? await OpenCopiedLinkIntent().perform()
        let opened = await waitFor(20) {
            if case .song = link.state { return true }
            return false
        }
        await shot("quick-link-\(suffix)")
        emit("TOUR QUICK link=\(opened) tab=\(router.selectedTab)")
        link.clear()

        // Лист, который закрыла быстрая кнопка, должен открываться и дальше
        help.isShown = true
        let reopened = await waitFor(5) { root.presentedViewController != nil }
        emit("TOUR QUICK otherSheetReopens=\(reopened)")
        help.isShown = false
        _ = await waitFor(5) { root.presentedViewController == nil }
        host.view.removeFromSuperview()
        host.removeFromParent()
    }

    /// Подсказка в листе со своим состоянием — как «Текст песни» или «Порядок разделов»: быстрая кнопка его закрывает
    private struct HelpSheet: View {
        final class Flag: ObservableObject {
            @Published var isShown = false
        }

        @ObservedObject var flag: Flag

        var body: some View {
            Color.clear.sheet(isPresented: $flag.isShown) {
                NavigationStack { QuickButtonsView() }.themed()
            }
        }
    }

    /// Курсор стоит в поле ввода
    private static var isTyping: Bool {
        func holder(in view: UIView) -> Bool { view.isFirstResponder || view.subviews.contains(where: holder) }
        return UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.contains(where: holder)
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        (view as? UIScrollView) ?? view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    /// Дать экрану устояться (анимации, обложки) и снять его. Снимает само приложение — содержимое своих окон
    /// (с листами поверх): снимок системой по строке в консоли опаздывал, вывод доходил с задержкой
    private static func shot(_ name: String) async {
        try? await Task.sleep(nanoseconds: 2_800_000_000)
        let saved = capture(name)
        emit("TOUR SHOT \(name) \(saved ? "saved" : "failed")")
        try? await Task.sleep(nanoseconds: 400_000_000)
    }

    /// Папка снимков в Documents приложения — оттуда их забирает workflow
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ScreenshotTour", isDirectory: true)
    }

    private static func capture(_ name: String) -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return false }
        let windows = scene.windows
            .filter { !$0.isHidden && $0.alpha > 0 }
            .sorted { $0.windowLevel.rawValue < $1.windowLevel.rawValue }
        guard let main = windows.first else { return false }
        let image = UIGraphicsImageRenderer(bounds: main.bounds).image { _ in
            for window in windows {
                window.drawHierarchy(in: window.frame, afterScreenUpdates: true)
            }
        }
        guard let data = image.pngData() else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? data.write(to: folder.appendingPathComponent(name + ".png"))) != nil
    }

    /// Строка для workflow — сразу, без буфера: по ней снимают кадр
    private static func emit(_ line: String) {
        print(line)
        fflush(stdout)
    }

    private static func waitFor(_ timeout: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return condition()
    }
}
