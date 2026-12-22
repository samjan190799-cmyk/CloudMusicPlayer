import SwiftUI

/// Сюрприз на весь экран: светящийся подарок с кольцами и искрами → нажатие (или сам через 6 с) → тряска,
/// вспышка, ударная волна, лучи, взрыв частиц и анимация (см. `SurpriseScene`) → заголовок и послание,
/// которое проявляется мягкой волной по буквам, подпись и кнопка
struct SurpriseOverlay: View {
    let note: SurpriseNote
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var appearedAt = Date()
    @State private var appeared = false
    @State private var requestedAt: Date? = nil
    @State private var openedAt: Date? = nil
    @State private var showLetter = false
    @State private var showTitle = false
    @State private var typingStart: Date? = nil
    @State private var typingDone = false
    @State private var showSignature = false
    @State private var showClose = false
    @State private var closing = false
    @State private var scheduled: [DispatchWorkItem] = []

    private var characters: [Character] { Array(note.message) }
    /// Сколько букв одновременно «проявляются»
    private let revealWindow = 8.0
    /// Секунд на букву: длинное послание идёт быстрее, целиком — не дольше ~8 секунд
    private var perCharacter: Double { min(0.06, 8.0 / Double(max(characters.count, 1))) }

    var body: some View {
        ZStack {
            background

            GeometryReader { geo in
                TimelineView(.animation(paused: closing)) { timeline in
                    let now = timeline.date
                    let a = now.timeIntervalSince(appearedAt)
                    let q = requestedAt.map { now.timeIntervalSince($0) }
                    let o = openedAt.map { now.timeIntervalSince($0) }
                    ZStack {
                        Canvas { context, size in
                            SurpriseScene.draw(context, size: size, effect: note.effect, a: a, q: q, o: o, dense: !reduceMotion)
                        }
                        gift(size: geo.size, a: a, q: q, o: o)
                    }
                }
            }
            .ignoresSafeArea()

            if showLetter {
                letter
                    .transition(.opacity)
            }
        }
        .opacity(closing ? 0 : (appeared ? 1 : 0))
        .environment(\.colorScheme, .dark)
        .onAppear {
            appearedAt = Date()
            withAnimation(.easeOut(duration: 0.5)) { appeared = true }
            HapticManager.shared.triggerImpact(style: .light)
            // Не нажала — подарок откроется сам
            schedule(6) { requestOpen() }
        }
        .onDisappear {
            scheduled.forEach { $0.cancel() }
        }
    }

    // MARK: Фон

    private var background: some View {
        LinearGradient(
            colors: [Color(red: 0.09, green: 0.05, blue: 0.21), Color(red: 0.22, green: 0.09, blue: 0.32), Color(red: 0.05, green: 0.03, blue: 0.13)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    // MARK: Подарок

    @ViewBuilder
    private func gift(size: CGSize, a: Double, q: Double?, o: Double?) -> some View {
        if (o ?? 0) < 0.35 {
            let center = SurpriseScene.giftCenter(size)
            let still = reduceMotion
            let shake = q.map { sin($0 * 55) * 14 * min(1, $0 / 0.15) } ?? 0
            let idle = still ? 0 : sin(a * 2.6) * 5
            let bob = still ? 0 : sin(a * 2.0) * 6
            let grow = 1 + (q.map { min($0, 0.55) * 0.45 } ?? 0) + (o.map { $0 * 1.8 } ?? 0)
            let entrance = Self.easeOutBack(min(1, a / 0.7))
            let fade = o.map { max(0, 1 - $0 / 0.3) } ?? 1
            let captions = q.map { max(0, 1 - $0 * 4) } ?? min(1, max(0, (a - 0.4) / 0.5))

            VStack(spacing: 22) {
                Image(systemName: "gift.fill")
                    .font(.system(size: 100, weight: .bold))
                    .foregroundStyle(
                        LinearGradient(colors: [Color(red: 1.0, green: 0.55, blue: 0.72), Color(red: 1.0, green: 0.74, blue: 0.38)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .rotationEffect(.degrees(idle + shake))
                    .scaleEffect(grow * entrance)
                VStack(spacing: 6) {
                    Text(note.giftTitle ?? "Тебе сюрприз")
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                    Text(note.giftHint ?? "Нажми на подарок")
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundColor(.white.opacity(0.65))
                }
                .multilineTextAlignment(.center)
                .opacity(captions)
            }
            .offset(y: bob)
            .opacity(fade)
            .position(x: center.x, y: center.y + 64)
            .contentShape(Rectangle())
            .onTapGesture { requestOpen() }
        }
    }

    // MARK: Послание

    private var letter: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 22) {
                    if !note.title.isEmpty {
                        Text(note.title)
                            .font(.system(size: 34, weight: .heavy, design: .rounded))
                            .foregroundStyle(
                                LinearGradient(colors: [.white, Color(red: 1.0, green: 0.84, blue: 0.92)], startPoint: .top, endPoint: .bottom)
                            )
                            .multilineTextAlignment(.center)
                            .shadow(color: SurpriseScene.glow(note.effect).opacity(0.75), radius: 18)
                            .scaleEffect(showTitle ? 1 : 0.5)
                            .blur(radius: showTitle ? 0 : 10)
                            .opacity(showTitle ? 1 : 0)
                    }

                    if !characters.isEmpty {
                        TimelineView(.animation(paused: typingDone || typingStart == nil)) { timeline in
                            revealed(at: timeline.date)
                                .font(.system(size: 21, weight: .medium, design: .serif))
                                .foregroundColor(.white.opacity(0.96))
                                .multilineTextAlignment(.center)
                                .lineSpacing(6)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                        )
                        .opacity(showTitle ? 1 : 0)
                    }

                    if !note.signature.isEmpty {
                        Text("— " + note.signature)
                            .font(.system(size: 19, weight: .semibold, design: .serif).italic())
                            .foregroundColor(.white.opacity(0.88))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .opacity(showSignature ? 1 : 0)
                            .offset(y: showSignature ? 0 : 10)
                    }

                    Button(action: close) {
                        Text(note.closeTitle ?? "❤️  Спасибо")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.26), lineWidth: 1))
                    }
                    .buttonStyle(PressableButtonStyle(scale: 0.97))
                    .opacity(showClose ? 1 : 0)
                    .allowsHitTesting(showClose)
                    .padding(.top, 8)
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 40)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollIndicators(.hidden)
        }
        // Нажатие во время проявления текста — сразу весь текст
        .simultaneousGesture(TapGesture().onEnded { finishTyping() })
    }

