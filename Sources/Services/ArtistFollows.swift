import Foundation
import MusicKit
import UserNotifications
import BackgroundTasks
import UIKit

/// Последний известный релиз исполнителя (альбом или сингл в Apple Music)
struct KnownRelease: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let artist: String
    let artworkTemplate: String?
    let releaseDate: Date?
    let isSingle: Bool

    var album: AppleAlbumItem {
        AppleAlbumItem(
            id: id,
            title: title,
            artist: artist,
            artworkTemplate: artworkTemplate,
            year: releaseDate.map { Calendar.current.component(.year, from: $0) },
            isSingle: isSingle
        )
    }
}

struct FollowedArtist: Codable, Equatable, Identifiable {
    let id: String
    var name: String
    var artworkTemplate: String?
    var followedAt: Date
    var latestRelease: KnownRelease?

    var item: AppleArtistItem {
        AppleArtistItem(id: id, name: name, artworkTemplate: artworkTemplate)
    }
}

/// Подписки на исполнителей Apple Music и уведомления о новых релизах.
/// Своего сервера нет: релизы проверяются при открытии приложения и в фоне (BGAppRefreshTask —
/// как часто, решает iOS), новое — локальное уведомление. Нажатие открывает релиз.
final class ArtistFollows: ObservableObject {
    static let shared = ArtistFollows()

    static let refreshTaskID = "com.samvel.cloudmusicplayer.V7J345DY58.releases"
    /// Настройка «Уведомлять о новых релизах»
    static let notificationsKey = "releaseNotifications"

    @Published private(set) var artists: [FollowedArtist] = []
    /// Файла нет или он не прочитался (см. `PlaylistManager.isUnread`)
    private(set) var isUnread = false
    @Published private(set) var isChecking = false
    @Published private(set) var lastCheck: Date? = nil

