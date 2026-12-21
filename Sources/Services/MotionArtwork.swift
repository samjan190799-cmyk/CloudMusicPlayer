import Foundation
import AVFoundation
import MediaPlayer
import UIKit

/// Живые обложки: собственная анимация любой обложки + видео-обложки Apple Music, где они есть.
/// В плеере — плавное движение обложки (или видео Apple Music), на экране блокировки iOS 26 — короткий зацикленный ролик.
enum MotionArtwork {
    /// Ключ настройки «Живые обложки»
    static let settingKey = "motionArtwork"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
    }

    /// Название и исполнитель для поиска видео-обложки в Apple Music
    static func query(for track: PlayerTrack) -> (title: String, artist: String)? {
        guard track.sourceName != "Аудиокниги", !LiveRadio.isLive(track) else { return nil }
        let display = track.display
        let artist = display.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !display.title.isEmpty, !artist.isEmpty else { return nil }
        let unknown = ["неизвестный исполнитель", "unknown artist", "unknown"]
        guard !unknown.contains(artist.lowercased()) else { return nil }
        return (display.title, artist)
    }
}

// MARK: - Видео-обложка для экрана плеера

/// Видео-обложка Apple Music для текущего трека (для экрана плеера)
final class MotionArtworkCenter: ObservableObject {
    static let shared = MotionArtworkCenter()

    /// Квадратное видео (HLS) для трека `trackID`
    @Published private(set) var squareVideo: URL? = nil
    /// Вертикальное видео (3:4) — для обложки во весь экран
    @Published private(set) var tallVideo: URL? = nil
    @Published private(set) var trackID: String? = nil

    private init() {}

    /// Вызывается при смене трека (с главного потока)
    func trackChanged(_ track: PlayerTrack) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.trackChanged(track) }
            return
        }
        guard track.id != trackID else { return }
        trackID = track.id
        squareVideo = nil
        tallVideo = nil
        guard MotionArtwork.isEnabled, AppleMusicCatalog.isActive, let query = MotionArtwork.query(for: track) else { return }

        let id = track.id
        Task {
            let motion = await AppleMusicCatalog.shared.motion(title: query.title, artist: query.artist)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.trackID == id else { return }
                self.squareVideo = motion?.square
                self.tallVideo = motion?.tall
            }
        }
    }
}

// MARK: - Экран блокировки (iOS 26)

enum LockScreenMotion {
    /// Добавляет анимированную обложку в Now Playing (iOS 26+). Вызывать с главного потока, когда обложка уже известна.
    static func apply(track: PlayerTrack, cover: UIImage) {
        guard MotionArtwork.isEnabled else { return }
        guard Thread.isMainThread else {
            DispatchQueue.main.async { apply(track: track, cover: cover) }
            return
        }
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            LockScreenMotion26.apply(track: track, cover: cover)
        }
        #endif
    }
}

#if compiler(>=6.2)
@available(iOS 26.0, *)
private enum LockScreenMotion26 {
    static func apply(track: PlayerTrack, cover: UIImage) {
        let supported = MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys
        let query = MotionArtwork.query(for: track)
        let center = MPNowPlayingInfoCenter.default()
        guard center.nowPlayingInfo != nil else { return }

        if supported.contains(MPNowPlayingInfoProperty1x1AnimatedArtwork) {
            let source = MotionVideoSource(trackID: track.id, cover: cover, shape: .square, query: query)
            center.nowPlayingInfo?[MPNowPlayingInfoProperty1x1AnimatedArtwork] = artwork(for: source)
        }
        if supported.contains(MPNowPlayingInfoProperty3x4AnimatedArtwork) {
            let source = MotionVideoSource(trackID: track.id, cover: cover, shape: .tall, query: query)
            center.nowPlayingInfo?[MPNowPlayingInfoProperty3x4AnimatedArtwork] = artwork(for: source)
        }
    }

    private static func artwork(for source: MotionVideoSource) -> MPMediaItemAnimatedArtwork {
        MPMediaItemAnimatedArtwork(
            artworkID: source.artworkID,
            previewImageRequestHandler: { (_: CGSize) async -> UIImage? in
                await source.previewImage()
            },
            videoAssetFileURLRequestHandler: { (_: CGSize) async -> URL? in
                await source.videoURL()
            }
        )
    }
}
#endif

/// Готовые материалы для анимированной обложки: локальный ролик и первый кадр
struct MotionVideoAsset {
    let video: URL
    let preview: UIImage
}

