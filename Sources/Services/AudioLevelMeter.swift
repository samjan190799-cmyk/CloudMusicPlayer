import Foundation
import AVFoundation
import MediaToolbox

/// Обработка звука трека через MTAudioProcessingTap (после микшера):
/// 1. громкость того, что сейчас звучит, — для «живой» полосы в плеере;
/// 2. «Одинаковая громкость»: тихие треки чуть поднимаются, громкие приглушаются (как Sound Check);
/// 3. эквалайзер (`EqualizerDSP`, настройки — `Equalizer`): меняется на лету, без перезапуска трека.
///    Громкость трека меряется по ходу (средний уровень без тишины) и запоминается по id —
///    при следующем прослушивании нужное усиление стоит с первой секунды.
/// Значения полоса читает из TimelineView — без @Published, чтобы интерфейс не перерисовывался лишний раз.
final class AudioLevelMeter {
    static let shared = AudioLevelMeter()

    /// Настройка «Одинаковая громкость» (по умолчанию включена)
    static let normalizeKey = "normalizeVolume"
    static var normalizationEnabled: Bool {
        UserDefaults.standard.object(forKey: normalizeKey) as? Bool ?? true
    }
    /// Целевой средний уровень (RMS без тишины, дБ от полной шкалы).
    /// Современная поп-музыка ≈ −8…−10, старые и тихие записи ≈ −16…−18
    static let targetLevel: Float = -13
    static let maxBoost: Float = 6
    static let maxCut: Float = -9

    private let lock = NSLock()
    private var smoothed: Float = 0
    private var lastUpdate = Date.distantPast
    private weak var attachedItem: AVPlayerItem?
    /// Обработка текущего трека (её громкость показывает полоса) и предыдущего (затухает при переходе)
    private var current: TapContext?
    private var previous: TapContext?
    /// Следующий трек, открытый заранее: обработка поставлена, но полосу он не ведёт, пока не заиграет
    private weak var preparedItem: AVPlayerItem?
    private var preparedContext: TapContext?

    /// Измеренная громкость треков, дБ (по id)
    private var loudness: [String: Float]
    private static let loudnessKey = "trackLoudness"

    private init() {
        loudness = UserDefaults.standard.dictionary(forKey: Self.loudnessKey) as? [String: Float] ?? [:]
    }

    /// Текущая громкость 0…1 (плавная); nil — прослушки нет или звук давно не приходил
    var level: CGFloat? {
        lock.withLock {
            guard Date().timeIntervalSince(lastUpdate) < 0.5 else { return nil }
            return CGFloat(min(max(smoothed, 0), 1))
        }
    }

    /// Подключить обработку к новому треку (при плавном переходе — заранее, к следующему)
    func attach(to item: AVPlayerItem, trackID: String) {
        guard attachedItem !== item else { return }
        attachedItem = item
        // Громкость прошлых треков уже измерена — запоминаем
        rememberLoudness(of: previous)
        rememberLoudness(of: current)
        previous = current
        previous?.setDrivesMeter(false)
        lock.withLock {
            smoothed = 0
            lastUpdate = .distantPast
        }

        // Трек открывали заранее — обработка уже стоит, просто делаем его «главным»
        if preparedItem === item, let context = preparedContext {
            preparedItem = nil
            preparedContext = nil
            context.setDrivesMeter(true)
            current = context
            return
        }

        let context = makeContext(trackID: trackID)
        current = context
        install(on: item, context: context)
    }

    /// Поставить обработку на следующий трек, открытый заранее (полосу он не трогает, пока не заиграет)
    func prepare(item: AVPlayerItem, trackID: String) {
        guard preparedItem !== item, attachedItem !== item else { return }
        let context = makeContext(trackID: trackID)
        context.setDrivesMeter(false)
        preparedItem = item
        preparedContext = context
        install(on: item, context: context)
    }

    private func makeContext(trackID: String) -> TapContext {
        TapContext(
            trackID: trackID,
            normalize: Self.normalizationEnabled,
            initialGain: Self.gain(for: loudness[trackID] ?? typicalLoudness)
        )
    }

