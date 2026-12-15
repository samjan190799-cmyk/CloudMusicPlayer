import Foundation
import Combine

// MARK: - Эквалайзер
//
// 10 полос (32 Гц … 16 кГц). Звук обрабатывается там же, где «Одинаковая громкость» —
// в MTAudioProcessingTap каждого трека (`AudioLevelMeter` → `TapContext`), поэтому работает
// для всего, что играет приложение: песни, скачанное, радио, плавный переход.
// Интерфейс меняет `Equalizer` (главный поток) → снимок в `EqualizerParameters` (под замком) →
// поток звука забирает его в `EqualizerDSP` при следующем куске звука. Изменения плавные (без щелчков).

/// Полосы эквалайзера
enum EQBands {
    static let count = 10
    static let frequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let labels = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    /// Пределы усиления полосы, дБ
    static let minGain: Float = -12
    static let maxGain: Float = 12

    static var flat: [Float] { Array(repeating: 0, count: count) }

    /// Привести к 10 значениям в допустимых пределах (шаг 0,5 дБ)
    static func sanitize(_ values: [Float]) -> [Float] {
        (0..<count).map { index in
            guard index < values.count, values[index].isFinite else { return 0 }
            let clamped = min(max(values[index], minGain), maxGain)
            return (clamped * 2).rounded() / 2
        }
    }
}

/// Готовая настройка эквалайзера
struct EQPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let gains: [Float]

    static let customID = "custom"

    static let flat = EQPreset(id: "flat", title: "Ровно", gains: EQBands.flat)

    //                                  32    64   125   250   500    1K    2K    4K    8K   16K
    static let all: [EQPreset] = [
        flat,
        EQPreset(id: "bass", title: "Больше басов", gains: [6, 5.5, 4.5, 3, 1, 0, 0, 0, 0, 0]),
        EQPreset(id: "lessBass", title: "Меньше басов", gains: [-6, -5, -4, -2.5, -1, 0, 0, 0, 0, 0]),
        EQPreset(id: "treble", title: "Больше высоких", gains: [0, 0, 0, 0, 0, 1, 2.5, 4, 5, 5.5]),
        EQPreset(id: "lessTreble", title: "Меньше высоких", gains: [0, 0, 0, 0, 0, -1, -2.5, -4, -5, -6]),
        EQPreset(id: "vocal", title: "Голос", gains: [-2, -2, -1, 1, 3, 4, 3.5, 2, 0.5, -0.5]),
        EQPreset(id: "pop", title: "Поп", gains: [-1, 0, 1.5, 2.5, 3, 2, 0.5, -0.5, -0.5, -1]),
        EQPreset(id: "rock", title: "Рок", gains: [4.5, 3.5, 2.5, 1, -0.5, -1, 0.5, 2.5, 3.5, 4]),
        EQPreset(id: "hiphop", title: "Хип-хоп", gains: [5, 4.5, 2, 2.5, -0.5, -1, 0.5, -0.5, 1.5, 2.5]),
        EQPreset(id: "electronic", title: "Электроника", gains: [4.5, 4, 1.5, 0, -1.5, 1.5, 0.5, 1, 4, 4.5]),
        EQPreset(id: "rnb", title: "R&B", gains: [2.5, 6, 5, 1.5, -2, -1.5, 2, 2.5, 3, 3.5]),
        EQPreset(id: "jazz", title: "Джаз", gains: [3, 2, 1, 2, -1.5, -1.5, 0, 1, 2, 3]),
        EQPreset(id: "classical", title: "Классика", gains: [4, 3, 2.5, 2, -1, -1, 0, 2, 3, 3.5]),
        EQPreset(id: "acoustic", title: "Акустика", gains: [4, 4, 3, 1, 1.5, 1.5, 3, 3.5, 3, 2]),
        EQPreset(id: "speaker", title: "Динамик iPhone", gains: [0, 3, 4.5, 3.5, 1.5, 0, 0, 0.5, 0, -1])
    ]

    static func preset(id: String) -> EQPreset? {
        all.first { $0.id == id }
    }
}

// MARK: - Настройки (главный поток)

/// Что выбрано в эквалайзере. Хранится в UserDefaults, изменения сразу уходят в обработку звука
final class Equalizer: ObservableObject {
    static let shared = Equalizer()