/// Готовит ролик один раз: видео Apple Music (если есть и подходит) или собственная анимация обложки
final class MotionVideoSource: @unchecked Sendable {
    enum Shape: String {
        case square = "1x1"
        case tall = "3x4"

        var size: CGSize {
            switch self {
            case .square: return CGSize(width: 1024, height: 1024)
            case .tall: return CGSize(width: 960, height: 1280)
            }
        }

        var aspect: CGFloat { size.width / size.height }
    }

    let trackID: String
    let cover: UIImage
    let shape: Shape
    let query: (title: String, artist: String)?

    private let lock = NSLock()
    private var appleTask: Task<MotionVideoAsset?, Never>? = nil
    private var ownTask: Task<URL?, Never>? = nil
    private var ownPreviewImage: UIImage? = nil

    init(trackID: String, cover: UIImage, shape: Shape, query: (title: String, artist: String)?) {
        self.trackID = trackID
        self.cover = cover
        self.shape = shape
        self.query = query
    }

    /// Не меняется, пока не меняется трек — система не запрашивает ролик повторно
    var artworkID: String { "cmp1-\(shape.rawValue)-\(trackID)" }

    /// Первый кадр ролика
    func previewImage() async -> UIImage? {
        if let apple = await appleAsset() { return apple.preview }
        return ownPreview()
    }

    /// Локальный файл ролика
    func videoURL() async -> URL? {
        if let apple = await appleAsset() { return apple.video }
        return await ownVideo()
    }

    // MARK: Видео Apple Music

    private func appleAsset() async -> MotionVideoAsset? {
        guard query != nil else { return nil }
        let running: Task<MotionVideoAsset?, Never> = lock.withLock {
            if let existing = appleTask { return existing }
            let task = Task<MotionVideoAsset?, Never>.detached(priority: .utility) { [self] in await self.loadAppleVideo() }
            appleTask = task
            return task
        }
        return await running.value
    }

    private func loadAppleVideo() async -> MotionVideoAsset? {
        let file = MotionFileStore.shared.url(for: artworkID + "-am")
        if FileManager.default.fileExists(atPath: file.path) {
            if let asset = await MotionFileStore.asset(at: file, aspect: shape.aspect) { return asset }
            try? FileManager.default.removeItem(at: file)
        }
        guard let query = query, AppleMusicCatalog.isActive,
              let motion = await AppleMusicCatalog.shared.motion(title: query.title, artist: query.artist),
              let stream = shape == .square ? motion.square : motion.tall else { return nil }

        let maxHeight = Int(shape.size.height * 1.25)
        if await HLSFileDownloader.download(stream, to: file, maxHeight: maxHeight),
           let asset = await MotionFileStore.asset(at: file, aspect: shape.aspect) {
            MotionFileStore.shared.prune()
            return asset
        }
        try? FileManager.default.removeItem(at: file)
        return nil
    }

    // MARK: Своя анимация

    private func ownPreview() -> UIImage? {
        lock.withLock {
            if let cached = ownPreviewImage { return cached }
            guard let image = MotionVideoRenderer.normalized(cover) else { return nil }
            let preview = MotionVideoRenderer.frame(image, size: shape.size, progress: 0)
            ownPreviewImage = preview
            return preview
        }
    }

    private func ownVideo() async -> URL? {
        let cover = cover
        let size = shape.size
        let file = MotionFileStore.shared.url(for: artworkID)
        let running: Task<URL?, Never> = lock.withLock {
            if let existing = ownTask { return existing }
            let task = Task<URL?, Never>.detached(priority: .utility) {
                if FileManager.default.fileExists(atPath: file.path) { return file }
                guard let image = MotionVideoRenderer.normalized(cover),
                      await MotionVideoRenderer.render(image, size: size, to: file) else { return nil }
                MotionFileStore.shared.prune()
                return file
            }
            ownTask = task
            return task
        }
        return await running.value
    }
}

// MARK: - Файлы роликов

final class MotionFileStore: @unchecked Sendable {
    static let shared = MotionFileStore()
    private let folder: URL

    private init() {
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MotionArtwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func url(for id: String) -> URL {
        let safe = String(id.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }.prefix(120))
        return folder.appendingPathComponent(safe).appendingPathExtension("mp4")
    }

