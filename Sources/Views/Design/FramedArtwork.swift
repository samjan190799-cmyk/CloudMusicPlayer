import SwiftUI

/// Оформление обложек: у каждой песни — свой цвет и своя рамка
enum ArtworkStyle {
    /// Рамка-паспарту вокруг обложки в карточках
    static let framesKey = "artworkFrames"
    /// Свечение цветом обложки вместо серой тени
    static let glowKey = "artworkGlow"
}

/// Обложка как «произведение»: тонкая рамка с паспарту и тень цвета самой обложки.
/// Цвет берётся из картинки (`ArtworkColor`), поэтому у каждой песни он свой: красная обложка светится красным,
/// синяя — синим. Рамку и свечение можно выключить в Настройки → Обложки.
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
    /// Палитра обложки готова (для окраски соседних элементов)
    var onPalette: ((ArtworkPalette) -> Void)?
    private let overlayContent: Overlay

    @AppStorage(ArtworkStyle.framesKey) private var frames = true
    @AppStorage(ArtworkStyle.glowKey) private var glow = true
    @State private var palette: ArtworkPalette? = nil

    init(
        artwork: ArtworkKey,
        cornerRadius: CGFloat = Metrics.artworkRadius,
        maxPixel: CGFloat = 400,
        symbol: String? = nil,
        mat: CGFloat = 6,
        glowRadius: CGFloat = 12,
        onPalette: ((ArtworkPalette) -> Void)? = nil,
        @ViewBuilder overlay: () -> Overlay
    ) {
        self.artwork = artwork
        self.cornerRadius = cornerRadius
        self.maxPixel = maxPixel
        self.symbol = symbol
        self.mat = mat
        self.glowRadius = glowRadius
        self.onPalette = onPalette
        self.overlayContent = overlay()
    }

    private var shownPalette: ArtworkPalette? {
        palette ?? ArtworkColor.initialPalette(for: artwork)
    }

    var body: some View {
        let tint: Color? = shownPalette?.accent
        let matWidth: CGFloat = frames ? mat : 0
        let innerRadius: CGFloat = matWidth > 0 ? max(cornerRadius - matWidth * 0.6, 3) : cornerRadius

        ZStack {
            if matWidth > 0 {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Palette.backgroundRaised)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(tint.map { $0.opacity(0.35) } ?? Palette.stroke, lineWidth: 1)
            }
            ArtworkView(artwork: artwork, cornerRadius: innerRadius, maxPixel: maxPixel, symbol: symbol) { image in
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
        .shadow(color: shadowColor(tint), radius: glow ? glowRadius : 6, x: 0, y: glow ? glowRadius / 2 : 3)
    }

    private func shadowColor(_ tint: Color?) -> Color {
        guard glow, let tint = tint else { return Palette.shadow }
        return tint.opacity(0.42)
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
        onPalette: ((ArtworkPalette) -> Void)? = nil
    ) {
        self.init(
            artwork: artwork,
            cornerRadius: cornerRadius,
            maxPixel: maxPixel,
            symbol: symbol,
            mat: mat,
            glowRadius: glowRadius,
            onPalette: onPalette
        ) {
            EmptyView()
        }
    }
}
