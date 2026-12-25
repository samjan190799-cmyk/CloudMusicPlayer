import SwiftUI
import UIKit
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

    /// (верх, низ, «солнце», второе «солнце») — пастель средней яркости, белый текст читается
    private static let palettes: [(Color, Color, Color, Color)] = [
        // сирень
        (Color(red: 0.62, green: 0.58, blue: 0.86), Color(red: 0.42, green: 0.38, blue: 0.70), Color(red: 0.98, green: 0.78, blue: 0.86), Color(red: 0.70, green: 0.84, blue: 0.98)),
        // море
        (Color(red: 0.46, green: 0.74, blue: 0.80), Color(red: 0.26, green: 0.50, blue: 0.62), Color(red: 0.86, green: 0.97, blue: 0.90), Color(red: 0.62, green: 0.74, blue: 0.98)),
        // мята
        (Color(red: 0.52, green: 0.80, blue: 0.70), Color(red: 0.28, green: 0.56, blue: 0.50), Color(red: 0.97, green: 0.95, blue: 0.74), Color(red: 0.70, green: 0.92, blue: 0.84)),
        // персик
        (Color(red: 0.96, green: 0.70, blue: 0.60), Color(red: 0.80, green: 0.46, blue: 0.46), Color(red: 1.00, green: 0.90, blue: 0.70), Color(red: 0.98, green: 0.66, blue: 0.74)),
        // пудра
        (Color(red: 0.92, green: 0.64, blue: 0.76), Color(red: 0.68, green: 0.40, blue: 0.60), Color(red: 1.00, green: 0.86, blue: 0.86), Color(red: 0.78, green: 0.70, blue: 0.98)),
        // песок
        (Color(red: 0.88, green: 0.76, blue: 0.58), Color(red: 0.66, green: 0.52, blue: 0.40), Color(red: 1.00, green: 0.94, blue: 0.76), Color(red: 0.96, green: 0.74, blue: 0.62)),
        // небо
        (Color(red: 0.58, green: 0.72, blue: 0.94), Color(red: 0.34, green: 0.48, blue: 0.80), Color(red: 0.90, green: 0.94, blue: 1.00), Color(red: 0.96, green: 0.78, blue: 0.88)),
        // олива
        (Color(red: 0.70, green: 0.78, blue: 0.56), Color(red: 0.46, green: 0.56, blue: 0.36), Color(red: 0.98, green: 0.94, blue: 0.70), Color(red: 0.66, green: 0.86, blue: 0.70))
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
        return (current.top, current.bottom)
    }

    static func baseUIColor(for seed: String) -> UIColor {
        UIColor(Self.style(for: seed).top)
    }
}

/// Обложка-постер для трека без картинки: мягкие «солнца» на приглушённом фоне и название
struct GeneratedCover: View {
    let seed: String
    let title: String
    var symbol: String? = nil
    /// Название на крупной обложке (в плеере во весь экран — без него: название и так ниже)
    var showsTitle: Bool = true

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
                        .foregroundColor(.white.opacity(0.92))
                        .shadow(color: Color.black.opacity(0.15), radius: 3, x: 0, y: 1)
                } else if side >= 96 && showsTitle {
                    // Крупная обложка — как постер: название в нижнем углу
                    VStack(alignment: .leading, spacing: 0) {
                        Spacer(minLength: 0)
                        Text(cleanTitle)
                            .font(.system(size: max(side * 0.105, 11), weight: .bold))
                            .foregroundColor(.white.opacity(0.96))
                            .shadow(color: Color.black.opacity(0.18), radius: 4, x: 0, y: 1)
                            .lineLimit(3)
                            .minimumScaleFactor(0.7)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(side * 0.09)
                    .frame(width: width, height: height, alignment: .bottomLeading)
                } else {
                    Text(initial)
                        .font(.system(size: side * 0.38, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.94))
                        .shadow(color: Color.black.opacity(0.15), radius: 3, x: 0, y: 1)
                        .minimumScaleFactor(0.5)
                }
            }
            .frame(width: width, height: height)
            .clipped()
        }
    }

    /// Название на обложке без картинки: из имени файла «Исполнитель - Название» — только песня
    private var cleanTitle: String {
        var trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for separator in [" - ", " — ", " – "] {
            guard let range = trimmed.range(of: separator) else { continue }
            let song = trimmed[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if !song.isEmpty { trimmed = song }
            break
        }
        return trimmed.isEmpty ? "Без названия" : trimmed
    }

    private var initial: String {
        let letter = cleanTitle
            .first(where: { $0.isLetter || $0.isNumber })
        return letter.map { String($0).uppercased() } ?? "♪"
    }
}

