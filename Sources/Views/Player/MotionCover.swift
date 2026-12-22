import SwiftUI
import AVFoundation
import UIKit

/// Медленный «наезд камеры» на обложку во время воспроизведения.
/// Картинка всегда немного увеличена, поэтому при смещении края не видны.
struct KenBurnsEffect: ViewModifier {
    let isActive: Bool
    let side: CGFloat

    /// Период полного цикла, секунд
    private let period: Double = 16

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { context in
            let angle = context.date.timeIntervalSinceReferenceDate / period * 2 * Double.pi
            // Масштаб 1.05…1.13: запас по краям 2.5–6.5% стороны
            let scale = 1.09 - 0.04 * cos(angle)
            let amplitude = side * 0.018
            content
                .scaleEffect(CGFloat(scale))
                .offset(x: amplitude * CGFloat(sin(angle)), y: amplitude * 0.7 * CGFloat(sin(angle * 2)))
        }
    }
}

/// Медленное «плавание» размытого фона обложки во весь экран — в другую сторону, чем сама обложка
/// (`KenBurnsEffect`), и с другим периодом: получается глубина, как будто фон дальше картинки
struct DriftEffect: ViewModifier {
    let isActive: Bool
    /// Насколько далеко уплывает, точек
    let distance: CGFloat
    var period: Double = 23

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { context in
            let angle = context.date.timeIntervalSinceReferenceDate / period * 2 * Double.pi
            content
                .scaleEffect(CGFloat(1.03 + 0.03 * sin(angle * 0.5)))
                .offset(x: -distance * CGFloat(sin(angle)), y: distance * 0.6 * CGFloat(cos(angle)))
        }
    }
}

/// Видео-обложка Apple Music: без звука, по кругу, плавно проявляется поверх обычной обложки
struct MotionVideoCover: View {
    let url: URL
    let isPlaying: Bool

    @Environment(\.scenePhase) private var scenePhase
    @State private var isReady = false

    var body: some View {
        LoopingVideoPlayer(url: url, isPlaying: isPlaying && scenePhase == .active) { ready in
            isReady = ready
        }
        .opacity(isReady ? 1 : 0)
        .animation(.easeInOut(duration: 0.6), value: isReady)
        .allowsHitTesting(false)
        .id(url)
    }
}

/// AVPlayerLayer с бесконечным повтором (HLS поддерживается)
struct LoopingVideoPlayer: UIViewRepresentable {
    let url: URL
    let isPlaying: Bool
    var onReady: (Bool) -> Void

    func makeUIView(context: Context) -> LoopingPlayerView {
        let view = LoopingPlayerView()
        view.configure(url: url, onReady: onReady)
        view.setPlaying(isPlaying)
        return view
    }

    func updateUIView(_ view: LoopingPlayerView, context: Context) {
        if view.url != url {
            view.configure(url: url, onReady: onReady)
        }
        view.setPlaying(isPlaying)
    }

    static func dismantleUIView(_ view: LoopingPlayerView, coordinator: ()) {
        view.teardown()
    }
}

final class LoopingPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private(set) var url: URL? = nil
    private var player: AVPlayer? = nil
    private var readyObservation: NSKeyValueObservation? = nil
    private var endObserver: NSObjectProtocol? = nil

    func configure(url: URL, onReady: @escaping (Bool) -> Void) {
        teardown()
        self.url = url
        backgroundColor = .clear

        let item = AVPlayerItem(url: url)
        // Обложке не нужно 4K — экономим трафик
        item.preferredMaximumResolution = CGSize(width: 1080, height: 1080)
        item.preferredPeakBitRate = 4_000_000

        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .none
        self.player = player

        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill

        readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
            let ready = layer.isReadyForDisplay
            DispatchQueue.main.async { onReady(ready) }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak player] _ in
            player?.seek(to: .zero)
            player?.play()
        }
    }

    func setPlaying(_ playing: Bool) {
        guard let player = player else { return }
        if playing {
            if player.timeControlStatus != .playing { player.play() }
        } else {
            player.pause()
        }
    }

    func teardown() {
        readyObservation = nil
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
            endObserver = nil
        }
        player?.pause()
        player = nil
        playerLayer.player = nil
        url = nil
    }

    deinit {
        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

// MARK: - Живая полоса прогресса

/// Полоса-«волна» в плеере: заливается плавно по ходу песни, а столбики у текущего места
/// подпрыгивают в такт звуку (громкость — `AudioLevelMeter`; без неё — мягкое «дыхание»)
struct LiveWaveform: View {
    let bars: [CGFloat]
    let duration: Double
    /// Позиция пальца при перемотке (тогда полоса стоит и показывает её)
    let scrubValue: Double?
    let isPlaying: Bool
    let animate: Bool
    /// Прямой эфир: перематывать некуда — вся волна «играет»
    var live = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying && scrubValue == nil)) { context in
            Canvas { canvas, size in
                draw(in: &canvas, size: size, time: context.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func draw(in canvas: inout GraphicsContext, size: CGSize, time: Double) {
        guard !bars.isEmpty, size.width > 0 else { return }
        let player = AudioPlayerManager.shared
        let position = scrubValue ?? player.preciseTime
        let fraction = live ? 1 : (duration > 0 ? CGFloat(min(max(position / duration, 0), 1)) : 0)
        let count = bars.count
        let spacing: CGFloat = 2.5
        let barWidth = max(1.5, (size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
        let playhead = fraction * CGFloat(count)

        // Громкость: настоящая или мягкая имитация, если прослушки нет
        var level: CGFloat = 0
        if animate && isPlaying && scrubValue == nil {
            level = AudioLevelMeter.shared.level ?? CGFloat(0.45 + 0.25 * sin(time * 5.3) + 0.15 * sin(time * 8.1))
        }

        var path = Path()
        for index in 0..<count {
            let base = bars[index] * (scrubValue != nil ? 1.0 : 0.88)
            let distance = abs(CGFloat(index) + 0.5 - playhead)
            // Вся полоса «играет» в такт звуку, у текущего места — чуть сильнее
            let near = max(0, 1 - distance / 7)
            let reach = live ? 0.75 : 0.6 + 0.4 * near
            // У каждого столбика свой ритм — полоса похожа на живой эквалайзер, а не на одну волну
            let speed = 6.5 + Double(index % 5) * 1.3
            let wobble = CGFloat(0.5 + 0.5 * sin(time * speed + Double(index) * 1.7))
            let boost = level * reach * wobble * 0.55
            let height = max(4, size.height * min(1, base + boost))
            let x = CGFloat(index) * (barWidth + spacing)
            let rect = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
            path.addRoundedRect(in: rect, cornerSize: CGSize(width: barWidth / 2, height: barWidth / 2))
        }

        // Вся волна — приглушённо, сыгранная часть — белым, с плавной границей внутри столбика
        canvas.fill(path, with: .color(Color.white.opacity(0.3)))
        let filledWidth = size.width * fraction
        if filledWidth > 0 {
            var played = canvas
            played.clip(to: Path(CGRect(x: 0, y: 0, width: filledWidth, height: size.height)))
            played.fill(path, with: .color(.white))
        }
    }
}