    /// Проявленная часть + «волна» из нескольких полупрозрачных букв + остальное прозрачным
    /// (строки сразу на своих местах — текст не прыгает)
    private func revealed(at date: Date) -> Text {
        let chars = characters
        let progress: Double
        if typingDone {
            progress = Double(chars.count) + revealWindow
        } else if let start = typingStart {
            progress = date.timeIntervalSince(start) / perCharacter
        } else {
            progress = 0
        }
        let full = max(0, min(chars.count, Int(progress - revealWindow)))
        let edge = max(full, min(chars.count, Int(progress.rounded(.up))))
        var text = Text(String(chars[0..<full]))
        if edge > full {
            for i in full..<edge {
                let alpha = min(1, max(0, (progress - Double(i)) / revealWindow))
                text = text + Text(String(chars[i])).foregroundColor(.white.opacity(0.96 * alpha))
            }
        }
        if edge < chars.count {
            text = text + Text(String(chars[edge...])).foregroundColor(.clear)
        }
        return text
    }

    // MARK: Ход сюрприза

    private func requestOpen() {
        guard requestedAt == nil else { return }
        requestedAt = Date()
        HapticManager.shared.triggerImpact(style: .medium)
        schedule(0.55) { open() }
    }

    private func open() {
        guard openedAt == nil else { return }
        openedAt = Date()
        HapticManager.shared.triggerImpact(style: .heavy)
        HapticManager.shared.triggerNotification(type: .success)

        if let song = note.song {
            let track = song.toPlayerTrack()
            AudioPlayerManager.shared.play(track: track, in: [track])
        }

        if note.effect == .hearts {
            // «Тук-тук» сердца — в вибрации, и удар, когда оно рассыпается
            for start in [2.38, 3.28] {
                schedule(start) { HapticManager.shared.triggerImpact(style: .medium) }
                schedule(start + 0.22) { HapticManager.shared.triggerImpact(style: .light) }
            }
            schedule(3.6) { HapticManager.shared.triggerImpact(style: .heavy) }
        }

        let delay = SurpriseScene.textDelay(note.effect)
        schedule(delay) {
            withAnimation(.easeOut(duration: 0.5)) { showLetter = true }
            withAnimation(.spring(response: 0.7, dampingFraction: 0.65).delay(0.1)) { showTitle = true }
        }
        schedule(delay + 0.7) { startTyping() }
    }

    private func startTyping() {
        guard !characters.isEmpty else {
            revealEnding()
            return
        }
        typingStart = Date()
        let duration = (Double(characters.count) + revealWindow) * perCharacter
        schedule(duration) { revealEnding() }
    }

    private func finishTyping() {
        guard typingStart != nil, !typingDone else { return }
        revealEnding()
    }

    private func revealEnding() {
        guard !showSignature else { return }
        typingDone = true
        withAnimation(.easeOut(duration: 0.6).delay(0.2)) { showSignature = true }
        withAnimation(.easeOut(duration: 0.6).delay(0.9)) { showClose = true }
    }

    private func close() {
        HapticManager.shared.triggerImpact(style: .light)
        withAnimation(.easeIn(duration: 0.45)) { closing = true }
        schedule(0.5) { onClose() }
    }

    private func schedule(_ delay: Double, _ action: @escaping () -> Void) {
        let item = DispatchWorkItem(block: action)
        scheduled.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private static func easeOutBack(_ t: Double) -> Double {
        let c1 = 1.70158
        let c3 = c1 + 1
        return 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
    }
}