    /// Оставляем только последние ролики
    func prune(keep: Int = 40) {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys),
              files.count > keep else { return }
        let sorted = files.sorted { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            let r = (try? rhs.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
            return l > r
        }
        for file in sorted.dropFirst(keep) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Проверяет ролик (воспроизводится, нужные пропорции) и достаёт первый кадр
    static func asset(at url: URL, aspect: CGFloat) async -> MotionVideoAsset? {
        let asset = AVURLAsset(url: url)
        do {
            guard try await asset.load(.isPlayable),
                  let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
            let natural = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let size = natural.applying(transform)
            let width = abs(size.width), height = abs(size.height)
            guard width > 0, height > 0, abs(width / height - aspect) < 0.03 else { return nil }

            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
            let frame = try await generator.image(at: .zero).image
            return MotionVideoAsset(video: url, preview: UIImage(cgImage: frame))
        } catch {
            return nil
        }
    }
}

// MARK: - Своя анимация обложки

/// Медленный «наезд камеры» по обложке; ролик зациклен без шва (движение периодическое)
enum MotionVideoRenderer {
    static let duration: Double = 12
    static let fps: Int32 = 24

    /// Обложка без поворота EXIF и не больше 1400 px
    static func normalized(_ image: UIImage) -> CGImage? {
        let maxSide: CGFloat = 1400
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let scale = min(1, maxSide / max(pixelSize.width, pixelSize.height))
        if image.imageOrientation == .up, scale >= 1, let cg = image.cgImage { return cg }

        let target = CGSize(width: max(1, (pixelSize.width * scale).rounded()), height: max(1, (pixelSize.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }.cgImage
    }

    /// Один кадр анимации; `progress` от 0 до 1 (0 и 1 совпадают)
    static func frame(_ image: CGImage, size: CGSize, progress: Double) -> UIImage? {
        guard let context = makeContext(data: nil, size: size, bytesPerRow: 0) else { return nil }
        draw(image, in: context, size: size, progress: progress)
        return context.makeImage().map { UIImage(cgImage: $0) }
    }

    static func render(_ image: CGImage, size: CGSize, to url: URL) async -> Bool {
        let temp = url.deletingPathExtension().appendingPathExtension("tmp.mp4")
        try? FileManager.default.removeItem(at: temp)

        guard let writer = try? AVAssetWriter(outputURL: temp, fileType: .mp4) else { return false }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 3_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
        )
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)

        let frameCount = Int(duration * Double(fps))
        for index in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            guard let pool = adaptor.pixelBufferPool else {
                writer.cancelWriting()
                return false
            }
            var buffer: CVPixelBuffer? = nil
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let pixelBuffer = buffer else {
                writer.cancelWriting()
                return false
            }

            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let context = makeContext(
                data: CVPixelBufferGetBaseAddress(pixelBuffer),
                size: size,
                bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer)
            ) {
                draw(image, in: context, size: size, progress: Double(index) / Double(frameCount))
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

            if !adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps)) {
                writer.cancelWriting()
                return false
            }
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: temp)
            return false
        }
        try? FileManager.default.removeItem(at: url)
        do {
            try FileManager.default.moveItem(at: temp, to: url)
            return true
        } catch {
            return false
        }
    }

    private static func makeContext(data: UnsafeMutableRawPointer?, size: CGSize, bytesPerRow: Int) -> CGContext? {
        let context = CGContext(
            data: data,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        context?.interpolationQuality = .high
        return context
    }

    /// Обложка заполняет кадр, медленно приближается и плывёт; при progress 0 и 1 кадр одинаковый
    private static func draw(_ image: CGImage, in context: CGContext, size: CGSize, progress: Double) {
        let angle = progress * 2 * Double.pi
        let zoom = CGFloat(1.09 - 0.04 * cos(angle))
        let imageWidth = CGFloat(image.width), imageHeight = CGFloat(image.height)
        let fill = max(size.width / imageWidth, size.height / imageHeight) * zoom
        let width = imageWidth * fill, height = imageHeight * fill
        let slackX = (width - size.width) / 2
        let slackY = (height - size.height) / 2
        let dx = slackX * 0.6 * CGFloat(sin(angle))
        let dy = slackY * 0.5 * CGFloat(sin(angle * 2))

        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        context.draw(image, in: CGRect(x: (size.width - width) / 2 + dx, y: (size.height - height) / 2 + dy, width: width, height: height))
    }
}

// MARK: - Загрузка HLS-ролика Apple Music в файл

/// Экран блокировки принимает только локальные файлы: склеиваем фрагменты fMP4 из HLS в один .mp4
enum HLSFileDownloader {
    private static let maxBytes = 60 * 1024 * 1024

