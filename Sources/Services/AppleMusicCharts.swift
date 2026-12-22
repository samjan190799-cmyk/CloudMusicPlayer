import Foundation
import MusicKit

/// Регион чарта Apple Music: витрина страны или «Мир»
struct AppleChartRegion: Identifiable, Hashable {
    /// Код витрины Apple Music («am», «ru», «us»…) или «global»
    let code: String

    var id: String { code }

    static let global = AppleChartRegion(code: "global")

    static func country(_ code: String) -> AppleChartRegion {
        AppleChartRegion(code: code.lowercased())
    }

    var isGlobal: Bool { code == "global" }

    /// Витрина Apple Music, из которой берём чарт
    var storefront: String { isGlobal ? "us" : code }

    var title: String {
        if isGlobal { return "🌍 Мир" }
        let upper = code.uppercased()
        let name = Locale(identifier: "ru_RU").localizedString(forRegionCode: upper) ?? upper
        return "\(Self.flag(upper)) \(name)"
    }

    /// 🇦🇲 из «AM»
    private static func flag(_ code: String) -> String {
        guard code.count == 2 else { return "🏳️" }
        var result = ""
        for scalar in code.unicodeScalars {
            guard let indicator = UnicodeScalar(127397 + scalar.value) else { return "🏳️" }
            result.unicodeScalars.append(indicator)
        }
        return result
    }

    /// Популярные регионы после своей страны и «Мира»
    static let popular = ["ru", "us", "am", "kz", "by", "ge", "ua", "gb", "de"].map(AppleChartRegion.country)
}

/// Чарты Apple Music: список песен из каталога, воспроизведение — через YouTube
final class AppleMusicChartsModel: ObservableObject {
    static let shared = AppleMusicChartsModel()

    @Published private(set) var region: AppleChartRegion
    /// Страна пользователя: витрина его Apple ID (или регион телефона, пока она неизвестна)
    @Published private(set) var homeRegion: AppleChartRegion
    @Published private(set) var songs: [AppleChartSong] = []
    @Published private(set) var chartTitle: String = ""
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String? = nil

    private var cache: [AppleChartRegion: (songs: [AppleChartSong], title: String, date: Date)] = [:]
    private var loadTask: Task<Void, Never>? = nil

    /// Выбранный вручную регион (новый ключ: раньше по умолчанию сохранялась Россия)
    private static let regionKey = "appleChartRegionChoice"
    private var homeResolved = false
    private var homeChecked = false
    /// Последняя известная страна витрины Apple ID — чтобы сразу при запуске не брать регион телефона
    private static let storefrontKey = "appleStorefrontCode"
    /// Глобальный «Топ-100: Мир» — запасной id, если список дневных чартов не пришёл
    private static let globalPlaylistID = "pl.d25f5d1181894928af76c85c967f8f31"

    /// Регион, выбранный вручную в настройках («Мой регион»); без него — страна витрины Apple ID
    static let regionOverrideKey = "homeRegionOverride"
    static var regionOverride: String? {
        let code = UserDefaults.standard.string(forKey: regionOverrideKey)
        return (code?.isEmpty ?? true) ? nil : code
    }

    /// Регион выбран вручную (а не определён по Apple ID)
    @Published private(set) var isHomeRegionManual: Bool

    private init() {
        let deviceRegion = Locale.current.region?.identifier.lowercased()
        let stored = UserDefaults.standard.string(forKey: Self.storefrontKey)
        let home = (Self.regionOverride ?? stored ?? deviceRegion).map(AppleChartRegion.country) ?? .global
        isHomeRegionManual = Self.regionOverride != nil
        homeRegion = home
        let saved = UserDefaults.standard.string(forKey: Self.regionKey).map { AppleChartRegion(code: $0) }
        region = saved ?? home
    }

    static var isAuthorized: Bool {
        MusicAuthorization.currentStatus == .authorized
    }

    // MARK: Загрузка чарта

    /// Своя страна первой, затем «Мир» и популярные
    var regions: [AppleChartRegion] {
        var list = [homeRegion, .global] + AppleChartRegion.popular
        if !list.contains(region) { list.insert(region, at: 1) }
        var seen = Set<String>()
        return list.filter { seen.insert($0.code).inserted }
    }