    static let enabledKey = "equalizerEnabled"
    static let presetKey = "equalizerPreset"
    static let customKey = "equalizerCustomGains"

    @Published private(set) var isEnabled: Bool
    @Published private(set) var presetID: String
    /// Усиления полос сейчас, дБ
    @Published private(set) var gains: [Float]
    /// Своя настройка (ручная), запоминается отдельно от готовых
    private(set) var customGains: [Float]

    struct SavedState {
        let enabled: Bool
        let presetID: String
        let gains: [Float]
        let custom: [Float]
    }

    static func savedState() -> SavedState {
        let defaults = UserDefaults.standard
        let enabled = defaults.bool(forKey: enabledKey)
        let storedCustom = (defaults.array(forKey: customKey) as? [Double])?.map { Float($0) } ?? []
        let custom = EQBands.sanitize(storedCustom)
        var presetID = defaults.string(forKey: presetKey) ?? EQPreset.flat.id
        let gains: [Float]
        if presetID == EQPreset.customID {
            gains = custom
        } else if let preset = EQPreset.preset(id: presetID) {
            gains = preset.gains
        } else {
            presetID = EQPreset.flat.id
            gains = EQPreset.flat.gains
        }
        return SavedState(enabled: enabled, presetID: presetID, gains: gains, custom: custom)
    }

    private init() {
        let saved = Self.savedState()
        isEnabled = saved.enabled
        presetID = saved.presetID
        gains = saved.gains
        customGains = saved.custom
    }

    var presetTitle: String {
        presetID == EQPreset.customID ? "Своя настройка" : (EQPreset.preset(id: presetID)?.title ?? EQPreset.flat.title)
    }

    /// Подпись для настроек и меню: «Выключен» / название настройки
    var summary: String {
        isEnabled ? presetTitle : "Выключен"
    }

    func setEnabled(_ value: Bool) {
        guard value != isEnabled else { return }
        isEnabled = value
        save()
    }

    func select(_ preset: EQPreset) {
        presetID = preset.id
        gains = preset.gains
        isEnabled = true
        save()
    }

    /// Выбрать свою (ручную) настройку
    func selectCustom() {
        presetID = EQPreset.customID
        gains = customGains
        isEnabled = true
        save()
    }

    /// Ручное изменение полосы — настройка становится «своей»
    func setGain(_ value: Float, band: Int) {
        guard band >= 0, band < EQBands.count else { return }
        var updated = gains
        updated[band] = value
        updated = EQBands.sanitize(updated)
        guard updated != gains || presetID != EQPreset.customID || !isEnabled else { return }
        gains = updated
        customGains = updated
        presetID = EQPreset.customID
        isEnabled = true
        save()
    }

    /// Своя настройка → все полосы на ноль
    func resetCustom() {
        customGains = EQBands.flat
        presetID = EQPreset.customID
        gains = customGains
        save()
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(isEnabled, forKey: Self.enabledKey)
        defaults.set(presetID, forKey: Self.presetKey)
        defaults.set(customGains.map { Double($0) }, forKey: Self.customKey)
        EqualizerParameters.shared.set(enabled: isEnabled, gains: gains)
    }
}

// MARK: - Снимок настроек для потока звука

/// Потокобезопасный снимок: главный поток пишет, поток звука читает (без выделения памяти)
final class EqualizerParameters {
    /// Общие настройки приложения (при первом обращении читает сохранённые)
    static let shared = EqualizerParameters(loadSaved: true)

    private let lock = NSLock()
    private var version = 0
    private var enabled = false
    private let gains: UnsafeMutablePointer<Float>

    init(loadSaved: Bool = false) {
        gains = UnsafeMutablePointer<Float>.allocate(capacity: EQBands.count)
        gains.initialize(repeating: 0, count: EQBands.count)
        if loadSaved {
            let saved = Equalizer.savedState()
            enabled = saved.enabled
            for index in 0..<EQBands.count {
                gains[index] = saved.gains[index]
            }
        }
    }

    deinit {
        gains.deinitialize(count: EQBands.count)
        gains.deallocate()
    }

