/// В приложении ту же песню среди других роликов выбирает `AppleSongPlayback`, а за ним тянется весь каталог Apple Music.
/// Проверке YouTube хватает близкой длительности
enum AppleSongPlayback {
    static func sameSong(as track: YouTubeTrack, in candidates: [YouTubeTrack]) -> YouTubeTrack? {
        candidates.first { abs($0.duration - track.duration) <= max(8, track.duration / 20) }
    }
}
