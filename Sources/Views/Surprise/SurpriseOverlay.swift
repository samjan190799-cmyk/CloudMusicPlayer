import SwiftUI

/// Сюрприз на весь экран: покачивающийся подарок → нажатие (или сам через несколько секунд) → вспышка,
/// анимация (сердечки, конфетти, салют или звёзды), заголовок и послание, которое печатается по буквам
struct SurpriseOverlay: View {
    let note: SurpriseNote
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var appeared = false
    @State private var isOpen = false
    @State private var openedAt: Date? = nil
    @State private var wiggle = false
    @State private var flashScale: CGFloat = 0.2
    @State private var flashOpacity: Double = 0
    @State private var showTitle = false
    @State private var typed = 0
    @State private var showSignature = false
    @State private var showClose = false
    @State private var closing = false
    @State private var typingTask: Task<Void, Never>? = nil

    private var characters: [Character] { Array(note.message) }

    var body: some View {
        ZStack {
            background

            if let openedAt = openedAt {
                SurpriseParticles(effect: note.effect, start: openedAt, dense: !reduceMotion)
            }

            if !isOpen {
                gift
            }

            if isOpen {
                letter
            }

            // Вспышка в момент открытия
            Circle()
                .fill(Color.white)
                .frame(width: 120, height: 120)
                .scaleEffect(flashScale)
                .opacity(flashOpacity)
                .allowsHitTesting(false)
        }
        .opacity(closing ? 0 : (appeared ? 1 : 0))
        .environment(\.colorScheme, .dark)
        .onAppear {
            withAnimation(.easeOut(duration: 0.5)) { appeared = true }
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 0.18).repeatForever(autoreverses: true)) { wiggle = true }
            }
            HapticManager.shared.triggerImpact(style: .light)
            // Не нажала — подарок откроется сам
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { open() }
        }
        .onDisappear { typingTask?.cancel() }
    }

    // MARK: Фон

    private var background: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.10, green: 0.06, blue: 0.22), Color(red: 0.24, green: 0.10, blue: 0.34), Color(red: 0.06, green: 0.04, blue: 0.14)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [glowColor.opacity(isOpen ? 0.45 : 0.3), .clear],
                center: .center,
                startRadius: 10,
                endRadius: 380
            )
            .animation(.easeInOut(duration: 1.2), value: isOpen)
        }
        .ignoresSafeArea()
    }

    private var glowColor: Color {
        switch note.effect {
        case .hearts: return Color(red: 1.0, green: 0.35, blue: 0.55)
        case .confetti: return Color(red: 1.0, green: 0.72, blue: 0.30)
        case .fireworks: return Color(red: 0.45, green: 0.55, blue: 1.0)
        case .stars: return Color(red: 0.70, green: 0.62, blue: 1.0)
        }
    }

    // MARK: Подарок

    private var gift: some View {
        VStack(spacing: 22) {
            Image(systemName: "gift.fill")
                .font(.system(size: 96, weight: .bold))
                .foregroundStyle(
                    LinearGradient(colors: [Color(red: 1.0, green: 0.55, blue: 0.70), Color(red: 1.0, green: 0.72, blue: 0.38)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .rotationEffect(.degrees(wiggle ? 6 : -6))
                .scaleEffect(appeared ? 1 : 0.4)
                .animation(.spring(response: 0.6, dampingFraction: 0.55), value: appeared)
            VStack(spacing: 6) {
                Text(note.giftTitle ?? "Тебе сюрприз")
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                Text(note.giftHint ?? "Нажми на подарок")
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundColor(.white.opacity(0.65))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { open() }
        .transition(.scale(scale: 1.6).combined(with: .opacity))
    }

    // MARK: Послание

    private var letter: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 70)

                if !note.title.isEmpty {
                    Text(note.title)
                        .font(.system(size: 32, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .scaleEffect(showTitle ? 1 : 0.6)
                        .opacity(showTitle ? 1 : 0)
                }

                if !characters.isEmpty {
                    // Напечатанная часть + ненапечатанная прозрачным: строки сразу на своих местах, текст не прыгает
                    (Text(String(characters.prefix(typed)))
                        + Text(String(characters.dropFirst(typed))).foregroundColor(.clear))
                        .font(.system(size: 20, weight: .medium, design: .serif))
                        .foregroundColor(.white.opacity(0.95))
                        .multilineTextAlignment(.center)
                        .lineSpacing(5)
                        .padding(22)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                        )
                        .opacity(showTitle ? 1 : 0)
                }

                if !note.signature.isEmpty {
                    Text("— " + note.signature)
                        .font(.system(size: 18, weight: .semibold, design: .serif).italic())
                        .foregroundColor(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .opacity(showSignature ? 1 : 0)
                        .offset(y: showSignature ? 0 : 8)
                }

                Button(action: close) {
                    Text(note.closeTitle ?? "❤️  Спасибо")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Capsule().fill(Color.white.opacity(0.16)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle(scale: 0.97))
                .opacity(showClose ? 1 : 0)
                .allowsHitTesting(showClose)
                .padding(.top, 10)

                Spacer(minLength: 40)
            }
            .padding(.horizontal, 26)
        }
        .scrollIndicators(.hidden)
        // Нажатие во время печати — сразу весь текст
        .simultaneousGesture(TapGesture().onEnded { finishTyping() })
    }

    // MARK: Ход сюрприза

    private func open() {
        guard !isOpen else { return }
        HapticManager.shared.triggerNotification(type: .success)
        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
            isOpen = true
        }
        openedAt = Date()
        // Вспышка: сначала яркая точка в центре, в следующем кадре — расходится и гаснет
        flashOpacity = 0.9
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.7)) {
                flashScale = 14
                flashOpacity = 0
            }
        }

        if let song = note.song {
            let track = song.toPlayerTrack()
            AudioPlayerManager.shared.play(track: track, in: [track])
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.7)) { showTitle = true }
        }
        typingTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            let total = characters.count
            // Длинное послание печатается быстрее: не дольше ~8 секунд
            let perCharacter = min(0.045, 8.0 / Double(max(total, 1)))
            while typed < total && !Task.isCancelled {
                typed += 1
                if typed % 6 == 0 { HapticManager.shared.triggerSelection() }
                try? await Task.sleep(nanoseconds: UInt64(perCharacter * 1_000_000_000))
            }
            revealEnding()
        }
    }

    private func finishTyping() {
        guard isOpen, typed < characters.count else { return }
        typingTask?.cancel()
        typed = characters.count
        revealEnding()
    }

    private func revealEnding() {
        withAnimation(.easeOut(duration: 0.6).delay(0.2)) { showSignature = true }
        withAnimation(.easeOut(duration: 0.6).delay(0.9)) { showClose = true }
    }

    private func close() {
        HapticManager.shared.triggerImpact(style: .light)
        withAnimation(.easeIn(duration: 0.45)) { closing = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { onClose() }
    }
}

