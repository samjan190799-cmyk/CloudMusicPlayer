import AppIntents
import SwiftUI
import WidgetKit

// Общее для виджета и карточки Shazam. Дизайн приложения в расширение не входит, поэтому цвета здесь свои —
// те же, что в `Palette`

struct WidgetLook {
    let text: Color
    let secondary: Color
    let background: Color
    /// Подложка кнопок и плиток
    let fill: Color
    let accent: Color
    /// Значок на акценте
    let onAccent: Color
    /// Экран «Домой» окрашен (iOS 18) или прозрачен (iOS 26): от цветов остаётся одна прозрачность
    let isTinted: Bool

    init(_ scheme: ColorScheme, accent: SharedAccent, isTinted: Bool = false) {
        let isDark = scheme == .dark || isTinted
        self.isTinted = isTinted
        text = isDark ? Color(red: 0.96, green: 0.965, blue: 0.98) : Color(red: 0.09, green: 0.095, blue: 0.12)
        secondary = isDark ? Color(red: 0.70, green: 0.71, blue: 0.78) : Color(red: 0.295, green: 0.302, blue: 0.361)
        background = isDark ? Color(red: 0.012, green: 0.012, blue: 0.02) : .white
        fill = isDark ? Color.white.opacity(0.13) : Color(red: 0.944, green: 0.944, blue: 0.954)
        let parts = isDark ? accent.dark : accent.light
        let color = parts.count == 3 ? Color(red: parts[0], green: parts[1], blue: parts[2]) : .pink
        self.accent = isTinted ? Color.white.opacity(0.28) : color
        onAccent = .white
    }
}

// MARK: - Обложка

struct WidgetCover: View {
    let image: UIImage?
    /// Из чего рисовать, если картинки нет: в приложении у этой песни такая же
    let seed: String
    let title: String
    let side: CGFloat
    var symbol: String? = nil
    var isTinted = false

    var body: some View {
        Group {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .inFullColor()
                    .scaledToFill()
            } else if isTinted {
                Image(systemName: symbol ?? "music.note")
                    .font(.system(size: side * 0.36, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: side, height: side)
                    .background(Color.white.opacity(0.18))
            } else {
                GeneratedCover(seed: seed, title: title, symbol: symbol, showsTitle: false)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.17, style: .continuous))
        .accessibilityHidden(true)
    }
}

private extension Image {
    /// На окрашенном экране «Домой» обложка остаётся цветной
    @ViewBuilder
    func inFullColor() -> some View {
        if #available(iOS 18.0, *) {
            widgetAccentedRenderingMode(.fullColor)
        } else {
            self
        }
    }
}

// MARK: - Звуковая волна

/// Столбики, которые пляшут, пока звучит музыка. Рисовать кадр за кадром виджетам нельзя, зато секундомеры iOS ведёт
/// сама, а в шрифте CloudBars (`Tools/WidgetFont`) вместо цифр — столбики разной высоты. Начало у каждого секундомера
/// своё, поэтому меняются они по очереди, и волна бежит
struct SoundBars: View {
    let count: Int
    let height: CGFloat
    let since: Date
    let until: Date

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                Text(timerInterval: start(index)...max(since, until), countsDown: false)
                    .font(.custom("CloudBars", fixedSize: height))
                    .multilineTextAlignment(.trailing)
                    .lineLimit(1)
                    // Нужна только последняя цифра, остальные — за левым краем
                    .frame(width: height * 2.7, alignment: .trailing)
                    .frame(width: height * 0.33, height: height, alignment: .trailing)
                    .clipped()
            }
        }
        .accessibilityHidden(true)
    }

    /// Соседние столбики сдвинуты на 3–4 цифры и на долю секунды: одинаковыми рядом они не бывают
    private func start(_ index: Int) -> Date {
        since.addingTimeInterval(-Double(index) * 3.37 - 1)
    }
}

// MARK: - Кнопки

/// Значок на круглой подложке
struct RoundIcon: View {
    let icon: String
    let side: CGFloat
    let color: Color
    let fill: Color
    var scale: CGFloat = 0.42

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: side * scale, weight: .bold))
            .foregroundColor(color)
            .frame(width: side, height: side)
            .background(Circle().fill(fill))
            .contentShape(Circle())
    }
}

/// Кнопка-капсула с подписью
struct CapsuleLabel: View {
    let title: String
    let icon: String
    let color: Color
    let fill: Color

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
            Text(title)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundColor(color)
        .frame(maxWidth: .infinity, minHeight: 40)
        .background(Capsule().fill(fill))
        .contentShape(Capsule())
    }
}

/// Кнопка с двумя состояниями. Меняется сразу, как нажали, — не дожидаясь, пока приложение сделает своё
@available(iOS 17.0, *)
struct IconToggleStyle: ToggleStyle {
    let on: String
    let off: String
    var size: CGFloat = 18
    let onColor: Color
    let offColor: Color
    /// Круглая подложка: сторона и цвет
    var disc: (side: CGFloat, color: Color)? = nil
    var place = IconPlace()

    func makeBody(configuration: Configuration) -> some View {
        Image(systemName: configuration.isOn ? on : off)
            .font(.system(size: size, weight: .bold))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: configuration.isOn)
            .foregroundStyle(configuration.isOn ? onColor : offColor)
            .frame(width: disc?.side, height: disc?.side)
            .background(Circle().fill(disc?.color ?? .clear))
            .modifier(disc == nil ? place : IconPlace(width: disc?.side))
    }
}

/// Место под значок без подложки. Нажимается всё место, а не один значок: касание чуть мимо открыло бы приложение
struct IconPlace: ViewModifier {
    /// nil — сколько есть
    var width: CGFloat? = nil
    var alignment = Alignment.center

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: width ?? .infinity, minHeight: 34, alignment: alignment)
            .contentShape(Rectangle())
    }
}
