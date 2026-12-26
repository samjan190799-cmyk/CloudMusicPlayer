import SwiftUI
import UIKit

// Обложка для песни без картинки. Её рисуют и приложение, и виджет — поэтому файл лежит здесь

/// Стабильный хеш: `String.hashValue` меняется от запуска к запуску
enum StableHash {
    static func value(_ string: String) -> UInt64 {
        var hash: UInt64 = 5381
        for scalar in string.unicodeScalars {
            hash = (hash &* 33) &+ UInt64(scalar.value)
        }
        return hash
    }
}

/// Приглушённые «постерные» палитры для треков без обложки.
/// Каждый трек получает свою, стабильную между запусками.
enum GeneratedArtwork {
    struct Style {
        let top: Color
        let bottom: Color
        let orb: Color
        let orb2: Color
        /// Положение «солнц» (доли стороны)
        let orbPosition: CGPoint
        let orb2Position: CGPoint
    }

    /// (верх, низ, «солнце», второе «солнце») — пастель средней яркости, белый текст читается
    private static let palettes: [(Color, Color, Color, Color)] = [
        // сирень
        (Color(red: 0.62, green: 0.58, blue: 0.86), Color(red: 0.42, green: 0.38, blue: 0.70), Color(red: 0.98, green: 0.78, blue: 0.86), Color(red: 0.70, green: 0.84, blue: 0.98)),
        // море
        (Color(red: 0.46, green: 0.74, blue: 0.80), Color(red: 0.26, green: 0.50, blue: 0.62), Color(red: 0.86, green: 0.97, blue: 0.90), Color(red: 0.62, green: 0.74, blue: 0.98)),
        // мята
        (Color(red: 0.52, green: 0.80, blue: 0.70), Color(red: 0.28, green: 0.56, blue: 0.50), Color(red: 0.97, green: 0.95, blue: 0.74), Color(red: 0.70, green: 0.92, blue: 0.84)),
        // персик
        (Color(red: 0.96, green: 0.70, blue: 0.60), Color(red: 0.80, green: 0.46, blue: 0.46), Color(red: 1.00, green: 0.90, blue: 0.70), Color(red: 0.98, green: 0.66, blue: 0.74)),
        // пудра
        (Color(red: 0.92, green: 0.64, blue: 0.76), Color(red: 0.68, green: 0.40, blue: 0.60), Color(red: 1.00, green: 0.86, blue: 0.86), Color(red: 0.78, green: 0.70, blue: 0.98)),
        // песок
        (Color(red: 0.88, green: 0.76, blue: 0.58), Color(red: 0.66, green: 0.52, blue: 0.40), Color(red: 1.00, green: 0.94, blue: 0.76), Color(red: 0.96, green: 0.74, blue: 0.62)),
        // небо
        (Color(red: 0.58, green: 0.72, blue: 0.94), Color(red: 0.34, green: 0.48, blue: 0.80), Color(red: 0.90, green: 0.94, blue: 1.00), Color(red: 0.96, green: 0.78, blue: 0.88)),
        // олива
        (Color(red: 0.70, green: 0.78, blue: 0.56), Color(red: 0.46, green: 0.56, blue: 0.36), Color(red: 0.98, green: 0.94, blue: 0.70), Color(red: 0.66, green: 0.86, blue: 0.70))
    ]

    static func style(for seed: String) -> Style {
        let hash = StableHash.value(seed)
        let palette = palettes[Int(hash % UInt64(palettes.count))]
        // Положение «солнц» тоже зависит от трека — обложки не повторяются
        let a = CGFloat((hash >> 8) % 100) / 100
        let b = CGFloat((hash >> 16) % 100) / 100
        let c = CGFloat((hash >> 24) % 100) / 100
        let d = CGFloat((hash >> 32) % 100) / 100
        return Style(
            top: palette.0,
            bottom: palette.1,
            orb: palette.2,
            orb2: palette.3,
            orbPosition: CGPoint(x: 0.2 + a * 0.6, y: 0.15 + b * 0.35),
            orb2Position: CGPoint(x: 0.15 + c * 0.7, y: 0.6 + d * 0.3)
        )
    }

    /// Пара цветов (светлый, тёмный) — для свечения и подложек
    static func colors(for seed: String) -> (Color, Color) {
        let current = Self.style(for: seed)
        return (current.top, current.bottom)
    }

    static func baseUIColor(for seed: String) -> UIColor {
        UIColor(Self.style(for: seed).top)
    }
}

/// Обложка-постер для трека без картинки: мягкие «солнца» на приглушённом фоне и название
struct GeneratedCover: View {
    let seed: String
    let title: String
    var symbol: String? = nil
    /// Название на крупной обложке (в плеере во весь экран — без него: название и так ниже)
    var showsTitle: Bool = true

    var body: some View {
        let style = GeneratedArtwork.style(for: seed)
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let side = min(width, height)

            ZStack {
                LinearGradient(colors: [style.top, style.bottom], startPoint: .top, endPoint: .bottom)

                Circle()
                    .fill(RadialGradient(colors: [style.orb.opacity(0.85), style.orb.opacity(0)], center: .center, startRadius: 0, endRadius: side * 0.55))
                    .frame(width: side * 1.1, height: side * 1.1)
                    .position(x: width * style.orbPosition.x, y: height * style.orbPosition.y)

                Circle()
                    .fill(RadialGradient(colors: [style.orb2.opacity(0.6), style.orb2.opacity(0)], center: .center, startRadius: 0, endRadius: side * 0.5))
                    .frame(width: side, height: side)
                    .position(x: width * style.orb2Position.x, y: height * style.orb2Position.y)

                if let symbol = symbol {
                    Image(systemName: symbol)
                        .font(.system(size: side * 0.32, weight: .semibold))
                        .foregroundColor(.white.opacity(0.92))
                        .shadow(color: Color.black.opacity(0.15), radius: 3, x: 0, y: 1)
                } else if side >= 96 && showsTitle {
                    // Крупная обложка — как постер: название в нижнем углу
                    VStack(alignment: .leading, spacing: 0) {
                        Spacer(minLength: 0)
                        Text(cleanTitle)
                            .font(.system(size: max(side * 0.105, 11), weight: .bold))
                            .foregroundColor(.white.opacity(0.96))
                            .shadow(color: Color.black.opacity(0.18), radius: 4, x: 0, y: 1)
                            .lineLimit(3)
                            .minimumScaleFactor(0.7)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(side * 0.09)
                    .frame(width: width, height: height, alignment: .bottomLeading)
                } else {
                    Text(initial)
                        .font(.system(size: side * 0.38, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.94))
                        .shadow(color: Color.black.opacity(0.15), radius: 3, x: 0, y: 1)
                        .minimumScaleFactor(0.5)
                }
            }
            .frame(width: width, height: height)
            .clipped()
        }
    }

    /// Название на обложке без картинки: из имени файла «Исполнитель - Название» — только песня
    private var cleanTitle: String {
        var trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for separator in [" - ", " — ", " – "] {
            guard let range = trimmed.range(of: separator) else { continue }
            let song = trimmed[range.upperBound...].trimmingCharacters(in: .whitespaces)
            if !song.isEmpty { trimmed = song }
            break
        }
        return trimmed.isEmpty ? "Без названия" : trimmed
    }

    private var initial: String {
        let letter = cleanTitle
            .first(where: { $0.isLetter || $0.isNumber })
        return letter.map { String($0).uppercased() } ?? "♪"
    }
}
