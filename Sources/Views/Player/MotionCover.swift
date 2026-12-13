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
