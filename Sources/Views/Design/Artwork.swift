import SwiftUI
import UIKit
import ImageIO
import Combine

// MARK: - Стабильный хеш (String.hashValue меняется между запусками)

enum StableHash {
    static func value(_ string: String) -> UInt64 {
        var hash: UInt64 = 5381
        for scalar in string.unicodeScalars {
            hash = (hash &* 33) &+ UInt64(scalar.value)
        }
        return hash
    }
}

// MARK: - Сгенерированные обложки

/// Приглушённые «постерные» палитры для треков без обложки.
/// Каждый трек получает свою, стабильную между запусками.
enum GeneratedArtwork {
    struct Style {
        let top: Color
        let bottom: Color
        let orb: Color
        let orb2: Color
        /// Положение «солнц» (доли стороны)
        let orbPosition: CGPoint
        let orb2Position: CGPoint
    }

    private static let palettes: [(Color, Color, Color, Color)] = [
        // сумерки
        (Color(red: 0.34, green: 0.22, blue: 0.38), Color(red: 0.10, green: 0.08, blue: 0.16), Color(red: 0.93, green: 0.56, blue: 0.47), Color(red: 0.55, green: 0.42, blue: 0.84)),
        // океан
        (Color(red: 0.13, green: 0.28, blue: 0.37), Color(red: 0.04, green: 0.09, blue: 0.14), Color(red: 0.43, green: 0.78, blue: 0.82), Color(red: 0.30, green: 0.46, blue: 0.86)),
        // лес
        (Color(red: 0.17, green: 0.30, blue: 0.25), Color(red: 0.05, green: 0.10, blue: 0.08), Color(red: 0.76, green: 0.84, blue: 0.50), Color(red: 0.33, green: 0.68, blue: 0.56)),
        // угли
        (Color(red: 0.39, green: 0.19, blue: 0.15), Color(red: 0.12, green: 0.05, blue: 0.05), Color(red: 0.98, green: 0.64, blue: 0.40), Color(red: 0.82, green: 0.34, blue: 0.38)),
        // слива
        (Color(red: 0.30, green: 0.16, blue: 0.30), Color(red: 0.09, green: 0.05, blue: 0.10), Color(red: 0.88, green: 0.53, blue: 0.75), Color(red: 0.52, green: 0.38, blue: 0.84)),
        // песок
        (Color(red: 0.40, green: 0.33, blue: 0.24), Color(red: 0.13, green: 0.10, blue: 0.08), Color(red: 0.96, green: 0.80, blue: 0.57), Color(red: 0.80, green: 0.56, blue: 0.42)),
        // сталь
        (Color(red: 0.22, green: 0.26, blue: 0.34), Color(red: 0.07, green: 0.08, blue: 0.11), Color(red: 0.66, green: 0.76, blue: 0.94), Color(red: 0.88, green: 0.70, blue: 0.80)),
        // мох
        (Color(red: 0.26, green: 0.30, blue: 0.19), Color(red: 0.08, green: 0.09, blue: 0.05), Color(red: 0.90, green: 0.85, blue: 0.52), Color(red: 0.52, green: 0.74, blue: 0.46))
    ]

    static func style(for seed: String) -> Style {
        let hash = StableHash.value(seed)
        let palette = palettes[Int(hash % UInt64(palettes.count))]
        // Положение «солнц» тоже зависит от трека — обложки не повторяются
        let a = CGFloat((hash >> 8) % 100) / 100
        let b = CGFloat((hash >> 16) % 100) / 100
        let c = CGFloat((hash >> 24) % 100) / 100
        let d = CGFloat((hash >> 32) % 100) / 100
        return Style(
            top: palette.0,
            bottom: palette.1,
            orb: palette.2,
            orb2: palette.3,
            orbPosition: CGPoint(x: 0.2 + a * 0.6, y: 0.15 + b * 0.35),
            orb2Position: CGPoint(x: 0.15 + c * 0.7, y: 0.6 + d * 0.3)
        )
    }

    /// Пара цветов (светлый, тёмный) — для свечения и подложек
    static func colors(for seed: String) -> (Color, Color) {
        let current = Self.style(for: seed)
        return (current.orb, current.bottom)
    }

    static func baseUIColor(for seed: String) -> UIColor {
        UIColor(Self.style(for: seed).orb)
    }
}

/// Обложка-постер для трека без картинки: мягкие «солнца» на приглушённом фоне и название
struct GeneratedCover: View {
    let seed: String
    let title: String
    var symbol: String? = nil

