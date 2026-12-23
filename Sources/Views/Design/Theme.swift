import SwiftUI
import UIKit

// MARK: - Дизайн-система «Пастель»
//
// Светлая и тёмная темы на одних токенах: каждый цвет `Palette` сам меняется вместе с темой.
// Светлый воздушный фон с мягкими пятнами (мята, лаванда, пудра), матовое стекло вместо плашек,
// крупные скругления и округлые заголовки. Цвет каждой страницы альбома, плейлиста и плеера
// берётся из её обложки (`ArtworkPalette`), поэтому у каждого трека — свой экран.

/// Цвет, который сам меняется вместе с темой (светлая / тёмная)
func adaptiveColor(light: UIColor, dark: UIColor) -> Color {
    Color(UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light })
}

private func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> UIColor {
    UIColor(red: red, green: green, blue: blue, alpha: alpha)
}

enum Palette {
    /// Основа фона (под пастельными пятнами)
    // Тёмная тема — почти чёрная (OLED): раньше фон был тёмно-серым, «недостаточно тёмным»
    static let background = adaptiveColor(light: rgb(0.957, 0.960, 0.976), dark: rgb(0.012, 0.012, 0.02))
    /// Непрозрачная поверхность (листы, баннеры)
    static let backgroundRaised = adaptiveColor(light: .white, dark: rgb(0.065, 0.067, 0.085))
    /// Стекло карточек поверх фона
    static let surface = adaptiveColor(light: UIColor(white: 1, alpha: 0.62), dark: UIColor(white: 1, alpha: 0.055))
    /// Плотная поверхность: поля, второстепенные кнопки, чипы
    static let surfaceStrong = adaptiveColor(light: UIColor(white: 1, alpha: 0.9), dark: rgb(0.115, 0.118, 0.145))
    /// Подложка выделенного: текущий трек в списке, невыбранный чип
    static let highlight = adaptiveColor(light: UIColor(white: 1, alpha: 0.72), dark: UIColor(white: 1, alpha: 0.075))
    /// Тонкие разделители
    static let stroke = adaptiveColor(light: UIColor(white: 0, alpha: 0.07), dark: UIColor(white: 1, alpha: 0.075))
    /// Светлая кромка стекла
    static let glassEdge = adaptiveColor(light: UIColor(white: 1, alpha: 0.85), dark: UIColor(white: 1, alpha: 0.09))
    /// Вуаль стекла поверх размытия
    static let glassFill = adaptiveColor(light: UIColor(white: 1, alpha: 0.42), dark: UIColor(white: 1, alpha: 0.025))
    /// Мягкая тень под стеклом
    static let shadow = adaptiveColor(light: rgb(0.22, 0.24, 0.38, 0.12), dark: UIColor(white: 0, alpha: 0.45))

    static let textPrimary = adaptiveColor(light: rgb(0.09, 0.095, 0.12), dark: rgb(0.96, 0.965, 0.98))
    static let textSecondary = adaptiveColor(light: rgb(0.36, 0.37, 0.44), dark: rgb(0.70, 0.71, 0.78))
    static let textTertiary = adaptiveColor(light: rgb(0.58, 0.60, 0.67), dark: rgb(0.48, 0.50, 0.58))

    static let danger = adaptiveColor(light: rgb(0.86, 0.25, 0.29), dark: rgb(1.0, 0.42, 0.45))
    static let success = adaptiveColor(light: rgb(0.11, 0.62, 0.43), dark: rgb(0.30, 0.82, 0.60))

    // Пятна фона по умолчанию: пастель днём, глубокие тона ночью
    static let mint = adaptiveColor(light: rgb(0.74, 0.93, 0.89), dark: rgb(0.025, 0.12, 0.115))
    static let lavender = adaptiveColor(light: rgb(0.84, 0.80, 0.98), dark: rgb(0.09, 0.07, 0.2))
    static let blush = adaptiveColor(light: rgb(0.98, 0.86, 0.91), dark: rgb(0.15, 0.045, 0.11))
}

