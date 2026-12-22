import Foundation

/// Отсев «плохих» версий песен: караоке, каверы, ускоренные/замедленные, живые записи, часовые повторы и т. п.
/// Для радио (песни из Apple Music) и для подбора звука на YouTube к песне Apple Music
enum TrackQuality {
    /// Версии, которых не должно быть в радио, даже если они есть в каталоге Apple Music
    private static let poolMarkers: [String] = [
        "karaoke", "караоке", "instrumental", "инструментал", "минус", "minus one", "backing track",
        "sped up", "speed up", "speedup", "slowed", "reverb", "8d", "nightcore", "acapella", "a cappella",
        "tiktok version", "bass boosted", "daycore"
    ]

    /// Чего не должно быть в ролике YouTube, если этого нет в названии самой песни
    private static let videoMarkers: [String] = poolMarkers + [
        "cover", "кавер", "covered by", "live", "концерт", "concert", "живое", "вживую", "acoustic", "акустика",
        "remix", "ремикс", "mashup", "мэшап", "megamix", "parody", "пародия", "reaction", "реакция", "разбор",
        "tutorial", "урок", "lesson", "piano version", "guitar cover", "drum cover", "fan made", "fanmade",
        "1 hour", "1 час", "10 hours", "loop", "edit audio", "type beat", "перевод", "translation", "shorts"
    ]

    /// Версия песни, которой не место в радио (караоке, ускоренная и т. п.)
    static func isJunkVersion(_ title: String) -> Bool {
        let words = normalizedWords(title)
        return poolMarkers.contains { contains(words, $0) }
    }

    /// В названии ролика есть пометка «плохой» версии, которой нет в названии песни
    /// («Song (Cover)» к «Song», но не «Live Forever (Live)» к «Live Forever (Live)»)
    static func introducesJunk(candidate: String, original: String) -> Bool {
        let have = normalizedWords(candidate)
        let wanted = normalizedWords(original)
        return videoMarkers.contains { contains(have, $0) && !contains(wanted, $0) }
    }

    /// Допустимая разница длительностей, секунд: у клипа бывает вступление, но не вдвое длиннее
    static func allowedGap(_ seconds: Int) -> Int {
        max(40, seconds / 4)
    }

    /// Строка из слов (буквы и цифры) через пробел, с пробелами по краям — для поиска целых слов и фраз
    private static func normalizedWords(_ text: String) -> String {
        let lowered = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        var words: [String] = []
        var current = ""
        for character in lowered {
            if character.isLetter || character.isNumber {
                current.append(character)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        return " " + words.joined(separator: " ") + " "
    }

    private static func contains(_ words: String, _ marker: String) -> Bool {
        words.contains(" " + marker + " ")
    }
}
