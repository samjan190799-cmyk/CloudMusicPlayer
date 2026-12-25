import Foundation
import ImageIO
import UIKit

// MARK: - Обложки в памяти

/// На каждую обложку — одна картинка, самая крупная из загруженных: её хватает и строке списка, и плееру
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private final class Entry {
        let image: UIImage
        let side: Int

        init(image: UIImage, side: Int) {
            self.image = image
            self.side = side
        }
    }

    private let cache = NSCache<NSString, Entry>()

    private init() {
        cache.countLimit = 800
        cache.totalCostLimit = 80 * 1024 * 1024
    }

    /// Обложка не мельче `side`
    func get(_ id: String, side: Int) -> UIImage? {
        guard let entry = cache.object(forKey: id as NSString), entry.side >= side else { return nil }
        return entry.image
    }

    /// Какая есть: её показывают сразу, пока грузится нужный размер
    func any(_ id: String) -> UIImage? {
        cache.object(forKey: id as NSString)?.image
    }

    func set(_ id: String, side: Int, image: UIImage) {
        if let known = cache.object(forKey: id as NSString), known.side > side { return }
        let pixels = image.size.width * image.size.height * image.scale * image.scale
        cache.setObject(Entry(image: image, side: side), forKey: id as NSString, cost: Int(pixels * 4))
    }

    /// Освободить память (уход в фон на паузе, нехватка памяти); картинки вернутся с диска
    func removeAll() {
        cache.removeAllObjects()
    }
}

// MARK: - Обложки Apple Music

/// Размер обложки Apple Music — часть ссылки: «…/600x600bb.jpg»
enum AppleCover {
    private static let mark = "{s}x{s}"

    /// Та же ссылка без размера — «…/{s}x{s}bb.jpg». Не Apple Music или не квадрат — nil
    static func template(_ link: String) -> String? {
        parse(link).map { $0.head + mark + $0.tail }
    }

    /// Размер картинки по ссылке
    static func side(_ link: String) -> Int? {
        parse(link)?.side
    }

    static func url(_ template: String, side: Int) -> URL? {
        URL(string: template.replacingOccurrences(of: mark, with: "\(side)x\(side)"))
    }

    private static func parse(_ link: String) -> (head: Substring, side: Int, tail: Substring)? {
        guard link.contains(".mzstatic.com/"), let slash = link.lastIndex(of: "/") else { return nil }
        let name = link[link.index(after: slash)...]
        let width = name.prefix { $0.isASCII && $0.isNumber }
        let rest = name.dropFirst(width.count)
        guard let side = Int(width), rest.first == "x" else { return nil }
        let height = rest.dropFirst().prefix { $0.isASCII && $0.isNumber }
        guard height == width else { return nil }
        return (link[...slash], side, rest.dropFirst(1 + height.count))
    }
}

/// Обложки Apple Music для роликов YouTube: песню выбрали в списке Apple Music — её обложка уже известна,
/// искать песню в каталоге ради неё не нужно
enum KnownCovers {
    private static let lock = NSLock()
    /// id ролика → ссылка на обложку (любого размера)
    private static var links: [String: String] = [:]

    static func remember(_ link: String, for trackID: String) {
        guard link.contains(".mzstatic.com/") else { return }
        lock.withLock { links[trackID] = link }
    }

    /// Все найденные пары — при запуске приложения. Одна запись бывает у сингла и у альбома с разными обложками:
    /// берём всегда одну и ту же, иначе обложка менялась бы от запуска к запуску
    static func remember(_ tracks: Dictionary<String, YouTubeTrack>.Values) {
        lock.withLock {
            for track in tracks where track.thumbnailUrl.contains(".mzstatic.com/") {
                if let known = links[track.id], known <= track.thumbnailUrl { continue }
                links[track.id] = track.thumbnailUrl
            }
        }
    }

    /// Ссылка без размера (см. `AppleCover`)
    static func template(for trackID: String) -> String? {
        guard let link = lock.withLock({ links[trackID] }) else { return nil }
        return AppleCover.template(link)
    }
}

