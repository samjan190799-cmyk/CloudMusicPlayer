import Foundation

/// Подходит ли песня станции. Владелец прислал «Русский поп», где играл 50 Cent: чужие песни приходят из сборных
/// плейлистов и «похожего», поэтому жанр проверяем у каждой песни. Что для этого есть:
/// — на русских станциях — язык песни и справочник, кто что поёт (`RussianArtists`): работает без сети;
/// — жанр песни в Apple Music (`AppleSong.genres`): приходит вместе с обложкой.
/// Жанр неизвестен — верим источнику: молчащая станция хуже
enum RadioGuard {
    /// Правила изменились — очередь, которую подобрали по старым, после перезапуска подбирается заново
    static let version = 1

    /// `original` — та же песня, как она подписана на YouTube: в Apple Music русское название бывает латиницей.
    /// `isChecked` — песня из редакторского плейлиста: там отсеиваем только явно чужое
    static func fits(_ song: AppleSong, on station: RadioStation, original: AppleSong? = nil, isChecked: Bool = false) -> Bool {
        if isHoliday(song.title), !isHolidaySeason(Date()) { return false }
        let title = (original ?? song).title, artist = (original ?? song).artist
        let genres = song.genres ?? []
        let main = Genre.of(genres.prefix(1))
        if let wanted = station.scene {
            if let known = scene(of: song) ?? original.flatMap({ scene(of: $0) }) {
                guard known.contains(wanted) else { return false }
                // Поёт и поп, и рэп — решает сама песня
                guard known == [.pop, .rap] else { return true }
                return !main.contains(wanted == .pop ? .hipHop : .pop)
            }
            // Неизвестный исполнитель: чужую песню выдаёт язык
            guard isRussian(title) else { return false }
        } else if !isChecked, station.isGenre, isRussian(title) || isRussian(artist) {
            return false
        }
        guard let rule = rules[station.id] else { return true }
        guard main.isDisjoint(with: rule.alien) else { return false }
        let all = Genre.of(genres[...])
        return isChecked || rule.own.isEmpty || all.isEmpty || !all.isDisjoint(with: rule.own)
    }

    /// Язык видно по буквам в подписи ролика, но после разбора названия их уже может не быть: «BTS (방탄소년단) 'SWIM'».
    /// У корейской поп-музыки своя станция, и на «Поп» ей не место; из непроверенных источников не берём и прочее,
    /// что подписано не латиницей: в чужом плейлисте «Alternative rock» бывает и тайский рок
    static func fits(video: YouTubeTrack, on station: RadioStation, isChecked: Bool) -> Bool {
        guard station.isGenre, station.scene == nil, station.id != "g51" else { return true }
        let caption = video.title + " " + video.uploader
        if station.id == "g14", koreanCaption?.matches(caption) == true { return false }
        return isChecked || easternLetters?.matches(caption) != true
    }

    /// «M/V» вместо «Music Video» пишут в Корее
    private static let koreanCaption = try? NSRegularExpression(pattern: "\\p{Hangul}|\\bM/V\\b")
    private static let easternLetters = try? NSRegularExpression(
        pattern: "[\\p{Hangul}\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Thai}\\p{Arabic}\\p{Hebrew}\\p{Devanagari}\\p{Tamil}\\p{Telugu}\\p{Bengali}]{2}"
    )

    // MARK: Жанры Apple Music

