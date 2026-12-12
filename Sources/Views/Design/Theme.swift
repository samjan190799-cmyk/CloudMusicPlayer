import SwiftUI
import UIKit

// MARK: - Дизайн-система «Пастель»
//
// Светлый воздушный фон с мягкими пятнами (мята, лаванда, пудра), матовое стекло вместо плашек,
// крупные скругления и округлые заголовки. Цвет каждой страницы альбома, плейлиста и плеера
// берётся из её обложки (`ArtworkPalette`), поэтому у каждого трека — свой экран.

enum Palette {
    /// Основа фона (под пастельными пятнами)
    static let background = Color(red: 0.957, green: 0.960, blue: 0.976)
    /// Непрозрачная поверхность (листы, баннеры)
    static let backgroundRaised = Color.white
    /// Стекло карточек поверх фона
    static let surface = Color.white.opacity(0.62)
    /// Плотная поверхность: поля, второстепенные кнопки, чипы
    static let surfaceStrong = Color.white.opacity(0.9)
    /// Тонкие разделители
    static let stroke = Color.black.opacity(0.07)
    /// Светлая кромка стекла
    static let glassEdge = Color.white.opacity(0.85)
    /// Мягкая тень под стеклом
    static let shadow = Color(red: 0.22, green: 0.24, blue: 0.38).opacity(0.12)

    static let textPrimary = Color(red: 0.09, green: 0.095, blue: 0.12)
    static let textSecondary = Color(red: 0.36, green: 0.37, blue: 0.44)
    static let textTertiary = Color(red: 0.58, green: 0.60, blue: 0.67)

    static let danger = Color(red: 0.86, green: 0.25, blue: 0.29)
    static let success = Color(red: 0.11, green: 0.62, blue: 0.43)

    // Пятна фона по умолчанию
    static let mint = Color(red: 0.74, green: 0.93, blue: 0.89)
    static let lavender = Color(red: 0.84, green: 0.80, blue: 0.98)
    static let blush = Color(red: 0.98, green: 0.86, blue: 0.91)
}

// MARK: - Акцентные темы

enum AccentTheme: String, CaseIterable, Identifiable {
    case coral
    case violet
    case mint
    case sky
    case amber
    case rose

    static let storageKey = "accentTheme"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .coral: return "Коралл"
        case .violet: return "Фиалка"
        case .mint: return "Мята"
        case .sky: return "Небо"
        case .amber: return "Янтарь"
        case .rose: return "Роза"
        }
    }

    /// Достаточно глубокие оттенки: на них читается белый текст, а на светлом фоне они не кричат
    var color: Color {
        switch self {
        case .coral: return Color(red: 0.90, green: 0.42, blue: 0.36)
        case .violet: return Color(red: 0.49, green: 0.40, blue: 0.90)
        case .mint: return Color(red: 0.13, green: 0.62, blue: 0.52)
        case .sky: return Color(red: 0.20, green: 0.52, blue: 0.92)
        case .amber: return Color(red: 0.86, green: 0.56, blue: 0.12)
        case .rose: return Color(red: 0.88, green: 0.32, blue: 0.52)
        }
    }
}

// MARK: - Акцент через Environment

private struct AccentColorKey: EnvironmentKey {
    static let defaultValue: Color = AccentTheme.coral.color
}

extension EnvironmentValues {
    /// Текущий акцентный цвет (на страницах с обложкой — цвет обложки)
    var accent: Color {
        get { self[AccentColorKey.self] }
        set { self[AccentColorKey.self] = newValue }
    }
}

/// Тема приложения: акцент, tint и светлая схема. Вешается на корень и на каждый лист.
struct ThemedModifier: ViewModifier {
    @AppStorage(AccentTheme.storageKey) private var accentRaw = AccentTheme.coral.rawValue

    func body(content: Content) -> some View {
        let accent = (AccentTheme(rawValue: accentRaw) ?? .coral).color
        return content
            .environment(\.accent, accent)
            .tint(accent)
            .preferredColorScheme(.light)
    }
}

extension View {
    func themed() -> some View {
        modifier(ThemedModifier())
    }
}

// MARK: - Типографика

extension Font {
    /// Заголовок вкладки
    static let appLargeTitle = Font.system(size: 32, weight: .heavy, design: .rounded)
    /// Название на шапке страницы (альбом, плейлист, канал)
    static let appHeroTitle = Font.system(size: 28, weight: .heavy, design: .rounded)
    /// Заголовок секции
    static let appTitle = Font.system(size: 20, weight: .bold, design: .rounded)
    static let appHeadline = Font.system(size: 17, weight: .bold, design: .rounded)
    static let appRowTitle = Font.system(size: 16, weight: .semibold)
    static let appBody = Font.system(size: 15, weight: .regular)
    static let appSubheadline = Font.system(size: 14, weight: .regular)
    static let appCaption = Font.system(size: 12, weight: .medium)
    /// Надзаголовок «АЛЬБОМ • 2001»
    static let appEyebrow = Font.system(size: 11, weight: .bold, design: .rounded)
}

// MARK: - Отступы и скругления

enum Metrics {
    static let screenPadding: CGFloat = 18
    static let cardRadius: CGFloat = 24
    static let artworkRadius: CGFloat = 14
    static let sectionSpacing: CGFloat = 28
}

// MARK: - Фон приложения

/// Светлый фон с мягкими пятнами. С палитрой обложки пятна принимают её цвета.
struct AppBackground: View {
    /// Цвет одного из пятен (например, цвет играющего трека на главной)
    var glow: Color? = nil
    /// Палитра обложки: страница альбома, плейлиста или канала окрашивается в «свой» цвет
    var palette: ArtworkPalette? = nil