    var body: some View {
        let style = GeneratedArtwork.style(for: seed)
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let side = min(width, height)

            ZStack {
                LinearGradient(colors: [style.top, style.bottom], startPoint: .top, endPoint: .bottom)

                Circle()
                    .fill(RadialGradient(colors: [style.orb.opacity(0.85), style.orb.opacity(0)], center: .center, startRadius: 0, endRadius: side * 0.55))
                    .frame(width: side * 1.1, height: side * 1.1)
                    .position(x: width * style.orbPosition.x, y: height * style.orbPosition.y)

                Circle()
                    .fill(RadialGradient(colors: [style.orb2.opacity(0.6), style.orb2.opacity(0)], center: .center, startRadius: 0, endRadius: side * 0.5))
                    .frame(width: side, height: side)
                    .position(x: width * style.orb2Position.x, y: height * style.orb2Position.y)

                if let symbol = symbol {
                    Image(systemName: symbol)
                        .font(.system(size: side * 0.32, weight: .semibold))
                        .foregroundColor(.white.opacity(0.88))
                } else if side >= 96 {
                    // Крупная обложка — как постер: название в нижнем углу
                    VStack(alignment: .leading, spacing: 0) {
                        Spacer(minLength: 0)
                        Text(cleanTitle)
                            .font(.system(size: max(side * 0.105, 11), weight: .bold))
                            .foregroundColor(.white.opacity(0.94))
                            .lineLimit(3)
                            .minimumScaleFactor(0.7)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(side * 0.09)
                    .frame(width: width, height: height, alignment: .bottomLeading)
                } else {
                    Text(initial)
                        .font(.system(size: side * 0.38, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.88))
                        .minimumScaleFactor(0.5)
                }
            }
            .frame(width: width, height: height)
            .clipped()
        }
    }

    private var cleanTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Без названия" : trimmed
    }

    private var initial: String {
        let letter = title.trimmingCharacters(in: .whitespacesAndNewlines)
            .first(where: { $0.isLetter || $0.isNumber })
        return letter.map { String($0).uppercased() } ?? "♪"
    }
}

// MARK: - Палитра обложки

/// Приглушённая палитра, взятая из обложки: у каждого трека и альбома свой «конверт».
/// Цвета намеренно спокойные — подбираются к обложке, а не копируют её яркость.
struct ArtworkPalette: Equatable {
    /// Глубокий тон — фон страницы и карточки
    let base: Color
    /// Мягкое свечение
    let glow: Color
    /// Светлый пастельный акцент — кнопки, индикаторы (на нём читается тёмный текст)
    let accent: Color
    /// Светлый тонированный цвет для второстепенного текста
    let ink: Color

    static let neutral = ArtworkPalette(
        base: Color(white: 0.16),
        glow: Color(white: 0.40),
        accent: Color(white: 0.86),
        ink: Color(white: 0.80)
    )

    static func from(_ color: UIColor) -> ArtworkPalette {
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)

        // Почти серая обложка — спокойная тёплая серая палитра
        if sat < 0.1 {
            return ArtworkPalette(
                base: Color(UIColor(hue: hue, saturation: sat, brightness: 0.22, alpha: 1)),
                glow: Color(UIColor(hue: hue, saturation: sat, brightness: 0.42, alpha: 1)),
                accent: Color(UIColor(hue: hue, saturation: min(sat, 0.06), brightness: 0.88, alpha: 1)),
                ink: Color(UIColor(hue: hue, saturation: min(sat, 0.05), brightness: 0.82, alpha: 1))
            )
        }
        return ArtworkPalette(
            base: Color(UIColor(hue: hue, saturation: min(sat, 0.5) * 0.85, brightness: 0.27, alpha: 1)),
            glow: Color(UIColor(hue: hue, saturation: min(sat, 0.55), brightness: 0.56, alpha: 1)),
            accent: Color(UIColor(hue: hue, saturation: min(max(sat * 0.6, 0.26), 0.48), brightness: 0.9, alpha: 1)),
            ink: Color(UIColor(hue: hue, saturation: 0.14, brightness: 0.9, alpha: 1))
        )
    }

    /// Палитра сгенерированной обложки (для треков без картинки)
    static func fallback(seed: String) -> ArtworkPalette {
        from(GeneratedArtwork.baseUIColor(for: seed))
    }
}

// MARK: - Кеш изображений

final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 400
        cache.totalCostLimit = 80 * 1024 * 1024
    }

    func get(_ key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func set(_ key: String, image: UIImage) {
        let pixels = image.size.width * image.size.height * image.scale * image.scale
        cache.setObject(image, forKey: key as NSString, cost: Int(pixels * 4))
    }
}