    /// Названия жанров приходят по-английски или по-русски — зависит от страны
    enum Genre: String, CaseIterable {
        case hipHop = "\\b(hip-?\\s?hop|rap|trap|grime|хип-?\\s?хоп|рэп)\\b"
        case pop = "\\b(pop|поп)\\b"
        case rock = "\\b(rock|рок)\\b"
        case metal = "\\b(metal|метал)"
        case alternative = "\\b(alternative|indie|punk|grunge|emo|new wave|goth|альтернатив|инди|панк|гранж|эмо\\b|новая волна)"
        case electronic = "\\b(electr|techno|trance|house|dubstep|ambient|downtempo|breakbeat|jungle|drum|idm|industrial|garage|электр|техно|транс\\b|хаус|дабстеп|эмбиент|даунтемпо|брейкбит|драм|индастриал)"
        case dance = "\\b(dance|disco|танцевальн\\w*|диско)\\b"
        case soul = "r\\s?&\\s?b|\\b(rnb|soul|funk|motown|соул|фанк|ритм-н-блюз)"
        case jazz = "\\b(jazz|bebop|bop|swing|big band|bossa|ragtime|джаз|бибоп|свинг|босса)"
        case blues = "\\b(blues|блюз)"
        case vocal = "\\b(vocal|easy listening|standards|crooners|вокал|л[её]гкая музыка|эстрад)"
        case classical = "\\b(classical|opera|orchestral|chamber|baroque|choral|piano|romantic era|renaissance|опер|оркестр|камерн|барокко|хоров|фортепиано|классическая музыка|классическая$|классика)"
        case newAge = "\\b(new age|healing|meditation|relaxation|nature|нью-?\\s?эйдж|медитац|релакс|звуки природы)"
        case instrumental = "\\b(instrumental|инструментал)"
        case reggae = "\\b(reggae|dancehall|ska|dub|rocksteady|регги|дэнсхолл|дансхолл|ска|даб)\\b"
        case latin = "\\b(latin|reggaeton|salsa|bachata|mexican|urbano|español|spanish|tropical|cumbia|flamenco|tango|bolero|música|латин|реггетон|сальса|бачата|фламенко|танго)"
        case korean = "\\b[kк]-?\\s?(pop|поп)\\b|\\b(korean|корейск)"
        case soundtrack = "\\b(soundtrack|original score|musical|disney|anime|broadway|саундтрек|мюзикл|дисней|аниме|музыка из фильмов|кино)"
        case chanson = "chanson|шансон"
        case folk = "\\b(folk|country|bluegrass|singer|songwriter|фолк|кантри|народн|авторск|бард)"
        case holiday = "\\b(holiday|christmas|праздн|рождеств|новогодн)"
        /// Не музыка для радио: детское, юмор, караоке, фитнес-каверы, книги и проповеди
        case other = "\\b(children|kids|comedy|novelty|karaoke|fitness|workout|spoken|audiobook|podcast|christian|gospel|детск|комед|юмор|караоке|фитнес|аудиокниг|подкаст|разговорн|христианск|госпел)"

        private static let patterns: [(genre: Genre, regex: NSRegularExpression)] = allCases.compactMap { genre in
            (try? NSRegularExpression(pattern: genre.rawValue, options: .caseInsensitive)).map { (genre, $0) }
        }

        static func of(_ names: ArraySlice<String>) -> Set<Genre> {
            Set(patterns.filter { pattern in names.contains { pattern.regex.matches($0) } }.map { $0.genre })
        }
    }

    /// Жанры станции: `own` — нужен хотя бы один (пусто — любой), `alien` — главный жанр песни таким быть не может
    private struct Rule {
        var own: Set<Genre> = []
        var alien: Set<Genre> = [.other, .holiday]
    }

    private static let rules: [String: Rule] = [
        "rrupop": Rule(alien: [.hipHop, .rock, .metal, .alternative, .chanson, .jazz, .classical, .latin, .korean, .other, .holiday]),
        "rrurap": Rule(own: [.hipHop]),
        "schanson": Rule(alien: [.hipHop, .rock, .metal, .alternative, .electronic, .dance, .soul, .classical, .latin, .korean, .other, .holiday]),
        "g18": Rule(own: [.hipHop]),
        "g14": Rule(own: [.pop, .dance, .soul, .electronic, .alternative, .latin, .vocal, .soundtrack, .folk],
                    alien: [.hipHop, .metal, .classical, .jazz, .chanson, .korean, .other, .holiday]),
        "g21": Rule(own: [.rock, .metal, .alternative]),
        "g7": Rule(own: [.electronic, .dance]),
        "g17": Rule(own: [.dance, .electronic, .pop]),
        "ptechhouse": Rule(own: [.electronic, .dance]),
        "ptechno": Rule(own: [.electronic, .dance]),
        "g15": Rule(own: [.soul]),
        "g20": Rule(own: [.alternative, .rock]),
        "g1153": Rule(own: [.metal, .rock]),
        "g11": Rule(own: [.jazz, .blues, .vocal]),
        "g5": Rule(own: [.classical, .instrumental, .newAge]),
        "g24": Rule(own: [.reggae]),
        "g12": Rule(own: [.latin]),
        "g51": Rule(own: [.korean]),
        // Песни из мультфильмов у Apple Music — «детские», а «Хо-хо-хо» бывает и в кино
        "g16": Rule(own: [.soundtrack, .classical, .instrumental, .newAge], alien: []),
        "mchill": Rule(alien: [.metal, .other, .holiday]),
        "mworkout": Rule(alien: [.classical, .jazz, .newAge, .other, .holiday]),
        "mgym": Rule(alien: [.classical, .jazz, .newAge, .other, .holiday]),
        "mparty": Rule(alien: [.classical, .jazz, .newAge, .metal, .other, .holiday]),
        "mfocus": Rule(alien: [.metal, .other, .holiday]),
        "mdrive": Rule(alien: [.classical, .newAge, .other, .holiday]),
        "mlove": Rule(alien: [.metal, .hipHop, .other, .holiday]),
        "msad": Rule(alien: [.metal, .dance, .other, .holiday]),
        "msleep": Rule(alien: [.metal, .hipHop, .dance, .holiday])
    ]

