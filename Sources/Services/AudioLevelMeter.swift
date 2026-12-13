import Foundation
import AVFoundation
import MediaToolbox

/// Громкость того, что сейчас звучит, — для «живой» полосы в плеере.
/// Подключается к AVPlayerItem через MTAudioProcessingTap (после микшера) и считает RMS каждого куска звука.
/// Значения читает полоса из TimelineView — без @Published, чтобы интерфейс не перерисовывался лишний раз.
final class AudioLevelMeter {
    static let shared = AudioLevelMeter()

    private let lock = NSLock()
    private var smoothed: Float = 0
    private var lastUpdate = Date.distantPast
    /// id элемента, к которому подключена прослушка
    private weak var attachedItem: AVPlayerItem?

    private init() {}

    /// Текущая громкость 0…1 (плавная); nil — прослушки нет или звук давно не приходил
    var level: CGFloat? {
        lock.withLock {
            guard Date().timeIntervalSince(lastUpdate) < 0.5 else { return nil }
            return CGFloat(min(max(smoothed, 0), 1))
        }
    }

    /// Подключить прослушку к новому треку
    func attach(to item: AVPlayerItem) {
        guard attachedItem !== item else { return }
        attachedItem = item
        lock.withLock {
            smoothed = 0
            lastUpdate = .distantPast
        }
        Task { [weak self, weak item] in
            guard let item = item,
                  let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
            await MainActor.run {
                guard let self = self, self.attachedItem === item else { return }
                self.installTap(on: item, track: track)
            }
        }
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

    private func installTap(on item: AVPlayerItem, track: AVAssetTrack) {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(self).toOpaque(),
            init: { _, clientInfo, storageOut in
                storageOut.pointee = clientInfo
            },
            finalize: nil,
            prepare: nil,
            unprepare: nil,
            process: { tap, frameCount, _, bufferList, framesOut, flagsOut in
                let status = MTAudioProcessingTapGetSourceAudio(tap, frameCount, bufferList, flagsOut, nil, framesOut)
                guard status == noErr else { return }
                var energy: Float = 0
                var count = 0
                for buffer in UnsafeMutableAudioBufferListPointer(bufferList) {
                    guard let data = buffer.mData else { continue }
                    let values = data.assumingMemoryBound(to: Float.self)
                    let total = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                    var index = 0
                    // Каждый 4-й отсчёт — для громкости этого достаточно
                    while index < total {
                        energy += values[index] * values[index]
                        index += 4
                    }
                    count += (total + 3) / 4
                }
                guard count > 0 else { return }
                let meter = Unmanaged<AudioLevelMeter>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                meter.push(rms: (energy / Float(count)).squareRoot())
            }
        )
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap) == noErr,
              let created = tap else {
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
