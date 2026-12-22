import SwiftUI
import UIKit

/// Единая дизайн-система Obsidian Monochrome Luxe 2026 для CloudMusicPlayer
enum AppTheme {
    // MARK: - Монохромная палитра (Pure Black & Platinum White)
    
    static let pureBlack = Color.black
    static let spaceDark = Color(red: 0.03, green: 0.03, blue: 0.04)
    static let spaceDarker = Color(red: 0.015, green: 0.015, blue: 0.02)
    static let obsidianSurface = Color(red: 0.08, green: 0.08, blue: 0.10)
    
    /// Нейтральная подложка карточек (вместо прежнего фиолетового оттенка)
    static let cardTint = Color(white: 0.09)
    
    static let glassSurface = Color.white.opacity(0.06)
    static let glassSurfaceLight = Color.white.opacity(0.10)
    
    // Монохромные акценты (чистый белый и полированное серебро)
    static let accentWhite = Color.white
    static let accentSilver = Color(white: 0.85)
    static let accentMuted = Color(white: 0.45)
    
    // Совместимость со старыми токенами — приведены к чистой монохромной гамме
    static let neonCyan = Color.white
    static let neonPurple = Color(white: 0.88)
    static let neonPink = Color(white: 0.72)
    
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.68)
    static let textMuted = Color.white.opacity(0.42)
    
    // MARK: - Премиальные Градиенты
    
    static let primaryGradient = LinearGradient(
        colors: [Color.white, Color(white: 0.80)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    
    static let accentGradient = LinearGradient(
        colors: [Color.white, Color(white: 0.60)],
        startPoint: .leading,
        endPoint: .trailing
    )
    
    static let glassBorder = LinearGradient(
        colors: [Color.white.opacity(0.22), Color.white.opacity(0.04)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    
    static let darkBackgroundGradient = LinearGradient(
        colors: [Color.black, Color(red: 0.04, green: 0.04, blue: 0.05)],
        startPoint: .top,
        endPoint: .bottom
    )
}

// MARK: - View Modifiers

struct LiquidGlassModifier: ViewModifier {
    var cornerRadius: CGFloat
    var opacity: Double
    var borderColor: Color?
    
    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    VisualEffectBlur(material: .systemUltraThinMaterialDark)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.black.opacity(0.65))
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.white.opacity(0.04 * opacity))
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        borderColor != nil ? AnyShapeStyle(borderColor!) : AnyShapeStyle(AppTheme.glassBorder),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.55), radius: 14, x: 0, y: 7)
    }
}

extension View {
    /// Применяет премиальный стиль темного матового стекла Obsidian Glass
    func liquidGlass(cornerRadius: CGFloat = 22, opacity: Double = 0.5, borderColor: Color? = nil) -> some View {
        self.modifier(LiquidGlassModifier(cornerRadius: cornerRadius, opacity: opacity, borderColor: borderColor))
    }
    
    /// Добавляет деликатное лунное свечение (Moonlight Glow)
    func neonGlow(color: Color = Color.white, radius: CGFloat = 12, opacity: Double = 0.3) -> some View {
        self.shadow(color: color.opacity(opacity), radius: radius, x: 0, y: 0)
    }
}

// MARK: - Динамический Обсидиановый Фон (Obsidian Ambient Background)

struct AmbientBackgroundView: View {
    var accentColor: Color = Color.white
    var secondaryColor: Color = Color(white: 0.8)
    
    @State private var animateGlow = false
    
    var body: some View {
        ZStack {
            // Глубокий обсидиановый OLED-фон
            AppTheme.darkBackgroundGradient
                .ignoresSafeArea()
            
            // Мягкое лунное свечение (Moonlight Aura)
            GeometryReader { proxy in
                let size = proxy.size
                
                Circle()
                    .fill(Color.white.opacity(0.035))
                    .blur(radius: 80)
                    .frame(width: size.width * 0.9, height: size.width * 0.9)
                    .offset(
                        x: animateGlow ? -size.width * 0.1 : size.width * 0.1,
                        y: animateGlow ? -size.height * 0.08 : size.height * 0.06
                    )
                
                Circle()
                    .fill(Color(white: 0.9).opacity(0.025))
                    .blur(radius: 95)
                    .frame(width: size.width * 1.0, height: size.width * 1.0)
                    .offset(
                        x: animateGlow ? size.width * 0.12 : -size.width * 0.06,
                        y: animateGlow ? size.height * 0.15 : -size.height * 0.05
                    )
            }
            .drawingGroup()
            .ignoresSafeArea()
            .onAppear {
                withAnimation(
                    .easeInOut(duration: 10.0)
                    .repeatForever(autoreverses: true)
                ) {
                    animateGlow.toggle()
                }
            }
            
            // Полупрозрачный черный оверлей для максимального контраста
            Color.black.opacity(0.4)
                .ignoresSafeArea()
        }
    }
}

// MARK: - Стили для Кнопок

struct SpringScaleButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.94
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.82 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

struct GlowingIconButtonStyle: ButtonStyle {
    var glowColor: Color = Color.white
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1.0)
            .shadow(color: glowColor.opacity(configuration.isPressed ? 0.45 : 0.15), radius: configuration.isPressed ? 12 : 5)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// MARK: - Стеклянный Blur Эффект для UIKit / SwiftUI

struct VisualEffectBlur: UIViewRepresentable {
    var material: UIBlurEffect.Style
    
    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: UIBlurEffect(style: material))
        return view
    }
    
    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {}
}