    // MARK: Русские станции

    /// Гости в названии: «Дни и ночи (feat. Юлия Савичева)»
    private static let guests = try? NSRegularExpression(pattern: "\\b(?:feat|ft|при уч\\w*)\\.?\\s+([^()\\[\\]]+)", options: .caseInsensitive)

    /// Что поёт исполнитель. Имён в подписи бывает несколько — решает первое знакомое. Имя ищем и в названии: их меняют
    /// местами («Прованс - Ёлка»), а бывает, что подписан канал («Мурат Насыров Я это ты»)
    private static func scene(of song: AppleSong) -> RussianArtists.Scene? {
        var names = [song.artist] + WaveBuilder.artists(in: song.artist.replacingOccurrences(of: "/", with: ", "))
        if let match = guests?.firstMatch(in: song.title, range: NSRange(song.title.startIndex..., in: song.title)),
           let range = Range(match.range(at: 1), in: song.title) {
            names += WaveBuilder.artists(in: String(song.title[range]))
        }
        // Без русских букв это чаще совпадение: «Asia - Heat Of The Moment» — не группа «Азия»
        if isRussian(song.title) || isRussian(song.artist) {
            names.append(song.title)
            let words = song.title.split(separator: " ")
            for count in [2, 3] where words.count > count {
                names += [words.prefix(count), words.suffix(count)].map { $0.joined(separator: " ") }
            }
        }
        for name in names {
            if let scene = RussianArtists.scene(of: name) { return scene }
        }
        return nil
    }

    private static let latinWord = try? NSRegularExpression(pattern: "[a-z]{2}", options: .caseInsensitive)
    private static let russianWord = try? NSRegularExpression(pattern: "[а-яё]{2}", options: .caseInsensitive)
    /// Слова, которыми русские каналы и сам YouTube подписывают чужие песни: «In Da Club (перевод)», «HYBE LABELS и ещё 3»
    private static let captionWords = try? NSRegularExpression(
        pattern: "\\b(перевод|текст|премьера|клип|песн|хит|слова|ремикс|субтитр|кавер|официальн|видео|трек|музык|караоке|минус|"
            + "саундтрек|из фильма|русск|версия|лирика|ещ[её]\\b)\\w*",
        options: .caseInsensitive
    )
    /// Буквы соседних алфавитов: украинского, казахского, татарского, сербского…
    private static let foreignLetters = CharacterSet(charactersIn: "іїєґўәғқңөұүһҗђјљњћџѓќѕІЇЄҐЎӘҒҚҢӨҰҮҺҖЂЈЉЊЋЏЃЌЅ")

    static func isRussian(_ title: String) -> Bool {
        guard title.rangeOfCharacter(from: foreignLetters) == nil else { return false }
        guard latinWord?.matches(title) == true else { return russianWord?.matches(title) ?? false }
        let range = NSRange(title.startIndex..., in: title)
        let own = captionWords?.stringByReplacingMatches(in: title, range: range, withTemplate: " ") ?? title
        return russianWord?.matches(own) ?? false
    }