    var body: some View {
        let first = palette?.soft ?? Palette.mint
        let second = palette?.wash ?? Palette.lavender
        // Свечение экрана (цвет сервиса или играющего трека) — мягче, чем пятна палитры
        let third = glow.map { $0.opacity(0.55) } ?? palette?.soft ?? Palette.blush

        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            ZStack {
                Palette.background

                blob(first, diameter: width * 1.5)
                    .position(x: width * 0.05, y: height * 0.08)
                blob(second, diameter: width * 1.4)
                    .position(x: width * 0.95, y: height * 0.38)
                blob(third, diameter: width * 1.3)
                    .position(x: width * 0.2, y: height * 0.92)
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: palette)
        .animation(.easeInOut(duration: 0.6), value: glow)
    }

    private func blob(_ color: Color, diameter: CGFloat) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(0.85), color.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: diameter / 2
                )
            )
            .frame(width: diameter, height: diameter)
    }
}

// MARK: - Надзаголовок

/// Маленькая строка над названием: «АЛЬБОМ • 2001», «ИСТОРИЯ ТРЕКА»
struct Eyebrow: View {
    let text: String
    var color: Color = Palette.textSecondary

    var body: some View {
        Text(text.uppercased())
            .font(.appEyebrow)
            .tracking(1.3)
            .foregroundColor(color)
            .lineLimit(1)
    }
}

// MARK: - Стекло

/// Матовое стекло: размытие, белая вуаль, светлая кромка и мягкая тень
private struct GlassModifier: ViewModifier {
    let cornerRadius: CGFloat
    var tint: Color? = nil
    var shadow: Bool = true

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            .background(
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color.white.opacity(0.42)))
                    .overlay(shape.fill((tint ?? Color.clear).opacity(0.22)))
                    .shadow(color: shadow ? Palette.shadow : .clear, radius: 18, x: 0, y: 8)
            )
            .overlay(shape.strokeBorder(Palette.glassEdge, lineWidth: 0.8))
    }
}

extension View {
    /// Карточка из матового стекла
    func glass(cornerRadius: CGFloat = Metrics.cardRadius, tint: Color? = nil, shadow: Bool = true) -> some View {
        modifier(GlassModifier(cornerRadius: cornerRadius, tint: tint, shadow: shadow))
    }

    /// Стеклянная карточка (общий фон блоков)
    func cardBackground(cornerRadius: CGFloat = Metrics.cardRadius) -> some View {
        glass(cornerRadius: cornerRadius)
    }

    /// Стеклянная карточка, слегка окрашенная в цвет своей обложки
    func sleeveBackground(_ palette: ArtworkPalette?, cornerRadius: CGFloat = 20) -> some View {
        glass(cornerRadius: cornerRadius, tint: palette?.soft)
    }

    /// Акцент страницы — из палитры её обложки (кнопки, индикаторы, текущий трек)
    func artworkAccent(_ palette: ArtworkPalette?) -> some View {
        modifier(ArtworkAccentModifier(palette: palette))
    }

    /// Скрывает системную навигационную панель на корневых экранах вкладок
    func hiddenNavigationBar() -> some View {
        toolbar(.hidden, for: .navigationBar)
    }

    /// Навигационная панель вложенных экранов: прозрачная, при прокрутке — матовая
    func appNavigationBar(title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbarColorScheme(.light, for: .navigationBar)
    }
}

private struct ArtworkAccentModifier: ViewModifier {
    let palette: ArtworkPalette?
    @Environment(\.accent) private var accent

    func body(content: Content) -> some View {
        content
            .environment(\.accent, palette?.accent ?? accent)
            .tint(palette?.accent ?? accent)
    }
}

// MARK: - Стили кнопок

/// Мягкое «нажатие» с пружиной
struct PressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Главная кнопка: капсула цвета акцента с белым текстом
struct PrimaryCapsuleButtonStyle: ButtonStyle {
    @Environment(\.accent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .foregroundColor(.white)
            .padding(.horizontal, 20)
            .frame(height: 48)
            .frame(maxWidth: .infinity)
            .background(
                Capsule()
                    .fill(accent)
                    .shadow(color: accent.opacity(0.35), radius: 12, x: 0, y: 6)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Второстепенная кнопка: стеклянная капсула
struct SecondaryCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundColor(Palette.textPrimary)
            .padding(.horizontal, 20)
            .frame(height: 48)
            .frame(maxWidth: .infinity)
            .glass(cornerRadius: 24, shadow: false)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Размытие UIKit

struct VisualEffectBlur: UIViewRepresentable {
    var material: UIBlurEffect.Style

    func makeUIView(context: Context) -> UIVisualEffectView {
        UIVisualEffectView(effect: UIBlurEffect(style: material))
    }

    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {
        uiView.effect = UIBlurEffect(style: material)
    }
}

// MARK: - Форматирование

enum Formatters {
    /// 3:07 или 1:02:45
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// «1 ч 12 мин» или «12 мин»
    static func longDuration(_ seconds: Double) -> String {
        let total = Int(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return "\(hours) ч \(minutes) мин"
        }
        return "\(max(minutes, 1)) мин"
    }

    static func bytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    /// «1 трек», «3 трека», «12 треков»
    static func tracks(_ count: Int) -> String {
        "\(count) \(plural(count, one: "трек", few: "трека", many: "треков"))"
    }

    static func plural(_ count: Int, one: String, few: String, many: String) -> String {
        let mod10 = count % 10
        let mod100 = count % 100
        if mod10 == 1 && mod100 != 11 { return one }
        if (2...4).contains(mod10) && !(12...14).contains(mod100) { return few }
        return many
    }
}