    static func download(_ playlist: URL, to destination: URL, maxHeight: Int) async -> Bool {
        do {
            var mediaURL = playlist
            var media = try await text(at: playlist)
            if media.contains("#EXT-X-STREAM-INF") {
                guard let variant = pickVariant(media, base: playlist, maxHeight: maxHeight) else { return false }
                mediaURL = variant
                media = try await text(at: variant)
            }

            let lines = media.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            // Зашифрованные ролики не трогаем
            if lines.contains(where: { $0.hasPrefix("#EXT-X-KEY") && !$0.contains("METHOD=NONE") }) { return false }
            // Только fMP4 (с init-сегментом); MPEG-TS после склейки не проиграется как файл
            guard let mapLine = lines.first(where: { $0.hasPrefix("#EXT-X-MAP") }),
                  let mapURI = quoted("URI", in: mapLine),
                  let mapURL = URL(string: mapURI, relativeTo: mediaURL)?.absoluteURL else { return false }
            let segments = lines
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }
                .compactMap { URL(string: $0, relativeTo: mediaURL)?.absoluteURL }
            guard !segments.isEmpty else { return false }

            var parts = [mapURL] + segments
            if media.contains("BYTERANGE") {
                // Всё лежит в одном файле по диапазонам — качаем его целиком
                guard Set(parts.map { $0.absoluteString }).count == 1 else { return false }
                parts = [mapURL]
            }

            let temp = destination.deletingPathExtension().appendingPathExtension("part")
            try? FileManager.default.removeItem(at: temp)
            FileManager.default.createFile(atPath: temp.path, contents: nil)
            let handle = try FileHandle(forWritingTo: temp)
            var total = 0
            do {
                for part in parts {
                    let (data, response) = try await URLSession.shared.data(from: part)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        throw URLError(.badServerResponse)
                    }
                    total += data.count
                    if total > maxBytes { throw URLError(.dataLengthExceedsMaximum) }
                    try handle.write(contentsOf: data)
                }
                try handle.close()
            } catch {
                try? handle.close()
                try? FileManager.default.removeItem(at: temp)
                return false
            }

            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temp, to: destination)
            return true
        } catch {
            return false
        }
    }

    private static func text(at url: URL) async throws -> String {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard let text = String(data: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        return text
    }

    /// Вариант потока с высотой не больше `maxHeight` (самый чёткий из подходящих), без Dolby Vision
    private static func pickVariant(_ master: String, base: URL, maxHeight: Int) -> URL? {
        struct Variant { let url: URL; let height: Int; let bandwidth: Int }
        var variants: [Variant] = []
        let lines = master.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                let codecs = quoted("CODECS", in: line) ?? ""
                let height = resolutionHeight(in: line)
                let bandwidth = Int(plain("BANDWIDTH", in: line) ?? "") ?? 0
                var next = index + 1
                while next < lines.count, lines[next].isEmpty || lines[next].hasPrefix("#") { next += 1 }
                if next < lines.count, !codecs.contains("dvh1"), !codecs.contains("dvhe"),
                   let url = URL(string: lines[next], relativeTo: base)?.absoluteURL {
                    variants.append(Variant(url: url, height: height, bandwidth: bandwidth))
                }
                index = next
            }
            index += 1
        }
        let fitting = variants.filter { $0.height > 0 && $0.height <= maxHeight }
        if let best = fitting.max(by: { ($0.height, -$0.bandwidth) < ($1.height, -$1.bandwidth) }) {
            return best.url
        }
        return variants.min(by: { $0.bandwidth < $1.bandwidth })?.url
    }

    private static func quoted(_ name: String, in line: String) -> String? {
        guard let start = line.range(of: name + "=\"") else { return nil }
        let rest = line[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    private static func plain(_ name: String, in line: String) -> String? {
        let pattern = name + "="
        var searchRange = line.startIndex..<line.endIndex
        while let range = line.range(of: pattern, range: searchRange) {
            // Не путаем BANDWIDTH с AVERAGE-BANDWIDTH
            let isWholeName = range.lowerBound == line.startIndex
                || line[line.index(before: range.lowerBound)] == ","
                || line[line.index(before: range.lowerBound)] == ":"
            if isWholeName {
                let rest = line[range.upperBound...]
                return String(rest.prefix { $0 != "," })
            }
            searchRange = range.upperBound..<line.endIndex
        }
        return nil
    }

    private static func resolutionHeight(in line: String) -> Int {
        guard let value = plain("RESOLUTION", in: line) else { return 0 }
        let parts = value.split(separator: "x")
        guard parts.count == 2 else { return 0 }
        return Int(parts[1]) ?? 0
    }
}