    private static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FollowedArtists.json")
    }
    private static let lastCheckKey = "releasesLastCheck"

    private init() {
        if let data = try? Data(contentsOf: Self.fileURL),
           let saved = try? JSONDecoder().decode([FollowedArtist].self, from: data) {
            artists = saved
        } else {
            isUnread = true
        }
        lastCheck = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
    }

    static var notificationsEnabled: Bool {
        UserDefaults.standard.object(forKey: notificationsKey) as? Bool ?? true
    }

    // MARK: Подписка

    func isFollowing(_ artistID: String) -> Bool {
        artists.contains { $0.id == artistID }
    }

    func toggle(_ artist: AppleArtistItem) {
        if isFollowing(artist.id) {
            unfollow(artist.id)
        } else {
            follow(artist)
        }
    }

    func follow(_ artist: AppleArtistItem) {
        guard !isFollowing(artist.id) else { return }
        artists.append(FollowedArtist(id: artist.id, name: artist.name, artworkTemplate: artist.artworkTemplate, followedAt: Date()))
        save()
        HapticManager.shared.triggerNotification(type: .success)
        AppRouter.shared.showToast("Вы подписаны на \(artist.name)", icon: "bell.fill")
        requestNotificationPermission()
        rememberReleases(of: [artist.id])
    }

    /// Подписки, собранные со всех устройств: ни сообщений, ни вопроса об уведомлениях — подписались не здесь
    func replace(with next: [FollowedArtist]) {
        let known = Set(artists.map { $0.id })
        artists = next
        save()
        rememberReleases(of: next.map { $0.id }.filter { !known.contains($0) })
    }

    /// Запоминаем текущий релиз как точку отсчёта — уведомим только о следующих
    private func rememberReleases(of ids: [String]) {
        guard !ids.isEmpty else { return }
        Task {
            for id in ids {
                guard let release = await Self.fetchLatestRelease(artistID: id) else { continue }
                await MainActor.run {
                    guard let index = self.artists.firstIndex(where: { $0.id == id }) else { return }
                    self.artists[index].latestRelease = release
                    self.save()
                }
            }
        }
    }

    /// Подписка по имени (со страницы YouTube Music): ищем исполнителя в Apple Music
    func followByName(_ name: String) {
        Task {
            guard let results = try? await AppleCatalog.search(name, limit: 10) else {
                await MainActor.run { AppRouter.shared.showToast("Не нашли исполнителя в Apple Music", icon: "exclamationmark.triangle.fill") }
                return
            }
            let wanted = AppleMusicCatalog.normalized(name)
            let match = results.artists.first { AppleMusicCatalog.normalized($0.name) == wanted } ?? results.artists.first
            await MainActor.run {
                if let match = match {
                    self.follow(match)
                } else {
                    AppRouter.shared.showToast("Не нашли исполнителя в Apple Music", icon: "exclamationmark.triangle.fill")
                }
            }
        }
    }

    func unfollow(_ artistID: String) {
        guard let artist = artists.first(where: { $0.id == artistID }) else { return }
        artists.removeAll { $0.id == artistID }
        save()
        HapticManager.shared.triggerImpact(style: .light)
        AppRouter.shared.showToast("Отписались от \(artist.name)", icon: "bell.slash")
    }

    /// Релизы подписок за последние 90 дней, новые сверху
    var recentReleases: [KnownRelease] {
        let border = Date().addingTimeInterval(-90 * 24 * 3600)
        return artists
            .compactMap { $0.latestRelease }
            .filter { ($0.releaseDate ?? .distantPast) >= border }
            .sorted { ($0.releaseDate ?? .distantPast) > ($1.releaseDate ?? .distantPast) }
    }

    // MARK: Проверка релизов

    /// При открытии приложения — не чаще раза в 3 часа
    func checkIfNeeded() {
        guard !artists.isEmpty, !isChecking else { return }
        if let last = lastCheck, Date().timeIntervalSince(last) < 3 * 3600 { return }
        Task { _ = await checkNow(notify: true) }
    }

    /// Проверить всех исполнителей; возвращает число новых релизов
    @discardableResult
    func checkNow(notify: Bool) async -> Int {
        guard MusicAuthorization.currentStatus == .authorized else { return 0 }
        let list: [FollowedArtist] = await MainActor.run {
            guard !self.isChecking else { return [] }
            self.isChecking = true
            return self.artists
        }
        guard !list.isEmpty else { return 0 }

        var fresh: [(FollowedArtist, KnownRelease)] = []
        for artist in list {
            if Task.isCancelled { break }
            guard let release = await Self.fetchLatestRelease(artistID: artist.id) else { continue }
            let isNew = artist.latestRelease != nil && artist.latestRelease?.id != release.id
            // Старый альбом, всплывший заново (переиздание, смена «последнего»), — не новость
            let recent = (release.releaseDate ?? Date()) > Date().addingTimeInterval(-30 * 24 * 3600)
            await MainActor.run {
                if let index = self.artists.firstIndex(where: { $0.id == artist.id }) {
                    self.artists[index].latestRelease = release
                }
            }
            if isNew && recent {
                fresh.append((artist, release))
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }

        await MainActor.run {
            self.isChecking = false
            self.lastCheck = Date()
            UserDefaults.standard.set(self.lastCheck, forKey: Self.lastCheckKey)
            self.save()
        }
        if notify && Self.notificationsEnabled {
            for (artist, release) in fresh {
                await Self.postNotification(artist: artist, release: release)
            }
        }
        print("ArtistFollows: проверено исполнителей \(list.count), новых релизов \(fresh.count)")
        return fresh.count
    }

    // MARK: Apple Music API

    /// Последний релиз исполнителя: «latest-release» из Apple Music API, иначе самый свежий из альбомов
    static func fetchLatestRelease(artistID: String) async -> KnownRelease? {
        let front = await AppleStorefront.code() ?? "us"
        if let json = await get("/v1/catalog/\(front)/artists/\(artistID)?views=latest-release"),
           let artists = json["data"] as? [[String: Any]],
           let views = artists.first?["views"] as? [String: Any],
           let latest = views["latest-release"] as? [String: Any],
           let items = latest["data"] as? [[String: Any]],
           let release = items.compactMap(parseAlbum).first {
            return release
        }
        guard let json = await get("/v1/catalog/\(front)/artists/\(artistID)/albums?limit=50"),
              let items = json["data"] as? [[String: Any]] else { return nil }
        return items.compactMap(parseAlbum).max { ($0.releaseDate ?? .distantPast) < ($1.releaseDate ?? .distantPast) }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func parseAlbum(_ item: [String: Any]) -> KnownRelease? {
        guard let id = item["id"] as? String,
              let attributes = item["attributes"] as? [String: Any],
              let title = attributes["name"] as? String else { return nil }
        let artwork = attributes["artwork"] as? [String: Any]
        let date = (attributes["releaseDate"] as? String).flatMap { dayFormatter.date(from: String($0.prefix(10))) }
        return KnownRelease(
            id: id,
            title: title,
            artist: attributes["artistName"] as? String ?? "",
            artworkTemplate: artwork?["url"] as? String,
            releaseDate: date,
            isSingle: attributes["isSingle"] as? Bool ?? false
        )
    }

    private static func get(_ path: String) async -> [String: Any]? {
        guard let url = URL(string: "https://api.music.apple.com" + path),
              let response = try? await MusicDataRequest(urlRequest: URLRequest(url: url)).response() else { return nil }
        return try? JSONSerialization.jsonObject(with: response.data) as? [String: Any]
    }

    // MARK: Уведомления

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            print("ArtistFollows: уведомления \(granted ? "разрешены" : "не разрешены")")
        }
    }

    private static func postNotification(artist: FollowedArtist, release: KnownRelease) async {
        let content = UNMutableNotificationContent()
        content.title = "Новый релиз — \(artist.name)"
        content.body = "«\(release.title)» · \(release.isSingle ? "сингл" : "альбом"). Нажмите, чтобы послушать"
        content.sound = .default
        content.userInfo = [
            "albumID": release.id,
            "title": release.title,
            "artist": release.artist,
            "artwork": release.artworkTemplate ?? "",
            "isSingle": release.isSingle,
            "year": release.releaseDate.map { Calendar.current.component(.year, from: $0) } ?? 0
        ]
        // Обложка в уведомлении
        if let url = release.album.artworkURL(size: 400),
           let downloaded = try? await URLSession.shared.data(from: url) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("release-\(release.id).jpg")
            if (try? downloaded.0.write(to: file)) != nil,
               let attachment = try? UNNotificationAttachment(identifier: "cover", url: file) {
                content.attachments = [attachment]
            }
        }
        let request = UNNotificationRequest(identifier: "release-\(release.id)", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }

    // MARK: Фоновая проверка

    /// Вызывается при запуске приложения (до окончания запуска)
    static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshTaskID, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(refresh)
        }
    }

    /// Следующая фоновая проверка — не раньше чем через 4 часа (точное время выбирает iOS)
    static func scheduleBackgroundRefresh() {
        guard !shared.artists.isEmpty else { return }
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = Date().addingTimeInterval(4 * 3600)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            print("ArtistFollows: фоновую проверку запланировать не удалось: \(error.localizedDescription)")
        }
    }

    private static func handle(_ task: BGAppRefreshTask) {
        scheduleBackgroundRefresh()
        let finished = CompletionFlag()
        let work = Task {
            await shared.checkNow(notify: true)
            if finished.mark() { task.setTaskCompleted(success: true) }
        }
        task.expirationHandler = {
            work.cancel()
            if finished.mark() { task.setTaskCompleted(success: false) }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(artists) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }
}

/// Закончить что-то ровно один раз: первый `mark()` возвращает true
final class CompletionFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func mark() -> Bool {
        lock.withLock {
            if done { return false }
            done = true
            return true
        }
    }
}

/// Нажатие на уведомление о релизе открывает его; уведомления видны и при открытом приложении
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let id = info["albumID"] as? String, let title = info["title"] as? String {
            let artwork = (info["artwork"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let year = info["year"] as? Int
            let album = AppleAlbumItem(
                id: id,
                title: title,
                artist: info["artist"] as? String ?? "",
                artworkTemplate: artwork,
                year: (year ?? 0) > 0 ? year : nil,
                isSingle: info["isSingle"] as? Bool ?? false
            )
            DispatchQueue.main.async {
                AppRouter.shared.releaseToOpen = album
            }
        }
        completionHandler()
    }
}
