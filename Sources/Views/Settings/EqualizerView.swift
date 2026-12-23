import SwiftUI
import UIKit

/// Экран эквалайзера: вкл/выкл, 10 полос (тянуть пальцем), готовые настройки.
/// Открывается из настроек и из меню «…» в плеере; звук меняется сразу, на лету
struct EqualizerView: View {
    /// Показан листом из плеера — нужна кнопка «Готово»
    var showsDoneButton = false

    @ObservedObject private var equalizer = Equalizer.shared
    @Environment(\.accent) private var accent
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    /// Пока тянется полоса, страница не прокручивается
    @State private var isDragging = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                SettingsGroup(title: "Эквалайзер") {
                    Toggle(isOn: Binding(
                        get: { equalizer.isEnabled },
                        set: { equalizer.setEnabled($0) }
                    )) {
                        SettingsLabel(
                            title: "Включить",
                            subtitle: "Для всех песен и радио — звук меняется сразу"
                        )
                    }
                }

                SettingsGroup(
                    title: equalizer.presetTitle,
                    footer: "Тяните полосы вверх и вниз. При сильном подъёме общая громкость чуть снижается, чтобы звук не хрипел."
                ) {
                    EQBandsEditor(
                        gains: equalizer.gains,
                        isEnabled: equalizer.isEnabled,
                        isDragging: $isDragging
                    ) { band, value in
                        equalizer.setGain(value, band: band)
                    }
                    .frame(height: 230)

                    if equalizer.presetID == EQPreset.customID, equalizer.gains.contains(where: { $0 != 0 }) {
                        SettingsDivider()
                        Button {
                            HapticManager.shared.triggerSelection()
                            equalizer.resetCustom()
                        } label: {
                            Label("Сбросить свою настройку", systemImage: "arrow.counterclockwise")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(accent)
                        }
                        .buttonStyle(.plain)
                    }
                }

                SettingsGroup(title: "Готовые настройки") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                        ForEach(EQPreset.all) { preset in
                            presetChip(
                                title: preset.title,
                                isSelected: equalizer.isEnabled && equalizer.presetID == preset.id
                            ) {
                                equalizer.select(preset)
                            }
                        }
                        presetChip(
                            title: "Своя",
                            isSelected: equalizer.isEnabled && equalizer.presetID == EQPreset.customID
                        ) {
                            equalizer.selectCustom()
                        }
                    }
                }
            }
            .padding(Metrics.screenPadding)
        }
        .scrollDisabled(isDragging)
        .scrollIndicators(.hidden)
        .background(Palette.backgroundRaised.ignoresSafeArea())
        .navigationTitle("Эквалайзер")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.backgroundRaised, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if showsDoneButton {
                    Button("Готово") { dismiss() }
                        .font(.system(size: 16, weight: .semibold))
                }
            }
        }
    }

    private func presetChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticManager.shared.triggerSelection()
            action()
        } label: {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundColor(isSelected ? .white : Palette.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? colorScheme.selection(accent) : Palette.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(isSelected ? Color.clear : Palette.stroke, lineWidth: 1)
                )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.95))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Полосы

/// 10 вертикальных полос с кривой звука. Палец ставится на любую полосу и тянется вверх-вниз
private struct EQBandsEditor: View {
    let gains: [Float]
    let isEnabled: Bool
    @Binding var isDragging: Bool
    let onGainChange: (Int, Float) -> Void

    @Environment(\.accent) private var accent
    /// Полоса под пальцем
    @State private var activeBand: Int? = nil

    private let scaleWidth: CGFloat = 30
    private let valuesHeight: CGFloat = 18
    private let labelsHeight: CGFloat = 20
    private let knobSize: CGFloat = 18

    var body: some View {
        HStack(spacing: 0) {
            scale
            GeometryReader { proxy in
                let size = proxy.size
                let plot = CGRect(
                    x: 0,
                    y: valuesHeight + knobSize / 2,
                    width: size.width,
                    height: max(size.height - valuesHeight - labelsHeight - knobSize, 40)
                )
                ZStack(alignment: .topLeading) {
                    grid(in: plot)
                    curve(in: plot)
                    ForEach(0..<EQBands.count, id: \.self) { band in
                        bandColumn(band, in: plot, width: size.width)
                    }
                }
                .contentShape(Rectangle())
                .gesture(dragGesture(in: plot, width: size.width))
            }
        }
        .opacity(isEnabled ? 1 : 0.5)
        .animation(.easeOut(duration: 0.2), value: isEnabled)
        .accessibilityElement(children: .contain)
    }

    // MARK: Шкала слева (+12 / 0 / −12)

    private var scale: some View {
        GeometryReader { proxy in
            let top = valuesHeight + knobSize / 2
            let height = max(proxy.size.height - valuesHeight - labelsHeight - knobSize, 40)
            ZStack(alignment: .topLeading) {
                ForEach([EQBands.maxGain, 0, EQBands.minGain], id: \.self) { value in
                    Text(value > 0 ? "+\(Int(value))" : "\(Int(value))")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(Palette.textTertiary)
                        .frame(width: scaleWidth - 4, alignment: .trailing)
                        .position(x: (scaleWidth - 4) / 2, y: top + position(of: value, height: height))
                }
            }
        }
        .frame(width: scaleWidth)
        .accessibilityHidden(true)
    }

    // MARK: Сетка и кривая

