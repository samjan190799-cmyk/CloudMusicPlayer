import SwiftUI
import UIKit
import ImageIO

// MARK: - Кеш уменьшенных локальных обложек

/// Читает обложки с диска сразу в нужном размере (ImageIO), чтобы длинные списки не раздували память
final class LocalCoverCache {
    static let shared = LocalCoverCache()

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 400
    }

    func cachedImage(for url: URL, maxPixel: CGFloat) -> UIImage? {
        cache.object(forKey: key(url, maxPixel))
    }

    func image(for url: URL, maxPixel: CGFloat) -> UIImage? {
        let cacheKey = key(url, maxPixel)
        if let cached = cache.object(forKey: cacheKey) { return cached }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }

        let image = UIImage(cgImage: cgImage)
        cache.setObject(image, forKey: cacheKey)
        return image
    }

    private func key(_ url: URL, _ maxPixel: CGFloat) -> NSString {
        "\(url.path)#\(Int(maxPixel))" as NSString
    }
}

// MARK: - Обложка трека для списков

/// Универсальная миниатюра: локальная обложка → обложка YouTube → аккуратная монохромная заглушка.
/// Для текущего трека затемняется и показывает мини-эквалайзер (играет) или паузу.
struct TrackThumbnail: View {
    let trackId: String
    let sourceName: String
    var localCoverURL: URL? = nil
    var size: CGFloat = 54
    var cornerRadius: CGFloat = 14
    var isCurrent: Bool = false
    var isPlaying: Bool = false

    private var isYouTube: Bool {
        sourceName.contains("YouTube") || sourceName == "Аудиокниги"
    }

    var body: some View {
        ZStack {
            cover

            if isCurrent {
                Color.black.opacity(0.5)

                if isPlaying {
                    NowPlayingBars(isAnimating: true)
                } else {
                    Image(systemName: "pause.fill")
                        .font(.system(size: size * 0.3, weight: .bold))
                        .foregroundColor(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.white.opacity(isCurrent ? 0.35 : 0.12), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.35), radius: 6, x: 0, y: 3)
    }

    @ViewBuilder
    private var cover: some View {
        if let url = localCoverURL {
            LocalCoverImage(url: url, size: size, placeholder: placeholder)
        } else if isYouTube {
            RemoteCoverLoader(
                trackId: trackId,
                sourceName: "YouTube",
                width: size,
                height: size,
                cornerRadius: cornerRadius
            )
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color(white: 0.20), Color(white: 0.07)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: size * 0.34, weight: .semibold))
                .foregroundColor(.white.opacity(0.35))
        }
    }
}

private struct LocalCoverImage<Placeholder: View>: View {
    let url: URL
    let size: CGFloat
    let placeholder: Placeholder

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipped()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .task(id: url) {
            let maxPixel = size * UIScreen.main.scale
            if let cached = LocalCoverCache.shared.cachedImage(for: url, maxPixel: maxPixel) {
                image = cached
                return
            }
            let loaded = await Task.detached(priority: .utility) {
                LocalCoverCache.shared.image(for: url, maxPixel: maxPixel)
            }.value
            image = loaded
        }
    }
}