// MARK: - Частицы

/// Анимация без состояния: положение каждой частицы — функция времени и её номера
struct SurpriseParticles: View {
    let effect: SurpriseEffect
    let start: Date
    var dense = true

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let t = max(0, timeline.date.timeIntervalSince(start))
                switch effect {
                case .hearts: Self.rising(context, size, t, symbols: ["❤️", "💖", "💗", "💕"], count: dense ? 34 : 14)
                case .confetti: Self.confetti(context, size, t, count: dense ? 90 : 30)
                case .fireworks: Self.fireworks(context, size, t)
                case .stars: Self.stars(context, size, t, count: dense ? 70 : 30)
                }
                Self.burst(context, size, t, effect: effect)
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private static let colors: [Color] = [
        Color(red: 1.0, green: 0.42, blue: 0.62), Color(red: 1.0, green: 0.80, blue: 0.30),
        Color(red: 0.40, green: 0.90, blue: 0.75), Color(red: 0.45, green: 0.70, blue: 1.0),
        Color(red: 0.78, green: 0.58, blue: 1.0), Color(red: 1.0, green: 0.60, blue: 0.35)
    ]

    /// Псевдослучайное число 0…1, одинаковое для одной частицы в каждом кадре
    private static func rnd(_ i: Int, _ k: Int) -> Double {
        let v = sin(Double(i) * 12.9898 + Double(k) * 78.233) * 43758.5453
        return v - floor(v)
    }

    /// Сердечки снизу вверх с покачиванием
    private static func rising(_ context: GraphicsContext, _ size: CGSize, _ t: Double, symbols: [String], count: Int) {
        let resolved = symbols.map { context.resolve(Text($0).font(.system(size: 28))) }
        for i in 0..<count {
            let life = 5 + rnd(i, 1) * 3
            let begin = rnd(i, 2) * life * 0.9
            guard t > begin else { continue }
            let age = (t - begin).truncatingRemainder(dividingBy: life)
            let p = age / life
            let x = rnd(i, 3) * size.width + sin(age * 1.3 + Double(i)) * 18
            let y = size.height + 40 - p * (size.height + 100)
            var c = context
            c.opacity = min(1, p * 6) * min(1, (1 - p) * 4)
            c.translateBy(x: x, y: y)
            c.scaleBy(x: 0.6 + rnd(i, 4) * 0.9, y: 0.6 + rnd(i, 4) * 0.9)
            c.draw(resolved[i % resolved.count], at: .zero)
        }
    }