    func set(enabled: Bool, gains values: [Float]) {
        let clean = EQBands.sanitize(values)
        lock.withLock {
            self.enabled = enabled
            for index in 0..<EQBands.count {
                gains[index] = clean[index]
            }
            version += 1
        }
    }

    /// Для потока звука: если настройки менялись после `known`, копирует усиления в `target`
    /// и возвращает новую версию; иначе nil (ничего не копируется)
    func read(ifNewerThan known: Int, into target: UnsafeMutablePointer<Float>) -> (version: Int, enabled: Bool)? {
        lock.lock()
        defer { lock.unlock() }
        guard version != known else { return nil }
        for index in 0..<EQBands.count {
            target[index] = gains[index]
        }
        return (version, enabled)
    }
}

// MARK: - Обработка звука (поток звука)

/// Эквалайзер одного трека: каскад двухполюсных фильтров (формулы RBJ) на каждый канал.
/// Крайние полосы — полки (всё ниже 32 Гц / выше 16 кГц), остальные — колокол.
/// Вся память выделяется заранее — в потоке звука только арифметика.
final class EqualizerDSP {
    static let maxChannels = 8
    /// Скорость плавного изменения полос, дБ в секунду (12 дБ ≈ 0,3 с — без щелчков)
    static let rampSpeed: Double = 36
    /// Ширина колокола (≈ 1,3 октавы)
    static let bellQ: Float = 1.1

    /// Общее снижение громкости при усилении, чтобы громкие места не хрипели: половина самого сильного подъёма
    static func preampDecibels(maxBoost: Float) -> Float {
        -0.5 * max(maxBoost, 0)
    }

    private let parameters: EqualizerParameters
    private let bands = EQBands.count
    private var knownVersion = -1
    private var enabled = false
    private var sampleRate: Double = 0
    /// Куда идут полосы (дБ) и где они сейчас
    private let target: UnsafeMutablePointer<Float>
    private let current: UnsafeMutablePointer<Float>
    /// Коэффициенты фильтров: b0, b1, b2, a1, a2 на полосу
    private let coefficients: UnsafeMutablePointer<Float>
    /// Память фильтров: z1, z2 на канал и полосу
    private let state: UnsafeMutablePointer<Float>
    private let bandActive: UnsafeMutablePointer<Bool>
    private var running = false
    private var preamp: Float = 1

    init(parameters: EqualizerParameters = .shared) {
        self.parameters = parameters
        target = UnsafeMutablePointer<Float>.allocate(capacity: EQBands.count)
        target.initialize(repeating: 0, count: EQBands.count)
        current = UnsafeMutablePointer<Float>.allocate(capacity: EQBands.count)
        current.initialize(repeating: 0, count: EQBands.count)
        coefficients = UnsafeMutablePointer<Float>.allocate(capacity: EQBands.count * 5)
        coefficients.initialize(repeating: 0, count: EQBands.count * 5)
        state = UnsafeMutablePointer<Float>.allocate(capacity: Self.maxChannels * EQBands.count * 2)
        state.initialize(repeating: 0, count: Self.maxChannels * EQBands.count * 2)
        bandActive = UnsafeMutablePointer<Bool>.allocate(capacity: EQBands.count)
        bandActive.initialize(repeating: false, count: EQBands.count)
    }

    deinit {
        target.deallocate()
        current.deallocate()
        coefficients.deallocate()
        state.deallocate()
        bandActive.deallocate()
    }

    /// Перед каждым куском звука: забрать новые настройки, сдвинуть полосы к цели, пересчитать фильтры.
    /// Возвращает предусиление (линейное) в начале и в конце куска; nil — эквалайзер сейчас ничего не меняет
    func beginBlock(frames: Int, sampleRate rate: Double) -> (start: Float, end: Float)? {
        if let update = parameters.read(ifNewerThan: knownVersion, into: target) {
            knownVersion = update.version
            enabled = update.enabled
        }
        guard rate > 0, frames > 0 else { return nil }
        let rateChanged = rate != sampleRate
        sampleRate = rate

        let step = Float(Self.rampSpeed * Double(frames) / rate)
        var anyActive = false
        var maxBoost: Float = 0
        for band in 0..<bands {
            let goal = enabled ? target[band] : 0
            var value = current[band]
            var changed = rateChanged
            if value != goal {
                let delta = goal - value
                value = abs(delta) <= step ? goal : value + (delta > 0 ? step : -step)
                current[band] = value
                changed = true
            }
            let active = abs(value) > 0.01
            if active {
                anyActive = true
                maxBoost = max(maxBoost, value)
                if changed || !bandActive[band] {
                    computeCoefficients(band: band, gain: value)
                }
            } else if bandActive[band] {
                clearState(band: band)
            }
            bandActive[band] = active
        }

        guard anyActive else {
            running = false
            preamp = 1
            return nil
        }
        running = true
        let start = preamp
        preamp = powf(10, Self.preampDecibels(maxBoost: maxBoost) / 20)
        return (start, preamp)
    }