// MARK: - Палитра обложки

/// Палитра, взятая из обложки: у каждого трека и альбома свой экран.
/// Цвета пастельные — подбираются к обложке, а не копируют её яркость.
struct ArtworkPalette: Equatable {
    /// Почти белый (в тёмной теме — глубокий) оттенок обложки — фон страницы
    let wash: Color
    /// Пастель (в тёмной теме — приглушённый тон) — пятна фона, подложки карточек
    let soft: Color
    /// Насыщенная пастель — верх фона плеера
    let tint: Color
    /// Глубокий тон — низ фона плеера
    let deep: Color
    /// Акцент: кнопки, индикаторы (на нём читается белый текст)
    let accent: Color
    /// Светлая пастель в тон обложки — круглая кнопка воспроизведения и включённые кнопки в плеере
    /// (раньше — противоположный по кругу цвет: на розовой обложке кнопки были салатовыми)
    let contrast: Color
    /// Цвет текста в тон обложки: тёмный днём, светлый ночью
    let ink: Color
    /// Исходный цвет — по нему палитры сравниваются (цвета с вариантами для тем напрямую не сравнить)
    let signature: String

    static func == (lhs: ArtworkPalette, rhs: ArtworkPalette) -> Bool {
        lhs.signature == rhs.signature
    }

    static let neutral = ArtworkPalette.from(UIColor(red: 0.55, green: 0.56, blue: 0.70, alpha: 1))

    static func from(_ color: UIColor) -> ArtworkPalette {
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)

        func ui(_ h: CGFloat, _ s: CGFloat, _ b: CGFloat) -> UIColor {
            var wrapped = h.truncatingRemainder(dividingBy: 1)
            if wrapped < 0 { wrapped += 1 }
            return UIColor(hue: wrapped, saturation: min(max(s, 0), 1), brightness: min(max(b, 0), 1), alpha: 1)
        }
        func both(_ light: UIColor, _ dark: UIColor) -> Color {
            adaptiveColor(light: light, dark: dark)
        }
        let signature = String(format: "%.3f-%.3f-%.3f", Double(hue), Double(sat), Double(bri))

        // Почти серая обложка — спокойная сиренево-серая палитра с тёплым контрастом
        if sat < 0.1 {
            let h: CGFloat = 0.68
            return ArtworkPalette(
                wash: both(ui(h, 0.03, 0.97), ui(h, 0.12, 0.08)),
                soft: both(ui(h, 0.08, 0.9), ui(h, 0.14, 0.18)),
                // Плеер ночью темнее, чем днём
                tint: both(ui(h, 0.1, 0.62), ui(h, 0.1, 0.38)),
                deep: both(ui(h, 0.14, 0.34), ui(h, 0.14, 0.14)),
                accent: both(ui(h, 0.18, 0.42), ui(h, 0.16, 0.7)),
                contrast: Color(ui(h, 0.06, 0.97)),
                ink: both(ui(h, 0.12, 0.24), ui(h, 0.06, 0.9)),
                signature: signature
            )
        }
        return ArtworkPalette(
            wash: both(ui(hue, min(sat, 0.5) * 0.28, 0.97), ui(hue, min(sat, 0.5) * 0.55, 0.085)),
            soft: both(ui(hue, min(sat, 0.6) * 0.55, 0.93), ui(hue, min(sat, 0.6) * 0.6, 0.2)),
            // Плеер и страницы альбомов ночью — заметно темнее (раньше были как днём)
            tint: both(ui(hue, min(max(sat * 0.75, 0.26), 0.48), 0.7), ui(hue, min(max(sat * 0.75, 0.26), 0.48), 0.42)),
            deep: both(ui(hue, min(max(sat * 0.8, 0.3), 0.55), 0.4), ui(hue, min(max(sat * 0.8, 0.3), 0.55), 0.17)),
            accent: both(ui(hue, min(max(sat, 0.45), 0.66), 0.56), ui(hue, min(max(sat, 0.4), 0.6), 0.7)),
            contrast: Color(ui(hue, min(max(sat * 0.4, 0.14), 0.3), 0.97)),
            ink: both(ui(hue, min(max(sat, 0.3), 0.5), 0.26), ui(hue, 0.16, 0.92)),
            signature: signature
        )
    }

    /// Палитра сгенерированной обложки (для треков без картинки)
    static func fallback(seed: String) -> ArtworkPalette {
        from(GeneratedArtwork.baseUIColor(for: seed))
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
    /// Исполнитель для поиска официальной обложки в Apple Music (у YouTube-треков; `title` — очищенное название)
    var artist: String? = nil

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
        // Песня Apple Music, звук которой ещё ищется, — обложка из Apple Music
        if AppleSongPlayback.isPlaceholder(id) {
            return ArtworkKey(id: id, title: title, localCoverURL: nil, youTubeID: nil,
                              remoteURL: AppleSongPlayback.shared.placeholderArtworkURL(id))
        }
        if LiveRadio.isLive(self) {
            return ArtworkKey(id: id, title: title, localCoverURL: nil, youTubeID: nil, remoteURL: LiveRadio.shared.faviconURL(for: id))
        }
        let fromYouTube = isYouTubeSource(sourceName)
        return ArtworkKey(
            id: id,
            title: fromYouTube ? display.title : title,
            localCoverURL: localCoverURL,
            youTubeID: localCoverURL == nil && fromYouTube ? id : nil,
            artist: fromYouTube && sourceName != "Аудиокниги" ? display.artist : nil
        )
    }
}