    /// Страна по Apple ID и телефону (не выбранная вручную) — для подписи «Автоматически»
    var detectedRegion: AppleChartRegion {
        let stored = UserDefaults.standard.string(forKey: Self.storefrontKey) ?? Locale.current.region?.identifier.lowercased()
        return stored.map(AppleChartRegion.country) ?? .global
    }

    /// «Мой регион» в настройках: страна для чартов, «Популярного» в радио и подборок «Моей волны».
    /// `nil` — снова определять автоматически
    func setHomeRegionOverride(_ code: String?) {
        if let code = code, !code.isEmpty {
            UserDefaults.standard.set(code.lowercased(), forKey: Self.regionOverrideKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.regionOverrideKey)
        }
        isHomeRegionManual = Self.regionOverride != nil
        let home = Self.regionOverride.map(AppleChartRegion.country) ?? detectedRegion
        homeRegion = home
        // Чарт открывается на выбранной стране
        UserDefaults.standard.removeObject(forKey: Self.regionKey)
        region = home
        songs = []
        errorMessage = nil
        // Радио Apple Music (жанры страны) и «Моя волна» (чарт и подборки) пересчитываются
        RadioPlayer.shared.reloadGenres()
        Task { await WaveCatalog.shared.resetRegion() }
        load()
    }

    func select(_ newRegion: AppleChartRegion) {
        guard newRegion != region || songs.isEmpty else { return }
        region = newRegion
        if newRegion == homeRegion {
            UserDefaults.standard.removeObject(forKey: Self.regionKey)
        } else {
            UserDefaults.standard.set(newRegion.code, forKey: Self.regionKey)
        }
        load()
    }

    func loadIfNeeded() {
        guard Self.isAuthorized else { return }
        if !homeResolved {
            resolveHomeThenLoad()
            return
        }
        if songs.isEmpty && !isLoading {
            load()
        } else if let cached = cache[region], Date().timeIntervalSince(cached.date) > 3600 {
            load(force: true)
        }
    }

    /// Узнать страну витрины, не загружая чарт (главная: «Эфир», «Моя волна»)
    func refreshHomeRegion() {
        guard Self.isAuthorized, !homeChecked, !homeResolved else { return }
        homeChecked = true
        Task { [weak self] in
            guard let code = try? await MusicDataRequest.currentCountryCode, !code.isEmpty else { return }
            await MainActor.run {
                guard let self = self else { return }
                let home = AppleChartRegion.country(code)
                UserDefaults.standard.set(home.code, forKey: Self.storefrontKey)
                // Вручную выбранный регион Apple ID не перебивает
                guard Self.regionOverride == nil, home != self.homeRegion else { return }
                self.homeRegion = home
                if UserDefaults.standard.string(forKey: Self.regionKey) == nil, self.songs.isEmpty {
                    self.region = home
                }
            }
        }
    }

    /// Страна витрины Apple ID — по ней открываем чарт по умолчанию
    private func resolveHomeThenLoad() {
        homeResolved = true
        isLoading = true
        Task { [weak self] in
            let code = try? await MusicDataRequest.currentCountryCode
            await MainActor.run {
                guard let self = self else { return }
                if let code = code, !code.isEmpty {
                    let home = AppleChartRegion.country(code)
                    UserDefaults.standard.set(home.code, forKey: Self.storefrontKey)
                    // Вручную выбранный регион Apple ID не перебивает
                    if Self.regionOverride == nil {
                        self.homeRegion = home
                        if UserDefaults.standard.string(forKey: Self.regionKey) == nil {
                            self.region = home
                        }
                    }
                }
                self.isLoading = false
                self.load()
            }
        }
    }

    func load(force: Bool = false) {
        guard Self.isAuthorized else { return }
        let target = region
        if !force, let cached = cache[target], Date().timeIntervalSince(cached.date) < 3600 {
            songs = cached.songs
            chartTitle = cached.title
            errorMessage = nil
            AppleSongPlayback.shared.prefetch(songs)
            return
        }

        loadTask?.cancel()
        isLoading = true
        errorMessage = nil
        if cache[target] == nil { songs = [] }

        loadTask = Task { [weak self] in
            let result = await Self.fetchChart(for: target)
            await MainActor.run {
                guard let self = self, !Task.isCancelled, self.region == target else { return }
                self.isLoading = false
                if let result = result, !result.songs.isEmpty {
                    self.cache[target] = (result.songs, result.title, Date())
                    self.songs = result.songs
                    self.chartTitle = result.title
                    AppleSongPlayback.shared.prefetch(self.songs)
                } else if self.songs.isEmpty {
                    self.errorMessage = result == nil
                        ? "Apple Music не ответил. Проверьте интернет и попробуйте ещё раз."
                        : "Для региона «\(target.title)» Apple Music не публикует чарт. Выберите другой."
                }
            }
        }
    }