    private func grid(in plot: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach([EQBands.maxGain, EQBands.maxGain / 2, 0, EQBands.minGain / 2, EQBands.minGain], id: \.self) { value in
                Rectangle()
                    .fill(value == 0 ? Palette.textTertiary.opacity(0.45) : Palette.stroke)
                    .frame(width: plot.width, height: value == 0 ? 1.2 : 1)
                    .offset(y: plot.minY + position(of: value, height: plot.height))
            }
        }
        .accessibilityHidden(true)
    }

    private func points(in plot: CGRect) -> [CGPoint] {
        let column = plot.width / CGFloat(EQBands.count)
        return (0..<EQBands.count).map { band in
            CGPoint(
                x: column * (CGFloat(band) + 0.5),
                y: plot.minY + position(of: gain(band), height: plot.height)
            )
        }
    }

    private func curve(in plot: CGRect) -> some View {
        let points = points(in: plot)
        let zero = plot.minY + position(of: 0, height: plot.height)
        let line = smoothPath(through: points)
        var area = line
        if let last = points.last, let first = points.first {
            area.addLine(to: CGPoint(x: last.x, y: zero))
            area.addLine(to: CGPoint(x: first.x, y: zero))
            area.closeSubpath()
        }
        return ZStack {
            area.fill(accent.opacity(0.14))
            line.stroke(accent.opacity(0.75), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        .animation(.easeOut(duration: 0.25), value: gains)
        .accessibilityHidden(true)
    }

    /// Плавная кривая через точки (кубические сплайны Катмулла — Рома)
    private func smoothPath(through points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 1 else { return path }
        for index in 0..<(points.count - 1) {
            let p0 = points[max(index - 1, 0)]
            let p1 = points[index]
            let p2 = points[index + 1]
            let p3 = points[min(index + 2, points.count - 1)]
            let control1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let control2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: control1, control2: control2)
        }
        return path
    }

    // MARK: Полоса

    private func bandColumn(_ band: Int, in plot: CGRect, width: CGFloat) -> some View {
        let column = width / CGFloat(EQBands.count)
        let centerX = column * (CGFloat(band) + 0.5)
        let value = gain(band)
        let knobY = plot.minY + position(of: value, height: plot.height)
        let zeroY = plot.minY + position(of: 0, height: plot.height)
        let isActive = activeBand == band

        return ZStack(alignment: .topLeading) {
            // Значение сверху
            Text(valueText(value))
                .font(.system(size: 10, weight: isActive ? .heavy : .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(isActive ? accent : (value == 0 ? Palette.textTertiary : Palette.textSecondary))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: column, height: valuesHeight)
                .position(x: centerX, y: valuesHeight / 2)

            // Дорожка
            Capsule()
                .fill(Palette.stroke)
                .frame(width: 4, height: plot.height)
                .position(x: centerX, y: plot.midY)

            // Заполнение от нуля до ручки
            Capsule()
                .fill(accent.opacity(0.85))
                .frame(width: 4, height: max(abs(knobY - zeroY), 0.1))
                .position(x: centerX, y: (knobY + zeroY) / 2)

            // Ручка
            Circle()
                .fill(Color.white)
                .overlay(Circle().strokeBorder(accent, lineWidth: isActive ? 3 : 2))
                .frame(width: knobSize, height: knobSize)
                .scaleEffect(isActive ? 1.25 : 1)
                .shadow(color: Color.black.opacity(0.18), radius: 3, y: 1)
                .position(x: centerX, y: knobY)

            // Частота снизу
            Text(EQBands.labels[band])
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(isActive ? accent : Palette.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: column, height: labelsHeight)
                .position(x: centerX, y: plot.maxY + knobSize / 2 + labelsHeight / 2)
        }
        .animation(.easeOut(duration: 0.15), value: isActive)
        .animation(.easeOut(duration: 0.25), value: value)
        .accessibilityElement()
        .accessibilityLabel("\(EQBands.labels[band]) герц")
        .accessibilityValue("\(valueText(value)) децибел")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onGainChange(band, min(value + 1, EQBands.maxGain))
            case .decrement: onGainChange(band, max(value - 1, EQBands.minGain))
            @unknown default: break
            }
        }
    }

    // MARK: Жест

    private func dragGesture(in plot: CGRect, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                if !isDragging { isDragging = true }
                let band: Int
                if let active = activeBand {
                    band = active
                } else {
                    // Полоса — по месту, где коснулись; дальше палец держит её, даже если уйдёт вбок
                    let column = width / CGFloat(EQBands.count)
                    band = min(max(Int(drag.startLocation.x / max(column, 1)), 0), EQBands.count - 1)
                    activeBand = band
                    HapticManager.shared.triggerSelection()
                }
                let fraction = (drag.location.y - plot.minY) / max(plot.height, 1)
                let raw = EQBands.maxGain - Float(min(max(fraction, 0), 1)) * (EQBands.maxGain - EQBands.minGain)
                var value = (raw * 2).rounded() / 2
                if abs(value) < 0.75 { value = 0 } // ноль «прилипает»
                if value != gain(band) {
                    if value == 0 || value == EQBands.maxGain || value == EQBands.minGain {
                        HapticManager.shared.triggerSelection()
                    }
                    onGainChange(band, value)
                }
            }
            .onEnded { _ in
                activeBand = nil
                isDragging = false
            }
    }

    // MARK: Помощники

    private func gain(_ band: Int) -> Float {
        band < gains.count ? gains[band] : 0
    }

    /// Расстояние от верха области до значения
    private func position(of value: Float, height: CGFloat) -> CGFloat {
        let fraction = (EQBands.maxGain - value) / (EQBands.maxGain - EQBands.minGain)
        return CGFloat(fraction) * height
    }

    private func valueText(_ value: Float) -> String {
        if value == 0 { return "0" }
        let rounded = value.rounded()
        let number = rounded == value ? String(Int(rounded)) : String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
        return value > 0 ? "+\(number)" : number.replacingOccurrences(of: "-", with: "−")
    }
}