// MARK: - Ключ обложки

/// Описывает, откуда брать обложку трека
struct ArtworkKey: Hashable {
    let id: String
    let title: String
    let localCoverURL: URL?
    let youTubeID: String?
    /// Любая картинка из сети (обложки альбомов, исполнителей, плейлистов YouTube Music)
    var remoteURL: URL? = nil

    var cacheID: String {
        if let url = localCoverURL { return "file:" + url.path }
        if let ytID = youTubeID { return "yt:" + ytID }
        if let url = remoteURL { return "url:" + url.absoluteString }
        return "none:" + id
    }

    var hasRemoteOrLocalImage: Bool {
        localCoverURL != nil || youTubeID != nil || remoteURL != nil
    }
}

private func isYouTubeSource(_ sourceName: String) -> Bool {
    sourceName.contains("YouTube") || sourceName == "Аудиокниги"
}

extension PlayerTrack {
    var artworkKey: ArtworkKey {
        ArtworkKey(
            id: id,
            title: title,
            localCoverURL: localCoverURL,
            youTubeID: localCoverURL == nil && isYouTubeSource(sourceName) ? id : nil
        )
    }
}

extension PlaylistTrack {
    var artworkKey: ArtworkKey {
        ArtworkKey(
            id: id,
            title: title,
            localCoverURL: localCoverURL,
            youTubeID: localCoverURL == nil && isYouTubeSource(sourceName) ? id : nil
        )
    }
}

extension LocalTrack {
    var artworkKey: ArtworkKey {
        ArtworkKey(
            id: id,
            title: title,
            localCoverURL: localCoverURL,
            youTubeID: localCoverURL == nil && source == .youtube ? id : nil
        )
    }
}

extension YouTubeTrack {
    var artworkKey: ArtworkKey {
        ArtworkKey(id: id, title: title, localCoverURL: nil, youTubeID: id)
    }
}

// MARK: - Загрузчик обложек

enum ArtworkLoader {
    private static let youTubeQualities = ["maxresdefault", "hqdefault", "mqdefault", "sddefault"]

    static func cacheKey(for key: ArtworkKey, maxPixel: CGFloat) -> String {
        key.cacheID + "@\(Int(maxPixel))"
    }

    /// Загружает изображение для ключа. `maxPixel` ограничивает размер локальных файлов.
    static func image(for key: ArtworkKey, maxPixel: CGFloat) async -> UIImage? {
        let storageKey = cacheKey(for: key, maxPixel: maxPixel)
        if let cached = ThumbnailCache.shared.get(storageKey) {
            return cached
        }

        var result: UIImage? = nil
        if let url = key.localCoverURL {
            result = downsampledImage(at: url, maxPixel: maxPixel)
        } else if let ytID = key.youTubeID {
            result = await youTubeImage(videoID: ytID)
        } else if let url = key.remoteURL {
            result = await remoteImage(at: url)
        }

        if let image = result {
            ThumbnailCache.shared.set(storageKey, image: image)
        }
        return result
    }