    // MARK: Воспроизведение через YouTube

    /// Играть чарт с песни `index` (звук из YouTube, см. `AppleSongPlayback`)
    func play(at index: Int) {
        AppleSongPlayback.shared.play(songs, at: index)
    }

    func download(_ song: AppleSong) {
        AppleSongPlayback.shared.download(song)
    }

    // MARK: Запросы к Apple Music API

    private static func fetchChart(for region: AppleChartRegion) async -> (songs: [AppleChartSong], title: String)? {
        do {
            if region.isGlobal {
                let playlistID = (try? await globalPlaylistIDFromCharts()) ?? globalPlaylistID
                let songs = try await playlistSongs(id: playlistID, storefront: region.storefront)
                return (songs, "Топ-100: Мир")
            }

            var songs: [AppleChartSong] = []
            var title = "Топ песен"
            var path: String? = "/v1/catalog/\(region.storefront)/charts?types=songs&limit=50"
            // Две страницы по 50 — топ-100
            for _ in 0..<2 {
                guard let current = path, let json = try await get(current),
                      let results = json["results"] as? [String: Any],
                      let charts = results["songs"] as? [[String: Any]],
                      let chart = charts.first else { break }
                if let name = chart["name"] as? String, !name.isEmpty { title = name }
                songs += parseSongs(chart["data"] as? [[String: Any]] ?? [])
                path = chart["next"] as? String
            }
            return (songs, title)
        } catch {
            return nil
        }
    }

    /// id плейлиста «Топ-100: Мир» из списка дневных чартов
    private static func globalPlaylistIDFromCharts() async throws -> String? {
        guard let json = try await get("/v1/catalog/us/charts?types=playlists&with=dailyGlobalTopCharts&limit=50"),
              let results = json["results"] as? [String: Any] else { return nil }
        let groups = (results["dailyGlobalTopCharts"] as? [[String: Any]] ?? []) + (results["playlists"] as? [[String: Any]] ?? [])
        for group in groups {
            for item in group["data"] as? [[String: Any]] ?? [] {
                let attributes = item["attributes"] as? [String: Any]
                let name = (attributes?["name"] as? String ?? "").lowercased()
                if name.contains("global") || name.contains("мир"), let id = item["id"] as? String {
                    return id
                }
            }
        }
        return nil
    }

    private static func playlistSongs(id: String, storefront: String) async throws -> [AppleChartSong] {
        var songs: [AppleChartSong] = []
        var path: String? = "/v1/catalog/\(storefront)/playlists/\(id)/tracks?limit=100"
        for _ in 0..<2 {
            guard let current = path, let json = try await get(current) else { break }
            songs += parseSongs(json["data"] as? [[String: Any]] ?? [])
            path = json["next"] as? String
            if songs.count >= 100 { break }
        }
        return Array(songs.prefix(100))
    }

    private static func get(_ path: String) async throws -> [String: Any]? {
        guard let url = URL(string: "https://api.music.apple.com" + path) else { return nil }
        let response = try await MusicDataRequest(urlRequest: URLRequest(url: url)).response()
        return try JSONSerialization.jsonObject(with: response.data) as? [String: Any]
    }

    private static func parseSongs(_ items: [[String: Any]]) -> [AppleChartSong] {
        items.compactMap { item in
            guard (item["type"] as? String) == "songs",
                  let id = item["id"] as? String,
                  let attributes = item["attributes"] as? [String: Any],
                  let title = attributes["name"] as? String,
                  let artist = attributes["artistName"] as? String else { return nil }
            let artwork = attributes["artwork"] as? [String: Any]
            let millis = attributes["durationInMillis"] as? Int ?? 0
            return AppleChartSong(
                id: id,
                title: title,
                artist: artist,
                album: attributes["albumName"] as? String,
                durationSeconds: millis / 1000,
                artworkTemplate: artwork?["url"] as? String
            )
        }
    }
}