    private func install(on item: AVPlayerItem, context: TapContext) {
        Task { [weak self, weak item] in
            guard let item = item,
                  let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
            await MainActor.run {
                guard let self = self, self.attachedItem === item || self.preparedItem === item else { return }
                self.installTap(on: item, track: track, context: context)
            }
        }
    }

    /// Усиление (линейное) для измеренного уровня
    fileprivate static func gain(for level: Float) -> Float {
        let decibels = min(max(targetLevel - level, maxCut), maxBoost)
        return powf(10, decibels / 20)
    }

    /// Новый трек ещё не измерен — начинаем с типичной громкости (медиана измеренных), чтобы не было скачка
    private var typicalLoudness: Float {
        let values = loudness.values.sorted()
        guard !values.isEmpty else { return -10 }
        return values[values.count / 2]
    }

    private func rememberLoudness(of context: TapContext?) {
        guard let context = context, let value = context.measuredLevel() else { return }
        loudness[context.trackID] = value
        if loudness.count > 3000 {
            loudness = Dictionary(uniqueKeysWithValues: loudness.prefix(2500).map { ($0.key, $0.value) })
        }
        UserDefaults.standard.set(loudness, forKey: Self.loudnessKey)
    }

    fileprivate func push(rms: Float) {
        // Громкость в «децибельной» шкале выглядит естественнее: тихое тоже видно
        let db = 20 * log10(max(rms, 0.000_01))
        let normalized = min(max((db + 50) / 50, 0), 1)
        lock.withLock {
            // Быстрая атака, медленный спад — как у индикаторов на пульте
            let factor: Float = normalized > smoothed ? 0.6 : 0.15
            smoothed += (normalized - smoothed) * factor
            lastUpdate = Date()
        }
    }

    private func installTap(on item: AVPlayerItem, track: AVAssetTrack, context: TapContext) {
        let clientInfo = Unmanaged.passRetained(context).toOpaque()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: clientInfo,
            init: { _, clientInfo, storageOut in
                storageOut.pointee = clientInfo
            },
            finalize: { tap in
                Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: { tap, _, format in
                let context = Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                context.prepare(format: format.pointee)
            },
            unprepare: nil,
            process: { tap, frameCount, _, bufferList, framesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(tap, frameCount, bufferList, flagsOut, nil, framesOut)
                guard status == noErr else { return }
                let context = Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                context.process(bufferList, frames: Int(framesOut.pointee))
            }
        )
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr,
              let created = tap else {
            Unmanaged<TapContext>.fromOpaque(clientInfo).release()
            print("AudioLevelMeter: прослушку создать не удалось — полоса будет «дышать» без звука")
            return
        }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = created
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        item.audioMix = mix
    }
}

/// Состояние обработки одного трека. Работает в потоке звука — только арифметика, без выделений памяти
private final class TapContext {
    let trackID: String
    let normalize: Bool
    /// Эквалайзер этого трека (только поток звука — без замка)
    private let equalizer = EqualizerDSP()

    private let lock = NSLock()
    /// Этот трек сейчас «главный» для полосы (при плавном переходе звучат два)
    private var drivesMeter = true
    /// Звук в формате Float32 — только такой можно безопасно менять
    private var isFloat = false
    private var sampleRate: Double = 44_100

    private var gain: Float
    private var targetGain: Float

    // Измерение громкости: блоки по ~0,4 с, тихие блоки (паузы, вступления) не учитываются
    private var blockEnergy: Double = 0
    private var blockSamples = 0
    private var blockFrames = 0
    private var gatedEnergy: Double = 0
    private var gatedBlocks = 0

    init(trackID: String, normalize: Bool, initialGain: Float) {
        self.trackID = trackID
        self.normalize = normalize
        let start: Float = normalize ? initialGain : 1
        gain = start
        targetGain = start
    }

    func setDrivesMeter(_ value: Bool) {
        lock.withLock { drivesMeter = value }
    }

    func prepare(format: AudioStreamBasicDescription) {
        lock.withLock {
            isFloat = (format.mFormatFlags & kAudioFormatFlagIsFloat) != 0 && format.mBitsPerChannel == 32
            if format.mSampleRate > 0 { sampleRate = format.mSampleRate }
        }
    }