    /// Быстрое уменьшение локальной картинки через ImageIO без декодирования полного размера
    static func downsampledImage(at url: URL, maxPixel: CGFloat) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixel, 64)
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// Картинка по произвольной ссылке (с одной повторной попыткой)
    static func remoteImage(at url: URL) async -> UIImage? {
        for attempt in 0..<2 {
            if Task.isCancelled { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = 10
            if let result = try? await URLSession.shared.data(for: request),
               let http = result.1 as? HTTPURLResponse,
               http.statusCode == 200,
               let image = UIImage(data: result.0) {
                return image
            }
            if attempt == 0 {
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
        return nil
    }

    /// Обложка YouTube с цепочкой качеств maxres → hq → mq → sd
    static func youTubeImage(videoID: String) async -> UIImage? {
        if let cached = ThumbnailCache.shared.get(videoID) {
            return cached
        }
        for quality in youTubeQualities {
            if Task.isCancelled { return nil }
            guard let url = URL(string: "https://img.youtube.com/vi/\(videoID)/\(quality).jpg") else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            guard let result = try? await URLSession.shared.data(for: request),
                  let http = result.1 as? HTTPURLResponse,
                  http.statusCode == 200,
                  let image = UIImage(data: result.0) else {
                continue
            }
            // YouTube отдаёт заглушку 120×90, если maxres нет
            if quality == "maxresdefault" && image.size.width <= 120 {
                continue
            }
            ThumbnailCache.shared.set(videoID, image: image)
            return image
        }
        return nil
    }
}

// MARK: - Обложка для Lock Screen (используется AudioPlayerManager)

enum RemoteCoverUtility {
    static func loadCover(for videoId: String, completion: @escaping (UIImage?) -> Void) {
        if let cached = ThumbnailCache.shared.get(videoId) {
            completion(cached)
            return
        }
        Task.detached(priority: .utility) {
            let image = await ArtworkLoader.youTubeImage(videoID: videoId)
            completion(image)
        }
    }
}

// MARK: - Вью обложки

struct ArtworkView: View {
    let artwork: ArtworkKey
    var cornerRadius: CGFloat = Metrics.artworkRadius
    /// Сколько пикселей нужно загрузить (для списков достаточно ~200)
    var maxPixel: CGFloat = 220
    var symbol: String? = nil
    /// Вызывается, когда картинка загружена (например, чтобы взять её палитру)
    var onImage: ((UIImage) -> Void)? = nil

    @State private var image: UIImage? = nil
    @State private var loadedID: String? = nil

    var body: some View {
        // Color.clear задаёт размер квадрата, а картинка лежит поверх и обрезается по нему:
        // иначе scaledToFill() раздувает размер вью, и широкие превью вылезают за рамку
        Color.clear
            .overlay(
                Group {
                    if let image = image, loadedID == artwork.cacheID {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .transition(.opacity)
                    } else {
                        GeneratedCover(seed: artwork.id, title: artwork.title, symbol: symbol)
                    }
                }
            )
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
        )
        .task(id: artwork.cacheID) {
            guard artwork.hasRemoteOrLocalImage else {
                image = nil
                loadedID = nil
                return
            }
            let loaded = await ArtworkLoader.image(for: artwork, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                image = loaded
                loadedID = artwork.cacheID
            }
            if let loaded = loaded {
                onImage?(loaded)
            }
        }
    }
}

// MARK: - Цвет из обложки

enum ArtworkColor {
    private static let cache = NSCache<NSString, UIColor>()
    private static let rawCache = NSCache<NSString, UIColor>()

    /// Приглушённая палитра обложки (кешируется по ключу)
    static func palette(from image: UIImage, cacheKey: String) -> ArtworkPalette {
        if let cached = rawCache.object(forKey: cacheKey as NSString) {
            return ArtworkPalette.from(cached)
        }
        let raw = rawDominant(from: image) ?? UIColor(white: 0.4, alpha: 1)
        rawCache.setObject(raw, forKey: cacheKey as NSString)
        return ArtworkPalette.from(raw)
    }

    /// Палитра, если обложка уже разбиралась (без загрузки картинки)
    static func cachedPalette(for cacheKey: String) -> ArtworkPalette? {
        rawCache.object(forKey: cacheKey as NSString).map { ArtworkPalette.from($0) }
    }

    /// Палитра для ключа: из кеша, либо для обложек без картинки — сразу сгенерированная
    static func initialPalette(for key: ArtworkKey) -> ArtworkPalette? {
        if let cached = cachedPalette(for: key.cacheID) { return cached }
        return key.hasRemoteOrLocalImage ? nil : ArtworkPalette.fallback(seed: key.id)
    }

    /// Доминирующий «сочный» цвет изображения, подогнанный под тёмный фон
    static func dominant(from image: UIImage, cacheKey: String) -> UIColor {
        if let cached = cache.object(forKey: cacheKey as NSString) {
            return cached
        }
        let color = adjusted(rawDominant(from: image) ?? UIColor(white: 0.4, alpha: 1))
        cache.setObject(color, forKey: cacheKey as NSString)
        return color
    }

    /// Цвет для трека без обложки (из сгенерированного градиента)
    static func fallback(for seed: String) -> UIColor {
        adjusted(GeneratedArtwork.baseUIColor(for: seed))
    }

    private static func rawDominant(from image: UIImage) -> UIColor? {
        guard let cgImage = image.cgImage else { return nil }
        let side = 24
        let bytesPerRow = side * 4
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, weightSum: CGFloat = 0
        var plainRed: CGFloat = 0, plainGreen: CGFloat = 0, plainBlue: CGFloat = 0
        let count = side * side
        for index in 0..<count {
            let offset = index * 4
            let r = CGFloat(pixels[offset]) / 255
            let g = CGFloat(pixels[offset + 1]) / 255
            let b = CGFloat(pixels[offset + 2]) / 255
            plainRed += r
            plainGreen += g
            plainBlue += b

            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let saturation = maxC > 0 ? (maxC - minC) / maxC : 0
            // Предпочитаем насыщенные и не слишком тёмные пиксели
            let weight = saturation * saturation * maxC + 0.002
            red += r * weight
            green += g * weight
            blue += b * weight
            weightSum += weight
        }
        guard weightSum > 0 else { return nil }
        let vivid = UIColor(red: red / weightSum, green: green / weightSum, blue: blue / weightSum, alpha: 1)

        // Если картинка почти монохромная — берём средний цвет
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
        vivid.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)
        if sat < 0.12 {
            let n = CGFloat(count)
            return UIColor(red: plainRed / n, green: plainGreen / n, blue: plainBlue / n, alpha: 1)
        }
        return vivid
    }

    /// Ограничивает яркость и насыщенность, чтобы цвет красиво лежал на тёмном фоне
    private static func adjusted(_ color: UIColor) -> UIColor {
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)
        // Спокойнее, чем сама обложка: цвет должен подходить к ней, а не слепить
        let newSaturation = sat < 0.12 ? sat : min(max(sat, 0.32), 0.6)
        let newBrightness = min(max(bri, 0.4), 0.64)
        return UIColor(hue: hue, saturation: newSaturation, brightness: newBrightness, alpha: 1)
    }
}

