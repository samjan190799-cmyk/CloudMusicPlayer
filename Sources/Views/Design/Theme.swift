import SwiftUI
import UIKit

// MARK: - Дизайн-система «Пастель»
//
// Светлая и тёмная темы на одних токенах: каждый цвет `Palette` сам меняется вместе с темой.
// Фон однотонный: белый днём, почти чёрный ночью. Крупные скругления и округлые заголовки.
// Днём объём дают ровная серая заливка и белые плавающие панели с тенью, ночью — матовое стекло.
// Цвет приходит из обложек (`ArtworkPalette`), поэтому у каждого трека — свой экран.

/// Цвет, который сам меняется вместе с темой (светлая / тёмная)
func adaptiveColor(light: UIColor, dark: UIColor) -> Color {
    Color(UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light })
}

private func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> UIColor {
    UIColor(red: red, green: green, blue: blue, alpha: alpha)
}

/// Дневная серая заливка. Полупрозрачная, поэтому видна и на белой странице, и на карточке в цвет обложки
private let dayFill = rgb(0.463, 0.463, 0.502, 0.12)

enum Palette {
    /// Фон приложения: однотонный, без цветных пятен. Светлая тема — белый, тёмная — почти чёрный (OLED)
    static let background = adaptiveColor(light: .white, dark: rgb(0.012, 0.012, 0.02))
    /// Непрозрачная поверхность (листы, баннеры)
    static let backgroundRaised = adaptiveColor(light: .white, dark: rgb(0.065, 0.067, 0.085))
    /// Плитка, поле или кнопка внутри карточки: днём — белая на серой карточке
    static let surface = adaptiveColor(light: .white, dark: UIColor(white: 1, alpha: 0.075))
    /// Кнопки и строки прямо на странице: днём — серые, белые на белом фоне не видны
    static let surfaceStrong = adaptiveColor(light: dayFill, dark: rgb(0.115, 0.118, 0.145))
    /// Невыбранный чип, заглушки загрузки, подложка текущего трека, пока цвет его обложки не найден
    static let highlight = adaptiveColor(light: dayFill, dark: UIColor(white: 1, alpha: 0.075))
    /// Тонкие разделители
    static let stroke = adaptiveColor(light: UIColor(white: 0, alpha: 0.07), dark: UIColor(white: 1, alpha: 0.075))
    /// Кромка карточек и чипов: ночью — светлая, днём её нет, хватает заливки
    static let glassEdge = adaptiveColor(light: .clear, dark: UIColor(white: 1, alpha: 0.09))
    /// Кант круглых фото исполнителей: отделяет фото от цветного ореола
    static let avatarRing = adaptiveColor(light: .white, dark: UIColor(white: 1, alpha: 0.09))
    /// Заливка карточек: днём — ровный светло-серый, ночью — вуаль поверх размытия
    static let glassFill = adaptiveColor(light: rgb(0.961, 0.961, 0.969), dark: UIColor(white: 1, alpha: 0.025))
    /// Тень под обложками
    static let shadow = adaptiveColor(light: rgb(0.22, 0.24, 0.38, 0.12), dark: UIColor(white: 0, alpha: 0.45))

    // Плавающие панели (таб-бар, мини-плеер, уведомления): днём белые с тенью, ночью — то же стекло
    static let panelFill = adaptiveColor(light: UIColor(white: 1, alpha: 0.92), dark: UIColor(white: 1, alpha: 0.025))
    static let panelEdge = adaptiveColor(light: UIColor(white: 0, alpha: 0.05), dark: UIColor(white: 1, alpha: 0.09))
    static let panelShadow = adaptiveColor(light: rgb(0.06, 0.07, 0.11, 0.15), dark: UIColor(white: 0, alpha: 0.45))
    /// Короткая тень у самого края — без неё белая панель на белом фоне расплывается
    static let panelContactShadow = adaptiveColor(light: rgb(0.06, 0.07, 0.11, 0.07), dark: .clear)

    // Днём контраст всех трёх — не ниже 4,5:1 и на белом фоне, и на серых полях и карточках
    static let textPrimary = adaptiveColor(light: rgb(0.09, 0.095, 0.12), dark: rgb(0.96, 0.965, 0.98))
    static let textSecondary = adaptiveColor(light: rgb(0.295, 0.302, 0.361), dark: rgb(0.70, 0.71, 0.78))
    static let textTertiary = adaptiveColor(light: rgb(0.41, 0.418, 0.475), dark: rgb(0.48, 0.50, 0.58))
    /// Кнопка, которую сейчас нельзя нажать (на ней белый значок)
    static let disabled = adaptiveColor(light: rgb(0.76, 0.77, 0.80), dark: rgb(0.48, 0.50, 0.58))