    /// Средний уровень трека, если измерено хотя бы ~8 с звука
    func measuredLevel() -> Float? {
        lock.withLock {
            guard gatedBlocks >= 20 else { return nil }
            return Float(10 * log10(max(gatedEnergy / Double(gatedBlocks), 1e-12)))
        }
    }

    func process(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        lock.lock()
        let isFloat = self.isFloat
        let sampleRate = self.sampleRate
        lock.unlock()
        guard isFloat, frames > 0 else { return }

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)

        // 1. Уровень исходного звука (каждый 2-й отсчёт)
        var energy: Double = 0
        var count = 0
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let values = data.assumingMemoryBound(to: Float.self)
            let total = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            var index = 0
            while index < total {
                let value = Double(values[index])
                energy += value * value
                index += 2
            }
            count += (total + 1) / 2
        }
        guard count > 0 else { return }

        lock.lock()
        // 2. Измерение громкости трека
        blockEnergy += energy
        blockSamples += count
        blockFrames += frames
        if Double(blockFrames) >= sampleRate * 0.4 {
            let meanSquare = blockEnergy / Double(max(blockSamples, 1))
            // Тише −45 дБ — пауза или затухание: в среднее не берём
            if meanSquare > 3.2e-5 {
                gatedEnergy += meanSquare
                gatedBlocks += 1
                // Пересчитываем нужное усиление примерно раз в 2 секунды звука
                if normalize, gatedBlocks >= 5, gatedBlocks % 5 == 0 {
                    let level = Float(10 * log10(max(gatedEnergy / Double(gatedBlocks), 1e-12)))
                    targetGain = AudioLevelMeter.gain(for: level)
                }
            }
            blockEnergy = 0
            blockSamples = 0
            blockFrames = 0
        }
        // 3. Плавно ведём усиление к цели (около 2 секунд, без «ступенек»)
        let startGain = gain
        let alpha = Float(min(Double(frames) / (sampleRate * 0.7), 1))
        var endGain = startGain + (targetGain - startGain) * alpha
        if !endGain.isFinite || endGain <= 0 { endGain = 1 }
        gain = endGain
        let drives = drivesMeter
        lock.unlock()

        // 4. Эквалайзер (у каждого канала своя память фильтров; звук бывает и чередующимся, и по каналам)
        let equalizerGain = equalizer.beginBlock(frames: frames, sampleRate: sampleRate)
        if equalizerGain != nil {
            var channel = 0
            for buffer in buffers {
                guard let data = buffer.mData else { continue }
                let values = data.assumingMemoryBound(to: Float.self)
                let channels = max(Int(buffer.mNumberChannels), 1)
                let bufferFrames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / channels
                for offset in 0..<channels {
                    equalizer.process(values + offset, frames: bufferFrames, stride: channels, channel: channel + offset)
                }
                channel += channels
            }
        }
        // При подъёме полос эквалайзер чуть снижает общую громкость — входит в общее усиление
        let startScale = startGain * (equalizerGain?.start ?? 1)
        let endScale = endGain * (equalizerGain?.end ?? 1)

        // 5. Применяем усиление (с мягким ограничителем, если поднимаем тихий трек или работает эквалайзер)
        let needsWork = equalizerGain != nil || abs(startScale - 1) > 0.001 || abs(endScale - 1) > 0.001
        var outEnergy: Double = 0
        var outCount = 0
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let values = data.assumingMemoryBound(to: Float.self)
            let total = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            guard total > 0 else { continue }
            if needsWork {
                let delta = (endScale - startScale) / Float(total)
                var current = startScale
                for index in 0..<total {
                    var sample = values[index] * current
                    let magnitude = abs(sample)
                    if magnitude > 0.9 {
                        // Мягкое ограничение: громкие пики не «трещат»
                        let limited = 0.9 + 0.1 * tanhf((magnitude - 0.9) / 0.1)
                        sample = sample < 0 ? -limited : limited
                    }
                    values[index] = sample
                    current += delta
                }
            }
            if drives {
                var index = 0
                while index < total {
                    let value = Double(values[index])
                    outEnergy += value * value
                    index += 4
                }
                outCount += (total + 3) / 4
            }
        }
        if drives, outCount > 0 {
            AudioLevelMeter.shared.push(rms: Float((outEnergy / Double(outCount)).squareRoot()))
        }
    }
}
