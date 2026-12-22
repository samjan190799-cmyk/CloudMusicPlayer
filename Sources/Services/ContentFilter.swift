import Foundation

/// Фильтр содержания для музыки, которую приложение подбирает само (радио по жанру и настроению, «Моя волна»,
/// «Похожие»): без ненормативной лексики (пометка Explicit в Apple Music) и без сатанинского и оккультного.
/// Поиск, чарты, своя медиатека и эфир радиостанций не фильтруются — там человек выбирает сам
enum ContentFilter {
    static let explicitKey = "filterExplicitSongs"
    static let darkKey = "filterDarkSongs"

    /// Без песен с пометкой Explicit (по умолчанию — да)
    static var hidesExplicit: Bool {
        UserDefaults.standard.object(forKey: explicitKey) as? Bool ?? true
    }

    /// Без сатанинского и оккультного (по умолчанию — да)
    static var hidesDark: Bool {
        UserDefaults.standard.object(forKey: darkKey) as? Bool ?? true
    }

    /// Станции, которых нет при включённом фильтре: в метале такой тематики больше всего
    static let darkStationIDs: Set<String> = ["g1153"]

    static func allows(_ song: AppleSong) -> Bool {
        if hidesExplicit && song.isExplicit == true { return false }
        if hidesDark && isDark(title: song.title, artist: song.artist, album: song.album) { return false }
        return true
    }

    static func allows(_ station: RadioStation) -> Bool {
        !(hidesDark && darkStationIDs.contains(station.id))
    }

    // MARK: Сатанинское и оккультное

    /// Целые слова (латиница)
    private static let darkWords: Set<String> = [
        "satan", "satans", "satanic", "satanist", "satanism", "lucifer", "luciferian", "devil", "devils", "demon",
        "demons", "demonic", "antichrist", "hell", "hells", "hellfire", "666", "occult", "baphomet", "beelzebub",
        "witchcraft", "necronomicon", "ад", "ада", "аду", "адом"
    ]

    /// Начала слов (кириллица и армянский: окончания меняются)
    private static let darkStems: [String] = [
        "сатан", "дьявол", "демон", "люцифер", "антихрист", "бесовск", "оккульт", "вельзевул", "преисподн",
        "сатанист", "колдовств", "սատան"
    ]

    /// Исполнители, у которых сатанинская или оккультная тематика — основная
    private static let darkArtists: Set<String> = [
        "ghost", "behemoth", "deicide", "mayhem", "gorgoroth", "marduk", "watain", "dark funeral", "cradle of filth",
        "venom", "belphegor", "marilyn manson", "burzum", "dimmu borgir", "rotting christ", "king diamond",
        "mercyful fate", "slayer", "morbid angel", "glorior belli", "acherontas", "batushka"
    ].reduce(into: Set<String>()) { $0.insert(AppleMusicCatalog.normalized($1)) }

    static func isDark(title: String, artist: String, album: String?) -> Bool {
        if darkArtists.contains(WaveBuilder.artistKey(artist)) { return true }
        let text = [title, album ?? ""].joined(separator: " ").lowercased().replacingOccurrences(of: "ё", with: "е")
        var word = ""
        var words: [String] = []
        for character in text {
            if character.isLetter || character.isNumber {
                word.append(character)
            } else if !word.isEmpty {
                words.append(word)
                word = ""
            }
        }
        if !word.isEmpty { words.append(word) }
        return words.contains { word in
            darkWords.contains(word) || darkStems.contains { word.hasPrefix($0) }
        }
    }
}