// MARK: - Одна загрузка на всех

/// Одну обложку часто просят сразу несколько мест (песни одного альбома, строка списка и плеер) — загрузка у них общая.
/// Все, кто её ждал, ушли с экрана — она отменяется и не мешает тем, что видны
actor SharedLoads {
    static let covers = SharedLoads()

    private struct Load {
        let number: Int
        let task: Task<UIImage?, Never>
        var waiting: Int
    }

    private var loads: [String: Load] = [:]
    private var count = 0

    func image(_ name: String, load: @escaping @Sendable () async -> UIImage?) async -> UIImage? {
        let current: Load
        if var running = loads[name] {
            running.waiting += 1
            current = running
        } else {
            count += 1
            current = Load(number: count, task: Task.detached(priority: .userInitiated) { await load() }, waiting: 1)
        }
        loads[name] = current
        let image = await withTaskCancellationHandler {
            await current.task.value
        } onCancel: {
            Task { await self.leave(name, number: current.number) }
        }
        if loads[name]?.number == current.number { loads[name] = nil }
        return image
    }

    private func leave(_ name: String, number: Int) {
        guard var load = loads[name], load.number == number else { return }
        load.waiting -= 1
        loads[name] = load.waiting > 0 ? load : nil
        if load.waiting == 0 { load.task.cancel() }
    }
}

// MARK: - Загрузчик обложек

enum ArtworkLoader {
    /// Размер обложки для плеера и экрана блокировки — один на двоих, и загрузка одна.
    /// С запасом под обложку во весь экран: квадрат там растянут по высоте экрана (≈ 2,2 ширины)
    static let playerPixels: CGFloat = 1200

    /// Размеров мало нарочно: строка списка, карточка и страница берут готовую картинку, а не качают каждая свою
    private static let sides = [200, 300, 600, 800, 1200]