    // MARK: Новогоднее

    private static let holidayWords = try? NSRegularExpression(
        pattern: "\\b(christmas|x-?mas|santa claus|santa baby|jingle bells?|let it snow|feliz navidad|winter wonderland|"
            + "новогодн|новый год|новым годом|рождеств|дед мороз)",
        options: .caseInsensitive
    )

    private static func isHoliday(_ title: String) -> Bool {
        holidayWords?.matches(title) ?? false
    }

    /// С декабря до старого Нового года
    static func isHolidaySeason(_ date: Date) -> Bool {
        let day = Calendar.current.dateComponents([.month, .day], from: date)
        return day.month == 12 || (day.month == 1 && (day.day ?? 31) <= 14)
    }

    // MARK: Плейлисты из поиска

    /// Название плейлиста говорит о жанре станции. «Хиты 2000-х» на «Русский поп» не годятся: там поют все
    static func suits(playlist title: String, _ station: RadioStation) -> Bool {
        func has(_ pattern: String) -> Bool {
            title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        if has("karaoke|караоке|cover|кавер|remix|ремикс|nightcore|slowed|sped up|type beat|podcast|подкаст|tutorial|reaction|\\b8d\\b") { return false }
        if has("christmas|x-?mas|новогод|рождеств|\\bkids\\b|children|classroom|nursery|детск") { return false }
        if station.scene == nil, has("bollywood|hindi|punjabi|tamil|telugu|arab|turk|türk|indonesia|pinoy|brasil|brazil|russian|русск") { return false }
        guard let words = playlistWords[station.id] else { return true }
        return has(words.own) && !(words.alien.map(has) ?? false)
    }

    /// Почти весь плейлист — один исполнитель
    static func isOneArtist(_ artists: [String]) -> Bool {
        let counts = Dictionary(artists.map { ($0, 1) }, uniquingKeysWith: +)
        return artists.count >= 8 && (counts.values.max() ?? 0) * 5 > artists.count * 2
    }

    private static let playlistWords: [String: (own: String, alien: String?)] = [
        "rrupop": ("русск|russian|росси", "рэп|реп\\b|\\brap\\b|рок\\b|\\brock|шансон|кирг|казах|узбек|армян|зарубеж"),
        "rrurap": ("рэп|\\bреп\\b|русск\\w* хип|russian (rap|hip)", "кирг|казах|узбек|армян|зарубеж|америк"),
        "schanson": ("шансон|круг", "франц|french"),
        "g18": ("hip ?-?hop|\\brap\\b|хип-?\\s?хоп|рэп", "r ?& ?b|\\brnb\\b|lo-?fi"),
        "g14": ("\\bpop\\b|\\bпоп", "\\bk-?\\s?pop|rock|rap\\b"),
        "g21": ("\\brock\\b|\\bрок", "\\bpop\\b"),
        "g7": ("electr|\\bedm\\b|trance|электр", nil),
        "g17": ("\\bdance\\b|eurodance|танцевальн", nil),
        "ptechhouse": ("tech ?-?house", nil),
        "ptechno": ("techno", nil),
        "g15": ("r ?& ?b|\\brnb\\b", "hip ?-?hop|\\brap\\b"),
        "g20": ("alternative|\\balt\\b|indie|grunge|альтернатив|инди", nil),
        "g1153": ("metal|метал", nil),
        "g11": ("jazz|джаз", nil),
        "g5": ("classical|piano|классическ", nil),
        "g24": ("reggae|регги", nil),
        "g12": ("latin|reggaeton|spanish|латин|реггетон", nil),
        "g51": ("k-?\\s?pop", nil),
        "g16": ("soundtrack|movie|film|score|саундтрек|кино", nil)
    ]
}

extension RadioStation {
    /// Русская станция: что на ней поют
    var scene: RussianArtists.Scene? {
        switch id {
        case "rrupop": return .pop
        case "rrurap": return .rap
        case "schanson": return .chanson
        default: return nil
        }
    }

    /// Жанр, а не настроение
    var isGenre: Bool {
        if case .mood = kind { return false }
        return true
    }
}

private extension NSRegularExpression {
    func matches(_ text: String) -> Bool {
        firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