extension PlaylistTrack {
    var artworkKey: ArtworkKey {
        if LiveRadio.isLive(self) {
            return ArtworkKey(id: id, title: title, localCoverURL: nil, youTubeID: nil, remoteURL: LiveRadio.shared.faviconURL(for: id))
        }
        let fromYouTube = isYouTubeSource(sourceName)
        return ArtworkKey(
            id: id,
            title: fromYouTube ? display.title : title,
            localCoverURL: localCoverURL,
            youTubeID: localCoverURL == nil && fromYouTube ? id : nil,
            artist: fromYouTube && sourceName != "Аудиокниги" ? display.artist : nil
        )
    }
}

extension LocalTrack {
    var artworkKey: ArtworkKey {
        let fromYouTube = source == .youtube
        return ArtworkKey(
            id: id,
            title: fromYouTube ? display.title : title,
            localCoverURL: localCoverURL,
            youTubeID: localCoverURL == nil && fromYouTube ? id : nil,
            artist: fromYouTube ? display.artist : nil
        )
    }
}

extension YouTubeTrack {
    var artworkKey: ArtworkKey {
        ArtworkKey(id: id, title: display.title, localCoverURL: nil, youTubeID: id, artist: display.artist)
    }
}

// MARK: - Чёрные поля

extension ArtworkLoader {
    /// Убирает чёрные полосы по краям (превью YouTube: 16:9 внутри 4:3, квадратная обложка внутри 16:9).
    /// Режет только почти чёрные, однородные и симметричные поля — обычную тёмную обложку не трогает.
    static func trimmingLetterbox(_ image: UIImage) -> UIImage {
        guard let cgImage = image.cgImage else { return image }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 32, height > 32 else { return image }

        let sampleWidth = 96
        let sampleHeight = max(24, Int((Double(height) * Double(sampleWidth) / Double(width)).rounded()))
        var pixels = [UInt8](repeating: 0, count: sampleWidth * sampleHeight * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: sampleWidth,
                height: sampleHeight,
                bitsPerComponent: 8,
                bytesPerRow: sampleWidth * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .low
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleWidth, height: sampleHeight))
            return true
        }
        guard drawn else { return image }

        func isDark(_ x: Int, _ y: Int) -> Bool {
            let index = (y * sampleWidth + x) * 4
            return max(pixels[index], max(pixels[index + 1], pixels[index + 2])) < 24
        }
        func rowIsBar(_ y: Int, from x0: Int, to x1: Int) -> Bool {
            var dark = 0
            for x in x0..<x1 where isDark(x, y) { dark += 1 }
            return Double(dark) >= Double(x1 - x0) * 0.97
        }
        func columnIsBar(_ x: Int, from y0: Int, to y1: Int) -> Bool {
            var dark = 0
            for y in y0..<y1 where isDark(x, y) { dark += 1 }
            return Double(dark) >= Double(y1 - y0) * 0.97
        }

        var top = 0
        while top < sampleHeight / 2 && rowIsBar(top, from: 0, to: sampleWidth) { top += 1 }
        var bottom = 0
        while bottom < sampleHeight / 2 && rowIsBar(sampleHeight - 1 - bottom, from: 0, to: sampleWidth) { bottom += 1 }
        // Полосы letterbox симметричны; несимметричная тёмная область — часть рисунка
        if abs(top - bottom) > 2 || min(top, bottom) < 2 {
            top = 0
            bottom = 0
        }

        let rowStart = top
        let rowEnd = sampleHeight - bottom
        guard rowEnd - rowStart > sampleHeight / 3 else { return image }

        var left = 0
        while left < sampleWidth / 2 && columnIsBar(left, from: rowStart, to: rowEnd) { left += 1 }
        var right = 0
        while right < sampleWidth / 2 && columnIsBar(sampleWidth - 1 - right, from: rowStart, to: rowEnd) { right += 1 }
        if abs(left - right) > 2 || min(left, right) < 2 {
            left = 0
            right = 0
        }

        guard top + bottom + left + right > 0 else { return image }
        guard sampleWidth - left - right > sampleWidth / 3 else { return image }

        // Отступ в один шаг внутрь, чтобы не осталось тёмной каймы
        let scaleX = Double(width) / Double(sampleWidth)
        let scaleY = Double(height) / Double(sampleHeight)
        let insetLeft = left > 0 ? left + 1 : 0
        let insetRight = right > 0 ? right + 1 : 0
        let insetTop = top > 0 ? top + 1 : 0
        let insetBottom = bottom > 0 ? bottom + 1 : 0
        let cropRect = CGRect(
            x: Double(insetLeft) * scaleX,
            y: Double(insetTop) * scaleY,
            width: Double(sampleWidth - insetLeft - insetRight) * scaleX,
            height: Double(sampleHeight - insetTop - insetBottom) * scaleY
        ).integral
        guard cropRect.width > 16, cropRect.height > 16,
              let cropped = cgImage.cropping(to: cropRect) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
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

    /// Обложка уже в памяти — видна с первого кадра, без заглушки; нужный размер подтянется следом
    private var shownImage: UIImage? {
        loadedID == artwork.cacheID ? image : ArtworkLoader.inMemory(artwork)
    }

    var body: some View {
        // Color.clear задаёт размер квадрата, а картинка лежит поверх и обрезается по нему:
        // иначе scaledToFill() раздувает размер вью, и широкие превью вылезают за рамку
        Color.clear
            .overlay(
                Group {
                    if let image = shownImage {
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
                .strokeBorder(Palette.stroke, lineWidth: 0.5)
        )
        .task(id: artwork.cacheID) {
            guard artwork.hasRemoteOrLocalImage else {
                image = nil
                loadedID = nil
                return
            }
            let preview = ArtworkLoader.inMemory(artwork)
            let started = Date()
            let loaded = await ArtworkLoader.image(for: artwork, maxPixel: maxPixel) ?? preview
            guard !Task.isCancelled else { return }
            // Проявляем только то, чего пришлось ждать: картинка из памяти и с диска просто на месте
            let waited = preview == nil && Date().timeIntervalSince(started) > 0.1
            withAnimation(waited ? .easeOut(duration: 0.2) : nil) {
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

/// Края обложки — чтобы «продолжить» её за пределы квадрата её же цветом (обложка во весь экран, без размытия)
struct CoverEdges: Equatable {
    /// Средний цвет верхнего и нижнего края
    let top: Color
    let bottom: Color
    /// Край почти однотонный (фон, небо, бумага) — продолжение цветом незаметно, переход можно сделать коротким
    let topUniform: Bool
    let bottomUniform: Bool
    /// Верх светлый — под белыми часами и кнопками нужна лёгкая тень
    let topIsLight: Bool

    /// Обложка 32×32: средний цвет двух верхних и двух нижних строк и насколько они ровные
    static func from(_ image: UIImage) -> CoverEdges? {
        guard let cgImage = image.cgImage else { return nil }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        // Строки буфера идут сверху вниз
        func strip(_ rows: [Int]) -> (red: Double, green: Double, blue: Double, spread: Double) {
            var samples: [(Double, Double, Double)] = []
            for row in rows {
                for column in 0..<side {
                    let offset = (row * side + column) * 4
                    samples.append((Double(pixels[offset]) / 255, Double(pixels[offset + 1]) / 255, Double(pixels[offset + 2]) / 255))
                }
            }
            let count = Double(samples.count)
            let red = samples.reduce(0) { $0 + $1.0 } / count
            let green = samples.reduce(0) { $0 + $1.1 } / count
            let blue = samples.reduce(0) { $0 + $1.2 } / count
            let spread = samples.reduce(0) { $0 + (abs($1.0 - red) + abs($1.1 - green) + abs($1.2 - blue)) / 3 } / count
            return (red, green, blue, spread)
        }
        let top = strip([0, 1])
        let bottom = strip([side - 2, side - 1])
        let topLuma = 0.299 * top.red + 0.587 * top.green + 0.114 * top.blue
        return CoverEdges(
            top: Color(red: top.red, green: top.green, blue: top.blue),
            bottom: Color(red: bottom.red, green: bottom.green, blue: bottom.blue),
            topUniform: top.spread < 0.06,
            bottomUniform: bottom.spread < 0.06,
            topIsLight: topLuma > 0.6
        )
    }
}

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
    /// Края обложки (для продолжения её цветом во весь экран); nil — обложки нет
    @Published private(set) var edges: CoverEdges? = nil
    @Published private(set) var trackID: String? = nil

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
            edges = nil
            trackID = nil
            return
        }

        let key = track.artworkKey
        trackID = track.id

        // Обложка уже в памяти — показываем сразу, без мигания заглушки.
        // Есть только мелкая, из списка, — пока она, а крупная сменит её, как загрузится
        let ready = ArtworkLoader.ready(key, maxPixel: ArtworkLoader.playerPixels)
        if let cached = ready ?? ArtworkLoader.inMemory(key) {
            image = cached
            let uiColor = ArtworkColor.dominant(from: cached, cacheKey: key.cacheID)
            let cachedPalette = ArtworkColor.palette(from: cached, cacheKey: key.cacheID)
            let cachedEdges = CoverEdges.from(cached)
            withAnimation(.easeInOut(duration: 0.5)) {
                color = Color(uiColor)
                palette = cachedPalette
                edges = cachedEdges
            }
            if ready != nil { return }
        } else {
            let fallbackColor = Color(ArtworkColor.fallback(for: key.id))
            let fallbackPalette = ArtworkPalette.fallback(seed: key.id)
            image = nil
            withAnimation(.easeInOut(duration: 0.5)) {
                color = fallbackColor
                palette = fallbackPalette
                edges = nil
            }
        }

        guard key.hasRemoteOrLocalImage else { return }

        loadTask = Task { [weak self] in
            let loaded = await ArtworkLoader.image(for: key, maxPixel: ArtworkLoader.playerPixels)
            guard !Task.isCancelled, let loaded = loaded else { return }
            let uiColor = ArtworkColor.dominant(from: loaded, cacheKey: key.cacheID)
            let loadedPalette = ArtworkColor.palette(from: loaded, cacheKey: key.cacheID)
            let loadedEdges = CoverEdges.from(loaded)
            await MainActor.run {
                guard let self = self, self.trackID == track.id else { return }
                self.image = loaded
                withAnimation(.easeInOut(duration: 0.6)) {
                    self.color = Color(uiColor)
                    self.palette = loadedPalette
                    self.edges = loadedEdges
                }
            }
        }
    }
}

/// Обложка текущего трека (с уже загруженным изображением из NowPlayingArtwork)
struct NowPlayingArtworkView: View {
    let track: PlayerTrack
    var cornerRadius: CGFloat
    /// Подпись на сгенерированной обложке (трек без картинки)
    var showsTitle: Bool = true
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
                        GeneratedCover(seed: track.artworkKey.id, title: track.title, showsTitle: showsTitle)
                    }
                }
            )
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
