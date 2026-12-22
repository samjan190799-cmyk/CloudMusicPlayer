import SwiftUI

/// Рисунок сюрприза для Canvas. Без состояния: всё — функция времени.
/// `a` — секунды с появления, `q` — с нажатия на подарок (тряска перед открытием), `o` — с открытия
enum SurpriseScene {
    static func giftCenter(_ size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2, y: size.height * 0.44)
    }

    static func heartCenter(_ size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2, y: size.height * 0.42)
    }

    /// Через сколько секунд после открытия появляется текст
    static func textDelay(_ effect: SurpriseEffect) -> Double {
        switch effect {
        case .hearts: return 3.5
        case .confetti: return 1.1
        case .fireworks: return 1.6
        case .stars: return 3.0
        }
    }

    static func glow(_ effect: SurpriseEffect) -> Color {
        switch effect {
        case .hearts: return Color(red: 1.0, green: 0.33, blue: 0.55)
        case .confetti: return Color(red: 1.0, green: 0.72, blue: 0.30)
        case .fireworks: return Color(red: 0.45, green: 0.55, blue: 1.0)
        case .stars: return Color(red: 0.66, green: 0.58, blue: 1.0)
        }
    }

    static func palette(_ effect: SurpriseEffect) -> [Color] {
        switch effect {
        case .hearts:
            return [Color(red: 1.0, green: 0.36, blue: 0.56), Color(red: 1.0, green: 0.55, blue: 0.70),
                    Color(red: 1.0, green: 0.78, blue: 0.86), Color(red: 0.93, green: 0.22, blue: 0.40)]
        case .stars:
            return [Color(red: 0.62, green: 0.55, blue: 1.0), Color(red: 0.45, green: 0.62, blue: 1.0),
                    Color(red: 0.95, green: 0.62, blue: 0.95), Color(red: 0.55, green: 0.85, blue: 1.0)]
        case .confetti, .fireworks:
            return [Color(red: 1.0, green: 0.42, blue: 0.62), Color(red: 1.0, green: 0.80, blue: 0.30),
                    Color(red: 0.40, green: 0.90, blue: 0.75), Color(red: 0.45, green: 0.70, blue: 1.0),
                    Color(red: 0.78, green: 0.58, blue: 1.0), Color(red: 1.0, green: 0.60, blue: 0.35)]
        }
    }

    static func draw(_ context: GraphicsContext, size: CGSize, effect: SurpriseEffect,
                     a: Double, q: Double?, o: Double?, dense: Bool) {
        ambient(context, size, a, effect)
        if o == nil || (o ?? 0) < 0.45 {
            intro(context, size, a, q, fade: o.map { max(0, 1 - $0 / 0.45) } ?? 1, effect: effect)
        }
        guard let o = o else { return }
        switch effect {
        case .hearts: hearts(context, size, o, dense: dense)
        case .confetti: confetti(context, size, o, dense: dense)
        case .fireworks: fireworks(context, size, o, dense: dense)
        case .stars: stars(context, size, o, dense: dense)
        }
        opening(context, size, o, effect: effect, dense: dense)
    }

    // MARK: Общее

    /// Мягкие пятна света и мерцающая пыль — всё время
    private static func ambient(_ context: GraphicsContext, _ size: CGSize, _ a: Double, _ effect: SurpriseEffect) {
        let colors = palette(effect)
        for i in 0..<10 {
            let radius = CGFloat(50 + 80 * rnd(i, 1))
            let point = CGPoint(x: (rnd(i, 2) + 0.04 * sin(a * 0.21 + Double(i))) * size.width,
                                y: (rnd(i, 3) + 0.04 * cos(a * 0.17 + Double(i) * 1.3)) * size.height)
            let color = colors[i % colors.count]
            context.fill(circle(point, radius),
                         with: .radialGradient(Gradient(colors: [color.opacity(0.16), color.opacity(0)]),
                                               center: point, startRadius: 0, endRadius: radius))
        }
        for i in 0..<40 {
            var c = context
            c.opacity = 0.12 + 0.45 * abs(sin(a * (0.6 + rnd(i, 5)) + Double(i)))
            let point = CGPoint(x: rnd(i, 6) * size.width, y: rnd(i, 7) * size.height)
            c.fill(circle(point, CGFloat(0.6 + rnd(i, 8) * 1.1)), with: .color(.white))
        }
    }

    /// До открытия: свечение под подарком, расходящиеся кольца, искры по орбите
    private static func intro(_ context: GraphicsContext, _ size: CGSize, _ a: Double, _ q: Double?, fade: Double, effect: SurpriseEffect) {
        let center = giftCenter(size)
        let color = glow(effect)
        let boost = q.map { min(1, $0 / 0.5) } ?? 0
        let radius = CGFloat(150 * (1 + 0.06 * sin(a * 2.2)) * (1 + 0.5 * boost))
        var c = context
        c.opacity = fade
        c.fill(circle(center, radius),
               with: .radialGradient(Gradient(colors: [color.opacity(0.5 + 0.4 * boost), color.opacity(0)]),
                                     center: center, startRadius: 0, endRadius: radius))
        for k in 0..<2 {
            let p = (a + Double(k) * 0.8).truncatingRemainder(dividingBy: 1.6) / 1.6
            var ring = context
            ring.opacity = fade * (1 - p) * 0.45
            ring.stroke(circle(center, CGFloat(70 + 160 * p)), with: .color(color), lineWidth: 2)
        }
        let spin = a * 1.1 + (q ?? 0) * 7
        for i in 0..<10 {
            let angle = spin + 2 * Double.pi * Double(i) / 10
            let point = CGPoint(x: center.x + CGFloat(cos(angle) * 108), y: center.y + CGFloat(sin(angle) * 46) + 8)
            var glint = context
            glint.opacity = fade * (0.55 + 0.45 * sin(a * 3 + Double(i)))
            glint.fill(star(point, CGFloat(4 + 2.5 * sin(a * 2.5 + Double(i)))), with: .color(.white))
        }
    }

    /// Открытие: лучи, две ударные волны, взрыв частиц, вспышка
    private static func opening(_ context: GraphicsContext, _ size: CGSize, _ o: Double, effect: SurpriseEffect, dense: Bool) {
        let center = giftCenter(size)
        let colors = palette(effect)
        let far = Double(max(size.width, size.height))

        if o < 1.4 {
            let grow = easeOut(min(1, o / 0.5))
            for i in 0..<16 {
                let angle = 2 * Double.pi * Double(i) / 16 + 0.2
                let length = (220 + 520 * rnd(i, 21)) * grow
                let end = CGPoint(x: center.x + CGFloat(cos(angle) * length), y: center.y + CGFloat(sin(angle) * length))
                let side = CGFloat(10 + 10 * rnd(i, 22))
                let normal = CGPoint(x: CGFloat(-sin(angle)) * side, y: CGFloat(cos(angle)) * side)
                var ray = Path()
                ray.move(to: center)
                ray.addLine(to: CGPoint(x: end.x + normal.x, y: end.y + normal.y))
                ray.addLine(to: CGPoint(x: end.x - normal.x, y: end.y - normal.y))
                ray.closeSubpath()
                var c = context
                c.opacity = (1 - o / 1.4) * 0.45
                c.fill(ray, with: .linearGradient(Gradient(colors: [.white, .white.opacity(0)]), startPoint: center, endPoint: end))
            }
        }

        for (index, start) in [0.0, 0.18].enumerated() {
            let p = (o - start) / 1.0
            guard p > 0, p < 1 else { continue }
            var c = context
            c.opacity = (1 - p) * 0.8
            c.stroke(circle(center, CGFloat(easeOut(p) * far * 0.8)),
                     with: .color(index == 0 ? Color.white : glow(effect)), lineWidth: CGFloat(7 * (1 - p) + 1))
        }

        if o < 2.6 {
            let count = dense ? 110 : 50
            for j in 0..<count {
                let angle = 2 * Double.pi * rnd(j, 11)
                let speed = 260 + 420 * rnd(j, 12)
                let d = ballistic(CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed), o, k: 2.2, g: 240)
                dot(context, CGPoint(x: center.x + d.x, y: center.y + d.y), CGFloat(1.8 + 2.4 * rnd(j, 13)),
                    colors[j % colors.count], max(0, 1 - o / 2.6))
            }
            let symbol = context.resolve(Text(effect.emoji).font(.system(size: 30)))
            for j in 0..<14 {
                let angle = 2 * Double.pi * Double(j) / 14 + 0.3
                let d = ballistic(CGVector(dx: cos(angle) * 360, dy: sin(angle) * 360), o, k: 2.4, g: 160)
                var c = context
                c.opacity = max(0, 1 - o / 2.2)
                c.translateBy(x: center.x + d.x, y: center.y + d.y)
                c.rotate(by: .radians(o * (rnd(j, 14) - 0.5) * 4))
                c.draw(symbol, at: .zero)
            }
        }

        if o < 0.55 {
            var c = context
            c.opacity = 0.85 * (1 - o / 0.55)
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
        }
    }

    // MARK: Сердечки

    /// Искры слетаются в большое сердце, оно дважды бьётся и рассыпается; дальше — сердечки в три слоя
    private static func hearts(_ context: GraphicsContext, _ size: CGSize, _ o: Double, dense: Bool) {
        let center = heartCenter(size)
        let unit = Double(min(size.width, size.height)) * 0.018
        let colors = palette(.hearts)
        let beatStart = 2.3
        let release = 3.6
        let count = dense ? 72 : 40
        let far = Double(max(size.width, size.height)) * 0.75

        // Сердце-заливка, пока бьётся
        if o > 2.0 && o < release + 0.6 {
            let pulse = beat(o - beatStart)
            let alpha = min(1, (o - 2.0) / 0.4) * (o > release ? max(0, 1 - (o - release) / 0.6) : 1)
            let path = heartPath(center, unit * 0.94 * (1 + pulse))
            var c = context
            c.opacity = alpha
            c.fill(path, with: .radialGradient(Gradient(colors: [colors[1].opacity(0.55 + 2 * pulse), colors[3].opacity(0.12)]),
                                               center: center, startRadius: 0, endRadius: CGFloat(unit * 18)))
        }
        // После — мягкое большое сердце за текстом, медленно бьётся
        if o > release {
            let k = min(1, (o - release) / 1.5)
            let pulse = 0.035 * max(0, sin(o * 2 * Double.pi / 1.3))
            let path = heartPath(center, unit * 1.2 * (1 + pulse))
            var c = context
            c.opacity = 0.16 * k
            c.fill(path, with: .radialGradient(Gradient(colors: [colors[1], colors[3].opacity(0)]),
                                               center: center, startRadius: 0, endRadius: CGFloat(unit * 22)))
        }

        for i in 0..<count {
            let point = heartPoint(2 * Double.pi * Double(i) / Double(count))
            let target = CGPoint(x: center.x + CGFloat(point.x * unit), y: center.y + CGFloat(point.y * unit))
            let fromAngle = 2 * Double.pi * rnd(i, 31)
            let from = CGPoint(x: center.x + CGFloat(cos(fromAngle) * far), y: center.y + CGFloat(sin(fromAngle) * far))
            let t0 = 0.5 + 0.5 * rnd(i, 32)
            let t1 = t0 + 1.3 + 0.3 * rnd(i, 33)
            guard o > t0 else { continue }
            let color = i % 5 == 0 ? Color.white : colors[i % colors.count]
            if o < t1 {
                let u = easeInOut((o - t0) / (t1 - t0))
                let p = lerp(from, target, u)
                let back = lerp(from, target, easeInOut(max(0, (o - 0.09 - t0) / (t1 - t0))))
                var trail = Path()
                trail.move(to: back)
                trail.addLine(to: p)
                var c = context
                c.opacity = 0.5
                c.stroke(trail, with: .color(color), lineWidth: 2)
                dot(context, p, 2.6, color, 1)
            } else if o < release {
                let pulse = beat(o - beatStart)
                let p = CGPoint(x: center.x + (target.x - center.x) * CGFloat(1 + pulse),
                                y: center.y + (target.y - center.y) * CGFloat(1 + pulse))
                dot(context, p, CGFloat(3 + 6 * pulse), color, 1)
            } else {
                let r = o - release
                guard r < 1.3 else { continue }
                let dx = Double(target.x - center.x)
                let dy = Double(target.y - center.y)
                let length = max(1, (dx * dx + dy * dy).squareRoot())
                let p = CGPoint(x: target.x + CGFloat(dx / length * 260 * r), y: target.y + CGFloat(dy / length * 260 * r - 60 * r * r))
                dot(context, p, 3, color, 1 - r / 1.3)
            }
        }

        // Сердечки снизу вверх: дальние — мелкие и бледные, ближние — крупные и быстрые
        if o > 3.2 {
            let t = o - 3.2
            let appear = min(1, t / 1.0)
            let layers: [(count: Int, size: CGFloat, life: Double, alpha: Double)] = dense
                ? [(12, 16, 9, 0.35), (12, 24, 7, 0.65), (8, 34, 5, 0.95)]
                : [(5, 18, 9, 0.4), (5, 28, 6, 0.8)]
            let symbols = ["❤️", "💖", "💗", "💕"]
            for (layer, spec) in layers.enumerated() {
                let resolved = symbols.map { context.resolve(Text($0).font(.system(size: spec.size))) }
                for i in 0..<spec.count {
                    let id = layer * 100 + i
                    let life = spec.life * (0.85 + 0.3 * rnd(id, 1))
                    let begin = rnd(id, 2) * life * 0.8
                    guard t > begin else { continue }
                    let age = (t - begin).truncatingRemainder(dividingBy: life)
                    let p = age / life
                    var c = context
                    c.opacity = appear * spec.alpha * min(1, p * 6) * min(1, (1 - p) * 4)
                    c.translateBy(x: CGFloat(rnd(id, 3)) * size.width + CGFloat(sin(age * 1.3 + Double(i)) * 20),
                                  y: size.height + 40 - CGFloat(p) * (size.height + 100))
                    c.rotate(by: .radians(sin(age * 1.7 + Double(i)) * 0.25))
                    c.draw(resolved[id % resolved.count], at: .zero)
                }
            }
        }
    }

    /// «Тук-тук»: два удара за 0,9 секунды
    private static func beat(_ x: Double) -> Double {
        guard x > 0 else { return 0 }
        let phase = x.truncatingRemainder(dividingBy: 0.9)
        return 0.10 * exp(-pow((phase - 0.08) / 0.06, 2)) + 0.06 * exp(-pow((phase - 0.30) / 0.06, 2))
    }

    // MARK: Конфетти

    /// Две пушки в нижних углах: залпы вверх, конфетти кружатся и медленно падают; потом — лёгкий снегопад конфетти
    private static func confetti(_ context: GraphicsContext, _ size: CGSize, _ o: Double, dense: Bool) {
        let colors = palette(.confetti)
        let perSide = dense ? 60 : 24
        for (volley, start) in [0.05, 1.6, 6.5].enumerated() {
            let t = o - start
            guard t > 0, t < 6 else { continue }
            for side in 0..<2 {
                let origin = CGPoint(x: side == 0 ? -10 : size.width + 10, y: size.height + 10)
                for j in 0..<perSide {
                    let id = volley * 1000 + side * 500 + j
                    let angle = (side == 0 ? 1.0 : -1.0) * (0.12 + 0.5 * rnd(id, 1))
                    let speed = 950 + 550 * rnd(id, 2)
                    let d = ballistic(CGVector(dx: sin(angle) * speed, dy: -cos(angle) * speed), t, k: 2.2, g: 520)
                    let point = CGPoint(x: origin.x + d.x + CGFloat(sin(t * 4 + Double(id)) * 14 * min(1, t)), y: origin.y + d.y)
                    let alpha = t > 4.5 ? max(0, 1 - (t - 4.5) / 1.5) : 1
                    piece(context, point, id: id, age: t, color: colors[id % colors.count], alpha: alpha)
                }
            }
        }
        if o > 2.5 {
            let t = o - 2.5
            for i in 0..<(dense ? 40 : 16) {
                let life = 4 + rnd(i, 41) * 3
                let begin = rnd(i, 42) * life
                guard t > begin else { continue }
                let age = (t - begin).truncatingRemainder(dividingBy: life)
                let p = age / life
                let point = CGPoint(x: CGFloat(rnd(i, 43)) * size.width + CGFloat(sin(age * 2 + Double(i)) * 26),
                                    y: -20 + CGFloat(p) * (size.height + 40))
                piece(context, point, id: i + 5000, age: age, color: colors[i % colors.count], alpha: min(1, t / 1.5))
            }
        }
        // Искорки, вспыхивающие то тут, то там
        for i in 0..<8 {
            let cycle = (o + rnd(i, 51) * 2).truncatingRemainder(dividingBy: 2)
            guard cycle < 0.5 else { continue }
            let n = Int((o + rnd(i, 51) * 2) / 2)
            var c = context
            c.opacity = sin(cycle / 0.5 * Double.pi)
            c.fill(star(CGPoint(x: CGFloat(rnd(i * 7 + n, 52)) * size.width, y: CGFloat(rnd(i * 7 + n, 53)) * size.height * 0.8), 7),
                   with: .color(.white))
        }
    }

    /// Конфетти: прямоугольник, кружок или ленточка — кружится и переворачивается
    private static func piece(_ context: GraphicsContext, _ point: CGPoint, id: Int, age: Double, color: Color, alpha: Double) {
        var c = context
        c.opacity = alpha
        c.translateBy(x: point.x, y: point.y)
        c.rotate(by: .radians(age * (3 + rnd(id, 3) * 5)))
        c.scaleBy(x: CGFloat(max(0.15, abs(cos(age * 6 + Double(id))))), y: 1)
        switch id % 3 {
        case 0:
            c.fill(Path(roundedRect: CGRect(x: -4, y: -6.5, width: 8, height: 13), cornerRadius: 1.5), with: .color(color))
        case 1:
            c.fill(Path(ellipseIn: CGRect(x: -4, y: -4, width: 8, height: 8)), with: .color(color))
        default:
            var ribbon = Path()
            ribbon.move(to: CGPoint(x: -8, y: 0))
            ribbon.addCurve(to: CGPoint(x: 8, y: 0), control1: CGPoint(x: -3, y: -8), control2: CGPoint(x: 3, y: 8))
            c.stroke(ribbon, with: .color(color), lineWidth: 3)
        }
    }

    // MARK: Салют

    /// Ракеты со шлейфом взлетают и раскрываются: шар искр, каждый четвёртый — сердцем; в конце искры мерцают
    private static func fireworks(_ context: GraphicsContext, _ size: CGSize, _ o: Double, dense: Bool) {
        let colors = palette(.fireworks)
        let interval = 0.85
        let rocketTime = 0.9
        let sparkLife = 2.0
        let launched = Int(o / interval) + 1
        let sparks = dense ? 64 : 34
        for b in max(0, launched - 4)..<launched {
            let t = o - Double(b) * interval - 0.05
            guard t > 0 else { continue }
            let x = size.width * CGFloat(0.18 + 0.64 * rnd(b, 1))
            let top = size.height * CGFloat(0.14 + 0.32 * rnd(b, 2))
            if t < rocketTime {
                let u = easeOut(t / rocketTime)
                let y = size.height + 20 + (top - size.height - 20) * CGFloat(u)
                let tail = CGPoint(x: x, y: y + 70 * CGFloat(1 - u) + 20)
                var trail = Path()
                trail.move(to: tail)
                trail.addLine(to: CGPoint(x: x, y: y))
                context.stroke(trail, with: .linearGradient(Gradient(colors: [.white.opacity(0), .white]),
                                                            startPoint: tail, endPoint: CGPoint(x: x, y: y)), lineWidth: 2.5)
                dot(context, CGPoint(x: x, y: y), 2.6, .white, 1)
                continue
            }
            let bt = t - rocketTime
            guard bt < sparkLife else { continue }
            let first = colors[b % colors.count]
            let second = colors[(b + 2) % colors.count]
            let isHeart = b % 4 == 3
            if bt < 0.25 {
                let core = CGPoint(x: x, y: top)
                context.fill(circle(core, 70), with: .radialGradient(Gradient(colors: [.white.opacity(0.8 * (1 - bt / 0.25)), .white.opacity(0)]),
                                                                     center: core, startRadius: 0, endRadius: 70))
            }
            for j in 0..<sparks {
                let velocity: CGVector
                if isHeart {
                    let point = heartPoint(2 * Double.pi * Double(j) / Double(sparks))
                    velocity = CGVector(dx: point.x * 14, dy: point.y * 14)
                } else {
                    let angle = 2 * Double.pi * Double(j) / Double(sparks) + rnd(b, 3)
                    let speed = 180 + 90 * rnd(b * 97 + j, 4)
                    velocity = CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed)
                }
                let d = ballistic(velocity, bt, k: 1.8, g: 90)
                var alpha = 1 - bt / sparkLife
                if bt > sparkLife * 0.55 {
                    alpha *= 0.55 + 0.45 * sin(bt * 38 + Double(j))
                }
                dot(context, CGPoint(x: x + d.x, y: top + d.y), 2.3, j % 3 == 0 ? Color.white : (j % 2 == 0 ? first : second), max(0, alpha))
            }
        }
    }

    // MARK: Звёзды

    /// Медленно вращающееся небо, туманности, падающие звёзды и созвездие-сердце, которое рисуется линиями
    private static func stars(_ context: GraphicsContext, _ size: CGSize, _ o: Double, dense: Bool) {
        let colors = palette(.stars)
        let appear = min(1, o / 1.0)
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)

        for i in 0..<4 {
            let radius = CGFloat(160 + 90 * rnd(i, 61))
            let point = CGPoint(x: size.width * CGFloat(0.2 + 0.6 * rnd(i, 62) + 0.05 * sin(o * 0.2 + Double(i))),
                                y: size.height * CGFloat(0.15 + 0.7 * rnd(i, 63)))
            var c = context
            c.opacity = appear
            c.fill(circle(point, radius), with: .radialGradient(Gradient(colors: [colors[i].opacity(0.22), colors[i].opacity(0)]),
                                                                center: point, startRadius: 0, endRadius: radius))
        }

        for i in 0..<(dense ? 130 : 60) {
            let depth = rnd(i, 5)
            let bx = (rnd(i, 1) - 0.5) * Double(size.width) * 1.7
            let by = (rnd(i, 2) - 0.5) * Double(size.height) * 1.7
            let angle = o * (0.015 + 0.035 * depth)
            let point = CGPoint(x: middle.x + CGFloat(bx * cos(angle) - by * sin(angle)),
                                y: middle.y + CGFloat(bx * sin(angle) + by * cos(angle)))
            let twinkle = abs(sin(o * (0.8 + rnd(i, 4) * 1.8) + Double(i)))
            let alpha = appear * (0.25 + 0.75 * twinkle) * (0.4 + 0.6 * depth)
            if depth > 0.88 {
                var c = context
                c.opacity = alpha
                c.fill(star(point, CGFloat(3 + 3 * twinkle)), with: .color(.white))
            } else {
                var c = context
                c.opacity = alpha
                c.fill(circle(point, CGFloat(0.6 + 1.7 * depth)), with: .color(.white))
            }
        }

        // Падающие звёзды
        for lane in 0..<2 {
            let period = 1.8 + Double(lane) * 0.7
            let cycle = (o + Double(lane) * 0.9).truncatingRemainder(dividingBy: period)
            guard cycle < 0.8 else { continue }
            let n = Int((o + Double(lane) * 0.9) / period) * 3 + lane
            let from = CGPoint(x: size.width * CGFloat(0.1 + 0.6 * rnd(n, 5)), y: size.height * CGFloat(0.05 + 0.3 * rnd(n, 6)))
            let head = CGPoint(x: from.x + CGFloat(cycle * 320), y: from.y + CGFloat(cycle * 150))
            let tail = CGPoint(x: head.x - 110, y: head.y - 52)
            var path = Path()
            path.move(to: tail)
            path.addLine(to: head)
            var c = context
            c.opacity = appear * (1 - cycle / 0.8)
            c.stroke(path, with: .linearGradient(Gradient(colors: [.clear, .white]), startPoint: tail, endPoint: head), lineWidth: 2.2)
            dot(c, head, 2.2, .white, 1)
        }

        // Созвездие-сердце: линии от звезды к звезде, потом остаётся бледным за текстом
        let center = heartCenter(size)
        let unit = Double(min(size.width, size.height)) * 0.014
        let nodes = 16
        let progress = max(0, min(1, (o - 1.0) / 2.0)) * Double(nodes)
        let dim = o > 3.2 ? max(0.4, 1 - (o - 3.2) / 1.5) : 1
        var points: [CGPoint] = []
        for i in 0...nodes {
            let p = heartPoint(2 * Double.pi * Double(i) / Double(nodes))
            points.append(CGPoint(x: center.x + CGFloat(p.x * unit), y: center.y + CGFloat(p.y * unit)))
        }
        var lines = Path()
        lines.move(to: points[0])
        for i in 0..<nodes {
            let part = progress - Double(i)
            guard part > 0 else { break }
            lines.addLine(to: lerp(points[i], points[i + 1], min(1, part)))
        }
        var c = context
        c.opacity = appear * dim * 0.8
        c.stroke(lines, with: .color(colors[2]), lineWidth: 1.4)
        for i in 0..<nodes where progress >= Double(i) {
            let flare = max(0, 1 - (progress - Double(i)) / 2)
            var s = context
            s.opacity = appear * dim
            s.fill(star(points[i], CGFloat(4 + 6 * flare)), with: .color(.white))
        }
    }

    // MARK: Помощники

    /// Псевдослучайное число 0…1, одинаковое для одной частицы в каждом кадре
    static func rnd(_ i: Int, _ k: Int) -> Double {
        let v = sin(Double(i) * 12.9898 + Double(k) * 78.233) * 43758.5453
        return v - floor(v)
    }

    /// Полёт с сопротивлением воздуха и тяжестью: смещение за время `t`
    private static func ballistic(_ v: CGVector, _ t: Double, k: Double, g: Double) -> CGPoint {
        let e = (1 - exp(-k * t)) / k
        return CGPoint(x: Double(v.dx) * e, y: (g / k) * t + (Double(v.dy) - g / k) * e)
    }

    /// Точка сердца (x от −16 до 16, вверх — отрицательный y)
    static func heartPoint(_ t: Double) -> (x: Double, y: Double) {
        let x = 16 * pow(sin(t), 3)
        let y = 13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)
        return (x, -y)
    }

    private static func heartPath(_ center: CGPoint, _ unit: Double) -> Path {
        var path = Path()
        for i in 0...60 {
            let p = heartPoint(2 * Double.pi * Double(i) / 60)
            let point = CGPoint(x: center.x + CGFloat(p.x * unit), y: center.y + CGFloat(p.y * unit))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    private static func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    /// Четырёхлучевая звёздочка-блик
    private static func star(_ center: CGPoint, _ size: CGFloat) -> Path {
        var path = Path()
        let inner = size * 0.28
        let points: [CGPoint] = [
            CGPoint(x: 0, y: -size), CGPoint(x: inner, y: -inner), CGPoint(x: size, y: 0), CGPoint(x: inner, y: inner),
            CGPoint(x: 0, y: size), CGPoint(x: -inner, y: inner), CGPoint(x: -size, y: 0), CGPoint(x: -inner, y: -inner)
        ]
        path.move(to: CGPoint(x: center.x + points[0].x, y: center.y + points[0].y))
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: center.x + point.x, y: center.y + point.y))
        }
        path.closeSubpath()
        return path
    }

    /// Светящаяся точка: ореол + ядро
    private static func dot(_ context: GraphicsContext, _ point: CGPoint, _ radius: CGFloat, _ color: Color, _ alpha: Double) {
        guard alpha > 0.01 else { return }
        var c = context
        c.opacity = alpha * 0.28
        c.fill(circle(point, radius * 2.6), with: .color(color))
        c.opacity = alpha
        c.fill(circle(point, radius), with: .color(color))
    }

    private static func lerp(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        CGPoint(x: a.x + (b.x - a.x) * CGFloat(t), y: a.y + (b.y - a.y) * CGFloat(t))
    }

    private static func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }

    private static func easeInOut(_ t: Double) -> Double {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }
}