// MARK: - Тема оформления

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    static let storageKey = "appearanceMode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Как в системе"
        case .light: return "Светлая"
        case .dark: return "Тёмная"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }

    /// nil — следовать настройке iPhone
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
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

    /// Достаточно глубокие оттенки: на них читается белый текст; в тёмной теме — чуть светлее
    var color: Color {
        switch self {
        case .coral: return adaptiveColor(light: rgb(0.90, 0.42, 0.36), dark: rgb(0.94, 0.48, 0.41))
        case .violet: return adaptiveColor(light: rgb(0.49, 0.40, 0.90), dark: rgb(0.58, 0.50, 0.96))
        case .mint: return adaptiveColor(light: rgb(0.13, 0.62, 0.52), dark: rgb(0.20, 0.70, 0.58))
        case .sky: return adaptiveColor(light: rgb(0.20, 0.52, 0.92), dark: rgb(0.30, 0.60, 0.97))
        case .amber: return adaptiveColor(light: rgb(0.86, 0.56, 0.12), dark: rgb(0.92, 0.64, 0.24))
        case .rose: return adaptiveColor(light: rgb(0.88, 0.32, 0.52), dark: rgb(0.92, 0.42, 0.60))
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

/// Тема приложения: акцент, tint и светлая/тёмная схема. Вешается на корень и на каждый лист.
struct ThemedModifier: ViewModifier {
    @AppStorage(AccentTheme.storageKey) private var accentRaw = AccentTheme.coral.rawValue
    @AppStorage(AppearanceMode.storageKey) private var appearanceRaw = AppearanceMode.system.rawValue

    func body(content: Content) -> some View {
        let accent = (AccentTheme(rawValue: accentRaw) ?? .coral).color
        let mode = AppearanceMode(rawValue: appearanceRaw) ?? .system
        return content
            .environment(\.accent, accent)
            .tint(accent)
            .preferredColorScheme(mode.colorScheme)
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

    @Environment(\.colorScheme) private var colorScheme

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
                    // Ночью пятна вдвое слабее — фон остаётся почти чёрным
                    colors: [color.opacity(colorScheme == .dark ? 0.45 : 0.85), color.opacity(0)],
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

/// Матовое стекло: размытие, белая вуаль и светлая кромка.
/// Тень — только у того, что парит над экраном (таб-бар, мини-плеер, уведомления): карточки на странице
/// плоские — их отделяют стекло и кромка, а стопка карточек с тенями сливалась в серые разводы
private struct GlassModifier: ViewModifier {
    let cornerRadius: CGFloat
    var tint: Color? = nil
    var shadow: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            .background(
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(shape.fill(Palette.glassFill))
                    .overlay(shape.fill((tint ?? Color.clear).opacity(0.22)))
                    .shadow(color: shadow ? Palette.shadow : .clear, radius: 16, x: 0, y: 6)
            )
            .overlay(shape.strokeBorder(Palette.glassEdge, lineWidth: 0.8))
    }
}

extension View {
    /// Карточка из матового стекла. `shadow: true` — для плавающих панелей поверх экрана
    func glass(cornerRadius: CGFloat = Metrics.cardRadius, tint: Color? = nil, shadow: Bool = false) -> some View {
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

    /// Скрывает системную навигационную панель на корневых экранах вкладок.
    /// `floatingPanels` — отступ снизу под таб-бар и мини-плеер (см. `FloatingPanelsInset`)
    func hiddenNavigationBar(floatingPanels: Bool = true) -> some View {
        toolbar(.hidden, for: .navigationBar)
            .modifier(FloatingPanelsInset(enabled: floatingPanels))
    }

    /// Навигационная панель вложенных экранов: прозрачная, при прокрутке — матовая
    func appNavigationBar(title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .modifier(FloatingPanelsInset(enabled: true))
    }
}

/// Отступ снизу под плавающие таб-бар и мини-плеер — внутри NavigationStack.
/// Вставку снаружи (в ContentView) NavigationStack на новых iOS внутрь не передаёт:
/// последние строки уходили под плеер и не докручивались.
struct FloatingPanelsInset: ViewModifier {
    let enabled: Bool
    @ObservedObject private var status = PlaybackStatus.shared

    func body(content: Content) -> some View {
        if enabled {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear
                    .frame(height: ContentView.floatingPanelsHeight(hasTrack: status.hasTrack))
                    .allowsHitTesting(false)
            }
        } else {
            content
        }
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
        guard seconds.isFinite, seconds > 0 else { return "1 мин" }
        let total = Int(min(seconds, 1_000_000_000))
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