    /// Конфетти сверху вниз: кружатся и переворачиваются
    private static func confetti(_ context: GraphicsContext, _ size: CGSize, _ t: Double, count: Int) {
        for i in 0..<count {
            let life = 3.5 + rnd(i, 1) * 2.5
            let begin = rnd(i, 2) * life
            guard t > begin else { continue }
            let age = (t - begin).truncatingRemainder(dividingBy: life)
            let p = age / life
            let x = rnd(i, 3) * size.width + sin(age * 2 + Double(i)) * 28
            let y = -20 + p * (size.height + 40)
            var c = context
            c.translateBy(x: x, y: y)
            c.rotate(by: .radians(age * (2 + rnd(i, 4) * 4)))
            c.scaleBy(x: max(0.15, abs(cos(age * 5 + Double(i)))), y: 1)
            let rect = CGRect(x: -3.5, y: -6, width: 7, height: 12)
            c.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(colors[i % colors.count]))
        }
    }

    /// Салют: залпы в верхней части экрана, искры разлетаются и падают
    private static func fireworks(_ context: GraphicsContext, _ size: CGSize, _ t: Double) {
        let period = 1.1
        let life = 1.8
        let current = Int(t / period)
        for b in max(0, current - 2)...current {
            let bt = t - Double(b) * period
            guard bt >= 0, bt < life else { continue }
            let center = CGPoint(x: size.width * (0.15 + 0.7 * rnd(b, 1)), y: size.height * (0.12 + 0.4 * rnd(b, 2)))
            let color = colors[b % colors.count]
            let alpha = 1 - bt / life
            for j in 0..<26 {
                let angle = 2 * Double.pi * Double(j) / 26 + rnd(b, 3)
                let speed = 110 + 60 * rnd(b * 31 + j, 4)
                let distance = speed * bt * (1 - bt / 3.6)
                let point = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance + 40 * bt * bt)
                var c = context
                c.opacity = alpha
                c.fill(Path(ellipseIn: CGRect(x: point.x - 2.6, y: point.y - 2.6, width: 5.2, height: 5.2)), with: .color(color))
            }
        }
    }

    /// Звёздное небо: мерцание и падающая звезда
    private static func stars(_ context: GraphicsContext, _ size: CGSize, _ t: Double, count: Int) {
        for i in 0..<count {
            let radius = 0.8 + 1.6 * rnd(i, 3)
            let point = CGPoint(x: rnd(i, 1) * size.width, y: rnd(i, 2) * size.height)
            var c = context
            c.opacity = min(1, t / 1.2) * (0.3 + 0.7 * abs(sin(t * (0.8 + rnd(i, 4) * 1.6) + Double(i))))
            c.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)), with: .color(.white))
        }
        let sparkle = context.resolve(Text("✨").font(.system(size: 22)))
        for i in 0..<10 {
            var c = context
            c.opacity = min(1, t / 1.2) * abs(sin(t * 0.9 + Double(i) * 1.7))
            c.translateBy(x: rnd(i, 7) * size.width, y: rnd(i, 8) * size.height)
            c.draw(sparkle, at: .zero)
        }
        // Падающая звезда раз в 3,5 секунды
        let cycle = t.truncatingRemainder(dividingBy: 3.5)
        if cycle < 0.9 {
            let n = Int(t / 3.5)
            let from = CGPoint(x: size.width * (0.2 + 0.6 * rnd(n, 5)), y: size.height * (0.05 + 0.25 * rnd(n, 6)))
            let head = CGPoint(x: from.x + cycle * 260, y: from.y + cycle * 120)
            let tail = CGPoint(x: head.x - 70, y: head.y - 32)
            var path = Path()
            path.move(to: tail)
            path.addLine(to: head)
            var c = context
            c.opacity = 1 - cycle / 0.9
            c.stroke(path, with: .linearGradient(Gradient(colors: [.clear, .white]), startPoint: tail, endPoint: head), lineWidth: 2)
        }
    }

    /// Первые 1,8 секунды — взрыв из центра (там, где был подарок)
    private static func burst(_ context: GraphicsContext, _ size: CGSize, _ t: Double, effect: SurpriseEffect) {
        guard t < 1.8 else { return }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let alpha = 1 - t / 1.8
        for j in 0..<44 {
            let angle = 2 * Double.pi * rnd(j, 11)
            let speed = 180 + 260 * rnd(j, 12)
            let distance = speed * t * (1 - t / 3)
            let point = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance + 60 * t * t)
            let radius = 2.5 + 3 * rnd(j, 13)
            var c = context
            c.opacity = alpha
            c.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)),
                   with: .color(colors[j % colors.count]))
        }
        let symbol = context.resolve(Text(effect.emoji).font(.system(size: 30)))
        for j in 0..<10 {
            let angle = 2 * Double.pi * Double(j) / 10 + 0.3
            let distance = 160 * t * (1 - t / 3.2)
            var c = context
            c.opacity = alpha
            c.translateBy(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
            c.draw(symbol, at: .zero)
        }
    }
}