// MARK: - Обложка и цвет текущего трека

/// Загружает обложку текущего трека в хорошем качестве и вычисляет его цвет.
/// Используется мини-плеером, полноэкранным плеером и главной.
final class NowPlayingArtwork: ObservableObject {
    static let shared = NowPlayingArtwork()

    @Published private(set) var image: UIImage? = nil
    @Published private(set) var color: Color = Color(white: 0.35)
    /// Палитра обложки текущего трека (фон плеера, «история трека»)
    @Published private(set) var palette: ArtworkPalette = .neutral
    @Published private(set) var trackID: String? = nil

    /// Размер обложки для плеера в пикселях
    private static let playerPixels: CGFloat = 1000

    private var cancellable: AnyCancellable?
    private var loadTask: Task<Void, Never>?

    private init() {
        cancellable = AudioPlayerManager.shared.$currentTrack
            .removeDuplicates { $0?.id == $1?.id }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] track in
                self?.load(track)
            }
    }

    private func load(_ track: PlayerTrack?) {
        loadTask?.cancel()
        guard let track = track else {
            image = nil
            trackID = nil
            return
        }

        let key = track.artworkKey
        trackID = track.id

        // Обложка уже в кеше — показываем сразу, без мигания заглушки
        if let cached = ThumbnailCache.shared.get(ArtworkLoader.cacheKey(for: key, maxPixel: Self.playerPixels)) {
            image = cached
            let uiColor = ArtworkColor.dominant(from: cached, cacheKey: key.cacheID)
            let cachedPalette = ArtworkColor.palette(from: cached, cacheKey: key.cacheID)
            withAnimation(.easeInOut(duration: 0.5)) {
                color = Color(uiColor)
                palette = cachedPalette
            }
            return
        }

        let fallbackColor = Color(ArtworkColor.fallback(for: key.id))
        let fallbackPalette = ArtworkPalette.fallback(seed: key.id)
        image = nil
        withAnimation(.easeInOut(duration: 0.5)) {
            color = fallbackColor
            palette = fallbackPalette
        }

        guard key.hasRemoteOrLocalImage else { return }

        loadTask = Task { [weak self] in
            let loaded = await ArtworkLoader.image(for: key, maxPixel: Self.playerPixels)
            guard !Task.isCancelled, let loaded = loaded else { return }
            let uiColor = ArtworkColor.dominant(from: loaded, cacheKey: key.cacheID)
            let loadedPalette = ArtworkColor.palette(from: loaded, cacheKey: key.cacheID)
            await MainActor.run {
                guard let self = self, self.trackID == track.id else { return }
                self.image = loaded
                withAnimation(.easeInOut(duration: 0.6)) {
                    self.color = Color(uiColor)
                    self.palette = loadedPalette
                }
            }
        }
    }
}

/// Обложка текущего трека (с уже загруженным изображением из NowPlayingArtwork)
struct NowPlayingArtworkView: View {
    let track: PlayerTrack
    var cornerRadius: CGFloat
    @ObservedObject private var artwork = NowPlayingArtwork.shared

    var body: some View {
        // См. ArtworkView: размер задаёт Color.clear, картинка обрезается по нему
        Color.clear
            .overlay(
                Group {
                    if let image = artwork.image, artwork.trackID == track.id {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        GeneratedCover(seed: track.artworkKey.id, title: track.title)
                    }
                }
            )
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