    /// Пропустить один канал куска через фильтры (`stride` — шаг между отсчётами канала)
    func process(_ samples: UnsafeMutablePointer<Float>, frames: Int, stride: Int, channel: Int) {
        guard running, frames > 0, stride > 0, channel >= 0, channel < Self.maxChannels else { return }
        for band in 0..<bands where bandActive[band] {
            let c = coefficients + band * 5
            let b0 = c[0], b1 = c[1], b2 = c[2], a1 = c[3], a2 = c[4]
            let memory = state + (channel * bands + band) * 2
            var z1 = memory[0]
            var z2 = memory[1]
            var index = 0
            for _ in 0..<frames {
                let x = samples[index]
                let y = b0 * x + z1
                z1 = b1 * x - a1 * y + z2
                z2 = b2 * x - a2 * y
                samples[index] = y
                index += stride
            }
            if !z1.isFinite || !z2.isFinite {
                z1 = 0
                z2 = 0
            }
            memory[0] = z1
            memory[1] = z2
        }
    }

    private func clearState(band: Int) {
        for channel in 0..<Self.maxChannels {
            let memory = state + (channel * bands + band) * 2
            memory[0] = 0
            memory[1] = 0
        }
    }

    private func computeCoefficients(band: Int, gain: Float) {
        // Частота не выше 0,45 от частоты дискретизации (у некоторых радиопотоков 22–32 кГц)
        let frequency = min(EQBands.frequencies[band], Float(sampleRate) * 0.45)
        let w0 = 2 * Float.pi * frequency / Float(sampleRate)
        let cosW = cosf(w0)
        let sinW = sinf(w0)
        let a = powf(10, gain / 40)
        let b0: Float, b1: Float, b2: Float, a0: Float, a1: Float, a2: Float

        if band == 0 || band == bands - 1 {
            // Полка (наклон S = 1)
            let alpha = sinW / 2 * sqrtf(2)
            let root = 2 * sqrtf(a) * alpha
            if band == 0 {
                b0 = a * ((a + 1) - (a - 1) * cosW + root)
                b1 = 2 * a * ((a - 1) - (a + 1) * cosW)
                b2 = a * ((a + 1) - (a - 1) * cosW - root)
                a0 = (a + 1) + (a - 1) * cosW + root
                a1 = -2 * ((a - 1) + (a + 1) * cosW)
                a2 = (a + 1) + (a - 1) * cosW - root
            } else {
                b0 = a * ((a + 1) + (a - 1) * cosW + root)
                b1 = -2 * a * ((a - 1) + (a + 1) * cosW)
                b2 = a * ((a + 1) + (a - 1) * cosW - root)
                a0 = (a + 1) - (a - 1) * cosW + root
                a1 = 2 * ((a - 1) - (a + 1) * cosW)
                a2 = (a + 1) - (a - 1) * cosW - root
            }
        } else {
            // Колокол
            let alpha = sinW / (2 * Self.bellQ)
            b0 = 1 + alpha * a
            b1 = -2 * cosW
            b2 = 1 - alpha * a
            a0 = 1 + alpha / a
            a1 = -2 * cosW
            a2 = 1 - alpha / a
        }

        let c = coefficients + band * 5
        guard a0.isFinite, abs(a0) > 1e-9 else {
            c[0] = 1; c[1] = 0; c[2] = 0; c[3] = 0; c[4] = 0
            return
        }
        c[0] = b0 / a0
        c[1] = b1 / a0
        c[2] = b2 / a0
        c[3] = a1 / a0
        c[4] = a2 / a0
    }
}
