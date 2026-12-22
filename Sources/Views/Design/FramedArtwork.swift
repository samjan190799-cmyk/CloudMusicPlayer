import SwiftUI
import UIKit

/// Оформление обложек: у каждой песни — свой цвет и своя рамка
enum ArtworkStyle {
    /// Рамка-паспарту вокруг обложки в карточках
    static let framesKey = "artworkFrames"
    /// Свечение цветом обложки вместо серой тени
    static let glowKey = "artworkGlow"
}

/// Обложка как «произведение»: рамка с паспарту в тон обложки и свечение из самой обложки.
/// Свечение — размытая копия картинки под ней: у красной обложки красный отблеск, у пёстрой — пёстрый,
/// поэтому у каждой песни он свой. Паспарту окрашено в пастельный тон обложки (`ArtworkPalette.soft`).
/// Рамку и свечение можно выключить в Настройки → Обложки.
/// `mat: 0` — без рамки (маленькие обложки в списках: только свечение).
/// Содержимое `overlay` (градиент, номер, кнопка ▶) лежит внутри рамки, поверх самой обложки.
struct FramedArtwork<Overlay: View>: View {
    let artwork: ArtworkKey
    var cornerRadius: CGFloat
    var maxPixel: CGFloat
    var symbol: String?
    /// Ширина паспарту; 0 — без рамки
    var mat: CGFloat
    var glowRadius: CGFloat
    /// Яркость свечения: в длинных списках — тише, в карточках — сильнее
    var glowOpacity: Double
    /// Рамка всегда (в «Галерее» она и есть суть), даже если в настройках рамки выключены
    var alwaysFramed: Bool
    /// Палитра обложки готова (для окраски соседних элементов)
    var onPalette: ((ArtworkPalette) -> Void)?
    private let overlayContent: Overlay

    @AppStorage(ArtworkStyle.framesKey) private var frames = true
    @AppStorage(ArtworkStyle.glowKey) private var glow = true
    @State private var palette: ArtworkPalette? = nil
    /// Загруженная обложка — из неё рисуется свечение
    @State private var glowImage: UIImage? = nil

    init(
        artwork: ArtworkKey,
        cornerRadius: CGFloat = Metrics.artworkRadius,
        maxPixel: CGFloat = 400,
        symbol: String? = nil,
        mat: CGFloat = 6,
        glowRadius: CGFloat = 12,
        glowOpacity: Double = 0.85,
        alwaysFramed: Bool = false,
        onPalette: ((ArtworkPalette) -> Void)? = nil,
        @ViewBuilder overlay: () -> Overlay
    ) {
        self.artwork = artwork
        self.cornerRadius = cornerRadius
        self.maxPixel = maxPixel
        self.symbol = symbol
        self.mat = mat
        self.glowRadius = glowRadius
        self.glowOpacity = glowOpacity
        self.alwaysFramed = alwaysFramed
        self.onPalette = onPalette
        self.overlayContent = overlay()
    }

    private var shownPalette: ArtworkPalette? {
        palette ?? ArtworkColor.initialPalette(for: artwork)
    }

    var body: some View {
        let shown = shownPalette
        let tint: Color? = shown?.accent
        let matWidth: CGFloat = (frames || alwaysFramed) ? mat : 0
        let innerRadius: CGFloat = matWidth > 0 ? max(cornerRadius - matWidth * 0.6, 3) : cornerRadius

        ZStack {
            if matWidth > 0 {
                // Паспарту в тон обложки: у каждой работы своя подложка
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(shown?.soft ?? Palette.backgroundRaised)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(tint.map { $0.opacity(0.5) } ?? Palette.stroke, lineWidth: 1)
            }
            ArtworkView(artwork: artwork, cornerRadius: innerRadius, maxPixel: maxPixel, symbol: symbol) { image in
                if glowImage !== image {
                    withAnimation(.easeOut(duration: 0.35)) { glowImage = image }
                }
                let loaded = ArtworkColor.palette(from: image, cacheKey: artwork.cacheID)
                if loaded != palette {
                    withAnimation(.easeOut(duration: 0.35)) { palette = loaded }
                    onPalette?(loaded)
                }
            }
            .overlay(overlayContent)
            .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
            .padding(matWidth)
        }
        .background(glowLayer(tint: tint))
        // Лёгкая серая тень — для объёма; цвет даёт свечение под обложкой
        .shadow(color: Palette.shadow, radius: glow ? 4 : glowRadius * 0.6, x: 0, y: glow ? 2 : glowRadius * 0.35)
    }

    /// Свечение: размытая копия обложки чуть ниже неё (пока картинки нет — её цвет)
    @ViewBuilder
    private func glowLayer(tint: Color?) -> some View {
        if glow {
            if let image = glowImage {
                Color.clear
                    .overlay(
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    )
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .scaleEffect(0.92)
                    .offset(y: glowRadius * 0.7)
                    .blur(radius: glowRadius * 1.3)
                    .opacity(glowOpacity)
                    .accessibilityHidden(true)
            } else if let tint = tint {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(tint)
                    .scaleEffect(0.9)
                    .offset(y: glowRadius * 0.7)
                    .blur(radius: glowRadius * 1.2)
                    .opacity(glowOpacity * 0.6)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension FramedArtwork where Overlay == EmptyView {
    init(
        artwork: ArtworkKey,
        cornerRadius: CGFloat = Metrics.artworkRadius,
        maxPixel: CGFloat = 400,
        symbol: String? = nil,
        mat: CGFloat = 6,
        glowRadius: CGFloat = 12,
        glowOpacity: Double = 0.85,
        alwaysFramed: Bool = false,
        onPalette: ((ArtworkPalette) -> Void)? = nil
    ) {
        self.init(
            artwork: artwork,
            cornerRadius: cornerRadius,
            maxPixel: maxPixel,
            symbol: symbol,
            mat: mat,
            glowRadius: glowRadius,
            glowOpacity: glowOpacity,
            alwaysFramed: alwaysFramed,
            onPalette: onPalette
        ) {
            EmptyView()
        }
    }
}