    /// Картинки — отдельно от остальной сети: у них свой кэш на диске, его не вытесняют ни звук, ни ответы серверов.
    /// У обычного кэша iOS на диске 10 МБ, и при каждом запуске обложки качались заново
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Covers", isDirectory: true)
        configuration.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024, directory: folder)
        configuration.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: configuration)
    }()

    // MARK: Что уже в памяти

    static func side(for maxPixel: CGFloat) -> Int {
        sides.first { CGFloat($0) >= maxPixel } ?? 1200
    }

    /// Имя обложки в памяти. У одной и той же картинки из разных списков оно одно
    static func coverID(for key: ArtworkKey) -> String {
        let isOfficial = key.artist != nil && AppleMusicCatalog.isActive
        if key.localCoverURL == nil {
            if isOfficial, let template = KnownCovers.template(for: key.id) { return template }
            if key.youTubeID == nil, let link = key.remoteURL?.absoluteString, let template = AppleCover.template(link) {
                return template
            }
        }
        // Обложка из Apple Music и обложка YouTube — разные картинки
        return isOfficial ? key.cacheID + "|am" : key.cacheID
    }

    /// Обложка из памяти, какая есть, — для первого же кадра
    static func inMemory(_ key: ArtworkKey) -> UIImage? {
        ThumbnailCache.shared.any(coverID(for: key))
    }

    /// Обложка из памяти, если она не мельче, чем нужно
    static func ready(_ key: ArtworkKey, maxPixel: CGFloat) -> UIImage? {
        ThumbnailCache.shared.get(coverID(for: key), side: side(for: maxPixel))
    }

    // MARK: Загрузка

    /// Обложка для показа размером `maxPixel` (короткая сторона). `nil` — картинки нет или она не загрузилась
    static func image(for key: ArtworkKey, maxPixel: CGFloat) async -> UIImage? {
        if let ready = ready(key, maxPixel: maxPixel) { return ready }
        let side = side(for: maxPixel)
        return await SharedLoads.covers.image("обложка \(coverID(for: key))@\(side)") {
            await load(key, side: side)
        }
    }

    /// Обложка следующей песни заранее: при переключении она уже на месте
    static func prepare(_ key: ArtworkKey) {
        guard key.hasRemoteOrLocalImage, ready(key, maxPixel: playerPixels) == nil else { return }
        Task.detached(priority: .utility) { _ = await image(for: key, maxPixel: playerPixels) }
    }

    private static func load(_ key: ArtworkKey, side: Int) async -> UIImage? {
        let isOfficial = key.artist != nil && AppleMusicCatalog.isActive
        // Своя картинка (альбом, исполнитель, файл). У скачанной песни обложка Apple Music лежит рядом — в сеть за ней не идём
        if let file = key.localCoverURL, !isOfficial || isAppleCover(file), let image = localImage(at: file, side: side) {
            return keep(image, for: key, side: side)
        }

        // Ролик YouTube: сначала официальная обложка из Apple Music
        var isFinal = true
        if isOfficial, let artist = key.artist {
            var template = KnownCovers.template(for: key.id)
            if template == nil {
                switch await AppleMusicCatalog.shared.cover(title: key.title, artist: artist) {
                case .found(let link):
                    KnownCovers.remember(link, for: key.id)
                    template = AppleCover.template(link)
                case .absent:
                    break
                case .unknown:
                    isFinal = false
                }
            }
            if Task.isCancelled { return nil }
            if let template = template {
                // Есть запасная в файле — долго не ждём
                if let image = await appleImage(template, side: side, isPatient: key.localCoverURL == nil) {
                    return keep(image, for: key, side: side)
                }
                if Task.isCancelled { return nil }
                isFinal = false
            }
        }

        let spare: UIImage?
        if let file = key.localCoverURL {
            spare = localImage(at: file, side: side)
        } else if let videoID = key.youTubeID {
            spare = await youTubeImage(videoID: videoID, side: side)
        } else if let url = key.remoteURL {
            spare = await remoteImage(at: url, side: side)
        } else {
            spare = nil
        }
        // Apple Music сейчас не ответил — показываем что есть, но в следующий раз спросим снова
        return spare.map { keep($0, for: key, side: isFinal ? side : 0) }
    }

    private static func keep(_ image: UIImage, for key: ArtworkKey, side: Int) -> UIImage {
        ThumbnailCache.shared.set(coverID(for: key), side: side, image: image)
        return image
    }

    /// Обложка Apple Music. Песни одного альбома показывают одну картинку — и качаем её один раз
    private static func appleImage(_ template: String, side: Int, isPatient: Bool = true) async -> UIImage? {
        if let ready = ThumbnailCache.shared.get(template, side: side) { return ready }
        guard let url = AppleCover.url(template, side: max(side, 300)) else { return nil }
        return await SharedLoads.covers.image("\(template)@\(side)") {
            guard case .data(let data) = await download(url, timeout: isPatient ? 10 : 4, attempts: isPatient ? 2 : 1),
                  let image = decoded(data, side: side) else { return nil }
            ThumbnailCache.shared.set(template, side: side, image: image)
            return image
        }
    }

    /// Картинка по ссылке (обложки альбомов, исполнителей, станций)
    private static func remoteImage(at url: URL, side: Int) async -> UIImage? {
        // Обложку Apple Music берём того размера, который нужен: строке списка хватает четверти байт
        if let template = AppleCover.template(url.absoluteString), let own = AppleCover.side(url.absoluteString) {
            return await appleImage(template, side: min(side, own))
        }
        guard case .data(let data) = await download(url, timeout: 10, attempts: 2) else { return nil }
        return decoded(data, side: side)
    }

    /// Картинка целиком, без уменьшения (сохранить обложку альбома на устройство)
    static func remoteImage(at url: URL) async -> UIImage? {
        guard case .data(let data) = await download(url, timeout: 10, attempts: 2) else { return nil }
        return UIImage(data: data)
    }

    /// Обложка YouTube. Мелкой хватает hqdefault (десятки килобайт), крупной — maxres, если она у ролика есть
    private static func youTubeImage(videoID: String, side: Int) async -> UIImage? {
        let names = side <= 300 ? ["hqdefault", "mqdefault"] : ["maxresdefault", "hqdefault", "mqdefault", "sddefault"]
        for name in names {
            guard let url = URL(string: "https://img.youtube.com/vi/\(videoID)/\(name).jpg") else { return nil }
            switch await download(url, timeout: 8, attempts: 2) {
            case .data(let data):
                // Вместо недостающего maxres YouTube может отдать заглушку 120×90
                guard let image = UIImage(data: data), image.size.width > 120 else { continue }
                return fitted(trimmingLetterbox(image), side: side)
            case .missing:
                continue
            case .failed:
                return nil
            }
        }
        return nil
    }

    private enum Download {
        case data(Data)
        /// Такой картинки нет — повторять незачем
        case missing
        case failed
    }

    /// Сколько обложек лежит на диске, в байтах (показывает самопроверка)
    static var storedBytes: Int { session.configuration.urlCache?.currentDiskUsage ?? 0 }

    /// Байты картинки: с диска, если её уже качали (обложки не меняются), иначе из сети
    private static func download(_ url: URL, timeout: TimeInterval, attempts: Int) async -> Download {
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: timeout)
        for attempt in 1...attempts {
            if Task.isCancelled { return .failed }
            if let (data, response) = try? await session.data(for: request),
               let status = (response as? HTTPURLResponse)?.statusCode {
                if status == 200 { return .data(data) }
                if (400..<500).contains(status) { return .missing }
            }
            if attempt < attempts { try? await Task.sleep(nanoseconds: 400_000_000) }
        }
        return .failed
    }

    // MARK: Размер и разбор картинки

    /// Обложка, скачанная из Apple Music, — ровный крупный квадрат; у роликов YouTube картинки широкие
    private static func isAppleCover(_ file: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let size = pixelSize(source) else { return false }
        return size.width == size.height && size.width >= 900
    }

    private static func pixelSize(_ source: CGImageSource) -> (width: Double, height: Double)? {
        guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (info[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (info[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        return (width, height)
    }

    private static func localImage(at file: URL, side: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        // Файл уже на месте, трафика он не стоит — плееру отдаём с запасом
        return decoded(source, side: side == 1200 ? 1600 : side).map { trimmingLetterbox($0) }
    }

    private static func decoded(_ data: Data, side: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return UIImage(data: data)
        }
        return decoded(source, side: side) ?? UIImage(data: data)
    }

    /// Картинка нужного размера, сразу разобранная: иначе iOS разбирает её на главном потоке в миг показа, и список дёргается
    private static func decoded(_ source: CGImageSource, side: Int) -> UIImage? {
        var longest = Double(side) * 2
        if let size = pixelSize(source) {
            // Широкую картинку показывают обрезанной до квадрата: нужного размера должна быть короткая сторона
            let scale = min(1, Double(side) / min(size.width, size.height))
            longest = max(size.width, size.height) * scale
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(longest.rounded(.up))
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    /// То же для картинки, у которой обрезали поля
    private static func fitted(_ image: UIImage, side: Int) -> UIImage {
        guard let cgImage = image.cgImage else { return image }
        let scale = min(1, Double(side) / Double(max(min(cgImage.width, cgImage.height), 1)))
        let width = max(1, Int((Double(cgImage.width) * scale).rounded()))
        let height = max(1, Int((Double(cgImage.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage().map { UIImage(cgImage: $0) } ?? image
    }
}

// MARK: - Обложка для экрана блокировки (используется AudioPlayerManager)

enum RemoteCoverUtility {
    /// Та же обложка и тем же путём, что и в плеере
    static func loadCover(for key: ArtworkKey, completion: @escaping (UIImage?) -> Void) {
        Task.detached(priority: .utility) {
            completion(await ArtworkLoader.image(for: key, maxPixel: ArtworkLoader.playerPixels))
        }
    }
}
