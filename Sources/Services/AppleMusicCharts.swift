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

    private struct Chart: Codable {
        let songs: [AppleChartSong]
        let title: String
        let date: Date

        /// Чарт обновляется раз в сутки — чаще раза в час не спрашиваем
        var isFresh: Bool { Date().timeIntervalSince(date) < 3600 }
    }

    /// Чарты по коду региона. Копии лежат на телефоне: при запуске чарт на месте сразу, а свежий приходит следом
    private var charts: [String: Chart] = [:]
    private var loadTask: Task<Void, Never>? = nil
    /// Чарт уже открывали
    private var isOpen = false
    /// Для песен на экране звук уже ищется заранее
    private var isPrepared = false

    /// Выбранный вручную регион (новый ключ: раньше по умолчанию сохранялась Россия)
    private static let regionKey = "appleChartRegionChoice"
    private var homeChecked = false
    /// Последняя известная страна витрины Apple ID — чтобы сразу при запуске не брать регион телефона
    private static let storefrontKey = AppleStorefront.key
    /// Глобальный «Топ-100: Мир»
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
        let last = knownChart(for: region)
        songs = last?.songs ?? []
        chartTitle = last?.title ?? ""
    }

    private static func fileURL(_ region: AppleChartRegion) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AppleChart-\(region.code).json")
    }

    /// Последний чарт региона — из памяти или с телефона
    private func knownChart(for region: AppleChartRegion) -> Chart? {
        if let chart = charts[region.code] { return chart }
        guard let data = try? Data(contentsOf: Self.fileURL(region)),
              let chart = try? JSONDecoder().decode(Chart.self, from: data) else { return nil }
        charts[region.code] = chart
        return chart
    }

    private func keep(_ chart: Chart, for region: AppleChartRegion) {
        charts[region.code] = chart
        DispatchQueue.global(qos: .utility).async {
            try? JSONEncoder().encode(chart).write(to: Self.fileURL(region), options: .atomic)
        }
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
        // Самый первый запуск: чью страну показывать, ещё не известно — чарт подождёт ответа. Дальше он её не ждёт
        let isHomeKnown = Self.regionOverride != nil || UserDefaults.standard.string(forKey: Self.storefrontKey) != nil
        if !isHomeKnown, songs.isEmpty {
            guard !isLoading else { return }
            isLoading = true
            Task { @MainActor [weak self] in
                await self?.findHome()
                self?.isLoading = false
                self?.load()
            }
            return
        }
        refreshHomeRegion()
        if !isLoading { load() }
    }

    /// Узнать страну витрины, не загружая чарт (главная: «Эфир», «Моя волна»)
    func refreshHomeRegion() {
        guard Self.isAuthorized, !homeChecked else { return }
        homeChecked = true
        Task { [weak self] in await self?.findHome() }
    }

    /// Страна витрины Apple ID — по ней открываем чарт по умолчанию
    @MainActor private func findHome() async {
        guard let code = await AppleStorefront.current() else {
            homeChecked = false
            return
        }
        let home = AppleChartRegion.country(code)
        // Вручную выбранный регион Apple ID не перебивает
        guard Self.regionOverride == nil, home != homeRegion else { return }
        homeRegion = home
        guard UserDefaults.standard.string(forKey: Self.regionKey) == nil, region != home else { return }
        region = home
        // Чарт уже открыт на прежней стране — переключаем и его
        if isOpen { load() } else { songs = [] }
    }

    /// Прошлый чарт показываем сразу; если ему больше часа — следом приходит свежий
    func load(force: Bool = false) {
        guard Self.isAuthorized else { return }
        isOpen = true
        let target = region
        loadTask?.cancel()
        errorMessage = nil
        if let known = knownChart(for: target) {
            show(known)
            if known.isFresh, !force {
                isLoading = false
                return
            }
        } else {
            songs = []
        }

        isLoading = true
        loadTask = Task { [weak self] in
            let result = await Self.fetchChart(for: target) { half in
                await MainActor.run {
                    // Показать больше нечего — первые полсотни уже на экране, остальные допишутся
                    guard let self = self, !Task.isCancelled, self.region == target, self.songs.isEmpty else { return }
                    self.show(half)
                }
            }
            await MainActor.run {
                guard let self = self, !Task.isCancelled, self.region == target else { return }
                self.isLoading = false
                if let result = result, !result.songs.isEmpty {
                    self.keep(result, for: target)
                    self.show(result)
                } else if self.songs.isEmpty {
                    self.errorMessage = result == nil
                        ? "Apple Music не ответил. Проверьте интернет и попробуйте ещё раз."
                        : "Для региона «\(target.title)» Apple Music не публикует чарт. Выберите другой."
                }
            }
        }
    }

    /// Чарт — на экран, а звук для верхних песен ищем заранее
    private func show(_ chart: Chart) {
        let isSameTop = isPrepared && songs.prefix(8) == chart.songs.prefix(8)
        if songs != chart.songs { songs = chart.songs }
        if chartTitle != chart.title { chartTitle = chart.title }
        guard !isSameTop else { return }
        isPrepared = true
        AppleSongPlayback.shared.prefetch(songs)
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

    /// `onFirst` получает первую половину чарта, не дожидаясь второй. nil — Apple Music не ответил
    private static func fetchChart(for region: AppleChartRegion, onFirst: (Chart) async -> Void) async -> Chart? {
        if region.isGlobal {
            // id этого плейлиста не меняется годами: спрашиваем сразу по нему, а ищем его, только если он не открылся
            var songs = (try? await playlistSongs(id: globalPlaylistID, storefront: region.storefront)) ?? []
            if songs.isEmpty {
                guard let playlistID = try? await globalPlaylistIDFromCharts(),
                      let found = try? await playlistSongs(id: playlistID, storefront: region.storefront) else { return nil }
                songs = found
            }
            return Chart(songs: songs, title: "Топ-100: Мир", date: Date())
        }

        // Две страницы по 50 — топ-100
        guard let half = try? await chartPage("/v1/catalog/\(region.storefront)/charts?types=songs&limit=50") else { return nil }
        guard let path = half.next, !half.songs.isEmpty else {
            return Chart(songs: half.songs, title: half.title, date: Date())
        }
        await onFirst(Chart(songs: half.songs, title: half.title, date: Date()))
        guard let rest = try? await chartPage(path) else {
            // Вторая половина не пришла — остаётся первая, а в следующий раз спросим снова
            return Chart(songs: half.songs, title: half.title, date: .distantPast)
        }
        return Chart(songs: half.songs + rest.songs, title: half.title, date: Date())
    }

    private static func chartPage(_ path: String) async throws -> (songs: [AppleChartSong], title: String, next: String?) {
        let results = try await get(path)?["results"] as? [String: Any]
        let chart = (results?["songs"] as? [[String: Any]])?.first
        let name = chart?["name"] as? String ?? ""
        return (parseSongs(chart?["data"] as? [[String: Any]] ?? []), name.isEmpty ? "Топ песен" : name, chart?["next"] as? String)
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
