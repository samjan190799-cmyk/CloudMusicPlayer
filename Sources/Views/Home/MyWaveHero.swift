import SwiftUI

/// «Моя волна» на главной: большая карточка с живыми волнами и выбор характера.
/// Без Apple Music карточка запускает «Микс дня» из медиатеки.
struct MyWaveHero: View {
    /// Запустить «Микс дня» (медиатека, избранное, история)
    let playDailyMix: () -> Void

    @ObservedObject private var wave = MyWave.shared
    @ObservedObject private var playback = AppleSongPlayback.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @ObservedObject private var access = AppleMusicAccess.shared
    @ObservedObject private var appleInfo = NowPlayingAppleInfo.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isActive: Bool {
        access.isAuthorized && wave.isActive
    }

    private var isPlaying: Bool {
        isActive && status.isPlaying
    }

    private var subtitle: String {
        guard access.isAuthorized else {
            return "Подключите Apple Music — волна станет бесконечной"
        }
        if wave.isLoading { return "Настраиваем волну под вас…" }
        if isActive, let track = AudioPlayerManager.shared.currentTrack {
            let shown = appleInfo.display(for: track)
            return "\(shown.artist) — \(shown.title)"
        }
        // С ключом ИИ волна подбирает песни по избранному
        return WaveAI.isAvailable ? "\(wave.style.caption) · подбирает ИИ по избранному" : wave.style.caption
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: tap) {
                card
            }
            .buttonStyle(PressableButtonStyle(scale: 0.98))
            .overlay(alignment: .topTrailing) {
                dailyMixButton
                    .padding(14)
            }
            .accessibilityElement(children: .contain)

            if access.isAuthorized {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(WaveStyle.allCases) { item in
                            ChipButton(title: item.title, isSelected: wave.style == item) {
                                wave.select(item)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(.horizontal, Metrics.screenPadding)
        .task(id: "\(wave.style.rawValue) \(access.isAuthorized)") {
            // Главная сначала спокойно откроется
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if !Task.isCancelled { await wave.prepare() }
        }
    }

    private func tap() {
        guard access.isAuthorized else {
            playDailyMix()
            return
        }
        wave.toggle()
    }

    private var card: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [Color(red: 0.10, green: 0.08, blue: 0.20), Color(red: 0.22, green: 0.10, blue: 0.32)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            WaveField(isPlaying: isPlaying, animate: !reduceMotion)

            LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.35)], startPoint: .center, endPoint: .bottom)

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Моя волна")
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                    Text(subtitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color.white.opacity(0.85))
                        .lineLimit(2)
                        .id(subtitle)
                        .transition(.opacity)
                }
                Spacer(minLength: 8)
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 56, height: 56)
                    if wave.isLoading {
                        ProgressView()
                            .tint(Color.black.opacity(0.85))
                    } else {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(Color(red: 0.16, green: 0.10, blue: 0.28))
                            .offset(x: isPlaying ? 0 : 2)
                    }
                }
            }
            .padding(18)
            .animation(.easeInOut(duration: 0.3), value: subtitle)
        }
        .frame(height: 210)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Color.white.opacity(isActive ? 0.45 : 0.12), lineWidth: isActive ? 1.5 : 1)
        )
        .shadow(color: Color(red: 0.35, green: 0.20, blue: 0.60).opacity(0.2), radius: 14, x: 0, y: 8)
        .accessibilityLabel(isPlaying ? "Моя волна играет. Пауза" : "Моя волна. Слушать")
    }

    private var dailyMixButton: some View {
        Button(action: playDailyMix) {
            HStack(spacing: 5) {
                Image(systemName: "square.stack.fill")
                    .font(.system(size: 11, weight: .bold))
                Text("Микс дня")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Capsule().fill(Color.white.opacity(0.18)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.8))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.92))
        .accessibilityLabel("Микс дня из медиатеки")
    }
}

/// Переливающиеся волны: медленно «дышат», а когда волна играет — двигаются в такт звуку
private struct WaveField: View {
    let isPlaying: Bool
    let animate: Bool

    private static let layers: [(color: Color, speed: Double, height: CGFloat, phase: Double)] = [
        (Color(red: 0.98, green: 0.45, blue: 0.55), 0.55, 0.42, 0.0),
        (Color(red: 0.55, green: 0.42, blue: 0.98), 0.75, 0.55, 1.7),
        (Color(red: 0.30, green: 0.78, blue: 0.95), 0.95, 0.66, 3.1),
        (Color(red: 1.00, green: 0.72, blue: 0.40), 0.40, 0.30, 4.4)
    ]

    var body: some View {
        // В покое — реже кадры: карточка просто «дышит»
        TimelineView(.animation(minimumInterval: isPlaying ? 1.0 / 30.0 : 1.0 / 10.0, paused: !animate)) { context in
            Canvas { canvas, size in
                draw(in: &canvas, size: size, time: context.date.timeIntervalSinceReferenceDate)
            }
        }
        .blur(radius: 18)
        .allowsHitTesting(false)
    }

    private func draw(in canvas: inout GraphicsContext, size: CGSize, time: Double) {
        let level: CGFloat = isPlaying
            ? (AudioLevelMeter.shared.level ?? CGFloat(0.5 + 0.3 * sin(time * 4.1)))
            : 0.15
        let tempo = isPlaying ? 1.6 : 0.6
        for (index, layer) in Self.layers.enumerated() {
            let t = time * layer.speed * tempo + layer.phase
            let amplitude = size.height * (0.08 + 0.14 * level) * (1 + 0.25 * CGFloat(sin(t * 0.7)))
            let baseline = size.height * (1 - layer.height)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            let steps = 24
            for step in 0...steps {
                let x = size.width * CGFloat(step) / CGFloat(steps)
                let progress = Double(step) / Double(steps)
                let y = baseline
                    + amplitude * CGFloat(sin(progress * .pi * 2 * (1.2 + Double(index) * 0.3) + t))
                    + amplitude * 0.4 * CGFloat(sin(progress * .pi * 5 - t * 1.3))
                path.addLine(to: CGPoint(x: x, y: y))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            canvas.fill(path, with: .color(layer.color.opacity(isPlaying ? 0.75 : 0.6)))
        }
    }
}