// MARK: - Карточка (нейтральное матовое стекло)

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat
    var highlighted: Bool
    
    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    VisualEffectBlur(material: .systemUltraThinMaterialDark)
                    AppTheme.cardTint.opacity(0.62)
                    LinearGradient(
                        colors: [Color.white.opacity(highlighted ? 0.10 : 0.05), Color.white.opacity(0.0)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        highlighted
                            ? AnyShapeStyle(Color.white.opacity(0.42))
                            : AnyShapeStyle(AppTheme.glassBorder),
                        lineWidth: highlighted ? 1.2 : 0.8
                    )
            )
            .shadow(color: Color.black.opacity(0.28), radius: 10, x: 0, y: 5)
    }
}

extension View {
    /// Карточка списка: нейтральное стекло, тонкая градиентная рамка, подсветка для активного элемента
    func glassCard(cornerRadius: CGFloat = 22, highlighted: Bool = false) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, highlighted: highlighted))
    }
}

// MARK: - Заголовок экрана

/// Крупный заголовок экрана с подзаголовком и областью действий справа
struct ScreenHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let trailing: Trailing
    
    init(title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }
    
    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if let subtitle = subtitle, !subtitle.isEmpty {
                    Text(subtitle.uppercased())
                        .font(.system(size: 11, weight: .bold))
                        .tracking(1.4)
                        .foregroundColor(AppTheme.textMuted)
                        .lineLimit(1)
                }
                Text(title)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = EmptyView()
    }
}

/// Круглая кнопка действия для заголовка (стекло или залитая белая)
struct HeaderCircleButton: View {
    let systemName: String
    var filled: Bool = false
    let action: () -> Void
    
    var body: some View {
        Button(action: {
            HapticManager.shared.triggerImpact(style: .medium)
            action()
        }) {
            ZStack {
                if filled {
                    Circle().fill(Color.white)
                } else {
                    VisualEffectBlur(material: .systemUltraThinMaterialDark)
                    Circle().fill(Color.white.opacity(0.10))
                }
                Image(systemName: systemName)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(filled ? .black : Color.white.opacity(0.92))
                    .offset(x: systemName == "play.fill" ? 1 : 0)
            }
            .frame(width: 44, height: 44)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(filled ? 0 : 0.18), lineWidth: 1))
            .shadow(color: filled ? Color.white.opacity(0.28) : Color.black.opacity(0.3), radius: 8, x: 0, y: 3)
        }
        .buttonStyle(SpringScaleButtonStyle())
    }
}

// MARK: - Заголовок секции

struct SectionTitle: View {
    let title: String
    var count: Int? = nil
    
    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.96))
            
            if let count = count, count > 0 {
                Text("\(count)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(.white.opacity(0.62))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.09))
                    .clipShape(Capsule())
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
    }
}

// MARK: - Пустое состояние

struct EmptyStateCard: View {
    let icon: String
    let title: String
    let message: String
    
    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.07))
                    .frame(width: 84, height: 84)
                Circle()
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    .frame(width: 84, height: 84)
                Image(systemName: icon)
                    .font(.system(size: 32, weight: .light))
                    .foregroundColor(.white.opacity(0.85))
            }
            
            Text(title)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundColor(.white)
            
            Text(message)
                .font(.system(size: 13))
                .foregroundColor(AppTheme.textSecondary.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 26)
    }
}

// MARK: - Индикатор «играет сейчас» (мини-эквалайзер)

struct NowPlayingBars: View {
    var isAnimating: Bool = true
    var color: Color = .white
    
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !isAnimating)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<4, id: \.self) { index in
                    let phase = t * (3.2 + Double(index) * 0.9) + Double(index) * 1.7
                    let level = isAnimating ? (0.45 + 0.55 * abs(sin(phase))) : 0.35
                    Capsule()
                        .fill(color)
                        .frame(width: 3, height: 16 * level)
                }
            }
            .frame(height: 16, alignment: .bottom)
        }
    }
}

// MARK: - Поле поиска

struct GlassSearchField: View {
    @Binding var text: String
    var placeholder: String = "Поиск"
    
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(.white.opacity(0.5))
                .font(.system(size: 15, weight: .semibold))
            
            TextField("", text: $text, prompt: Text(placeholder).foregroundColor(.white.opacity(0.35)))
                .foregroundColor(.white)
                .font(.system(size: 15))
                .submitLabel(.search)
                .autocorrectionDisabled()
            
            if !text.isEmpty {
                Button(action: { text = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.white.opacity(0.45))
                }
                .buttonStyle(SpringScaleButtonStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            ZStack {
                VisualEffectBlur(material: .systemUltraThinMaterialDark)
                Color.white.opacity(0.05)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
        )
        .padding(.horizontal, 24)
    }
}

// MARK: - Форматирование времени

enum TrackFormat {
    /// 3:45 или 1:02:09
    static func duration(_ seconds: Double?) -> String? {
        guard let seconds = seconds, seconds.isFinite, seconds > 0 else { return nil }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
    
    /// «1 трек», «2 трека», «5 треков»
    static func tracksCount(_ n: Int) -> String {
        let mod100 = n % 100
        let mod10 = n % 10
        let word: String
        if mod100 >= 11 && mod100 <= 14 {
            word = "треков"
        } else if mod10 == 1 {
            word = "трек"
        } else if mod10 >= 2 && mod10 <= 4 {
            word = "трека"
        } else {
            word = "треков"
        }
        return "\(n) \(word)"
    }
}
