package androidx.media3.exoplayer

import androidx.media3.common.C
import androidx.media3.common.Player

/** То же, что `androidx.media3.common.Player` рядом: имена Media3 на компьютере, играет `SoundPlayer` */
interface ExoPlayer : Player {
    /** В конце песни или эфира встать на паузу, а не идти дальше */
    var pauseAtEndOfMediaItems: Boolean
    /** Готовить ли начало следующей песни заранее */
    var preloadConfiguration: PreloadConfiguration
    /** null — звук ещё не распознан */
    val audioFormat: Format?

    class PreloadConfiguration(val targetPreloadDurationUs: Long) {
        companion object { val DEFAULT = PreloadConfiguration(C.TIME_UNSET) }
    }

    class Format(val sampleRate: Int)
}