    static let danger = adaptiveColor(light: rgb(0.86, 0.25, 0.29), dark: rgb(1.0, 0.42, 0.45))
    static let success = adaptiveColor(light: rgb(0.11, 0.62, 0.43), dark: rgb(0.30, 0.82, 0.60))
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
    private var tones: (light: UIColor, dark: UIColor) {
        switch self {
        case .coral: return (rgb(0.875, 0.318, 0.251), rgb(0.94, 0.48, 0.41))
        case .violet: return (rgb(0.49, 0.40, 0.90), rgb(0.58, 0.50, 0.96))
        case .mint: return (rgb(0.13, 0.62, 0.52), rgb(0.20, 0.70, 0.58))
        case .sky: return (rgb(0.20, 0.52, 0.92), rgb(0.30, 0.60, 0.97))
        case .amber: return (rgb(0.86, 0.56, 0.12), rgb(0.92, 0.64, 0.24))
        case .rose: return (rgb(0.88, 0.32, 0.52), rgb(0.92, 0.42, 0.60))
        }
    }

    var color: Color {
        adaptiveColor(light: tones.light, dark: tones.dark)
    }

    /// Выбранный в настройках
    static var current: AccentTheme {
        UserDefaults.standard.string(forKey: storageKey).flatMap(AccentTheme.init) ?? .coral
    }

    /// Он же для виджета и карточки Shazam: настройки приложения им не видны
    var shared: SharedAccent {
        func parts(_ color: UIColor) -> [Double] {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: nil)
            return [red, green, blue].map { Double($0) }
        }
        return SharedAccent(light: parts(tones.light), dark: parts(tones.dark))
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

extension ColorScheme {
    /// Цвет выбранного (вкладка, чип, плитка): днём — чёрный, чтобы яркой на экране
    /// оставалась одна главная кнопка, ночью — акцент. Текст на нём белый
    func selection(_ accent: Color) -> Color {
        self == .dark ? accent : Palette.textPrimary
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

/// Однотонный фон приложения: белый в светлой теме, тёмный в тёмной. Без цветных пятен.
/// Параметры `glow` и `palette` оставлены для совместимости со страницами альбомов, плейлистов и каналов, но фон они не красят.
struct AppBackground: View {
    var glow: Color? = nil
    var palette: ArtworkPalette? = nil

    var body: some View {
        Palette.background
            .ignoresSafeArea()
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

/// Ночью — матовое стекло: размытие, вуаль и светлая кромка. Днём размывать нечего (фон белый,
/// и стекло выходило грязно-серым), поэтому карточки и поля залиты ровным серым, а панели — белые.
/// Тень — только у того, что парит над экраном (таб-бар, мини-плеер, уведомления): карточки на странице
/// плоские, стопка карточек с тенями сливалась в серые разводы
private struct GlassModifier: ViewModifier {
    enum Role {
        /// Карточка на странице
        case card
        /// Поле или второстепенная кнопка на странице — днём чуть темнее карточки
        case control
        /// Плавающая панель поверх содержимого
        case floating
    }

    let cornerRadius: CGFloat
    var tint: Color? = nil
    var role: Role = .card

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            .background(backdrop(shape))
            .overlay(shape.strokeBorder(role == .floating ? Palette.panelEdge : Palette.glassEdge, lineWidth: 0.8))
    }

    @ViewBuilder
    private func backdrop(_ shape: RoundedRectangle) -> some View {
        if role == .floating {
            frosted(shape, fill: Palette.panelFill)
                .shadow(color: Palette.panelContactShadow, radius: 1.5, x: 0, y: 1)
                .shadow(color: Palette.panelShadow, radius: 18, x: 0, y: 10)
        } else if colorScheme == .dark {
            frosted(shape, fill: Palette.glassFill)
        } else if let tint = tint {
            // Карточка в цвет обложки: пастель по белому, по серому она выглядела бы грязной
            shape
                .fill(Color.white)
                .overlay(shape.fill(tint.opacity(0.4)))
        } else {
            shape.fill(role == .control ? Palette.highlight : Palette.glassFill)
        }
    }

    private func frosted(_ shape: RoundedRectangle, fill: Color) -> some View {
        shape
            .fill(.ultraThinMaterial)
            .overlay(shape.fill(fill))
            .overlay(shape.fill((tint ?? Color.clear).opacity(0.22)))
    }
}

extension View {
    /// Карточка на странице. `shadow: true` — для плавающих панелей поверх экрана
    func glass(cornerRadius: CGFloat = Metrics.cardRadius, tint: Color? = nil, shadow: Bool = false) -> some View {
        modifier(GlassModifier(cornerRadius: cornerRadius, tint: tint, role: shadow ? .floating : .card))
    }

    /// Поле ввода или второстепенная кнопка прямо на странице (внутри карточки — `Palette.surface`)
    func controlBackground(cornerRadius: CGFloat) -> some View {
        modifier(GlassModifier(cornerRadius: cornerRadius, role: .control))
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

/// Второстепенная кнопка: серая капсула днём, стеклянная ночью
struct SecondaryCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundColor(Palette.textPrimary)
            .padding(.horizontal, 20)
            .frame(height: 48)
            .frame(maxWidth: .infinity)
            .controlBackground(cornerRadius: 24)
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

    /// «только что», «5 минут назад», «вчера»
    static func ago(_ date: Date, now: Date = Date()) -> String {
        guard now.timeIntervalSince(date) >= 60 else { return "только что" }
        return relative.localizedString(for: date, relativeTo: now)
    }

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateTimeStyle = .named
        return formatter
    }()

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
