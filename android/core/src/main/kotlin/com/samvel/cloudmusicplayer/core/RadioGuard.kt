package com.samvel.cloudmusicplayer.core

import com.samvel.cloudmusicplayer.core.RussianArtists.Scene
import java.util.Calendar

/**
 * Подходит ли песня станции: на «Русском попе» однажды играл 50 Cent. Чужое приходит из сборных плейлистов и
 * «похожего», поэтому проверяем каждую песню: на русских станциях — язык и справочник, кто что поёт (`RussianArtists`),
 * на остальных — жанр, если он известен. Жанр неизвестен — верим источнику: молчащая станция хуже
 */
object RadioGuard {
    /** Правила изменились — очередь, которую подобрали по старым, после перезапуска подбирается заново */
    const val VERSION = 1

    /**
     * `original` — та же песня, как она подписана на YouTube: в каталоге русское название бывает латиницей.
     * `isChecked` — песня из редакторского плейлиста: там отсеиваем только явно чужое
     */
    fun fits(song: Song, station: RadioStation, original: Song? = null, isChecked: Boolean = false): Boolean {
        if (isHoliday(song.title) && !isHolidaySeason()) return false
        val shown = original ?: song
        val main = Genre.of(song.genres.take(1))
        val wanted = station.scene
        if (wanted != null) {
            val known = scene(song) ?: original?.let(::scene)
            if (known != null) {
                if (wanted !in known) return false
                // Поёт и поп, и рэп — решает сама песня
                if (known != setOf(Scene.Pop, Scene.Rap)) return true
                return (if (wanted == Scene.Pop) Genre.HipHop else Genre.Pop) !in main
            }
            // Неизвестный исполнитель: чужую песню выдаёт язык
            if (!isRussian(shown.title)) return false
        } else if (!isChecked && station.isGenre && (isRussian(shown.title) || isRussian(shown.artist))) {
            return false
        }
        val rule = rules[station.id] ?: return true
        if (main.any { it in rule.alien }) return false
        val all = Genre.of(song.genres)
        return isChecked || rule.own.isEmpty() || all.isEmpty() || all.any { it in rule.own }
    }

    /**
     * Язык видно по буквам в подписи ролика, но после разбора названия их уже может не быть: «BTS (방탄소년단) 'SWIM'».
     * У корейской поп-музыки своя станция, и на «Поп» ей не место
     */
    fun fits(video: Video, station: RadioStation, isChecked: Boolean): Boolean {
        if (!station.isGenre || station.scene != null || station.id == "g51") return true
        val caption = "${video.title} ${video.channel}"
        if (station.id == "g14" && (koreanCaption.containsMatchIn(caption) || hasLetters(caption, korean, 1))) return false
        return isChecked || !hasLetters(caption, eastern, 2)
    }

    /** «M/V» вместо «Music Video» пишут в Корее */
    private val koreanCaption = rx("""\bM/V\b""")
    private val korean = setOf(Character.UnicodeScript.HANGUL)
    private val eastern = setOf(
        Character.UnicodeScript.HANGUL, Character.UnicodeScript.HAN, Character.UnicodeScript.HIRAGANA, Character.UnicodeScript.KATAKANA,
        Character.UnicodeScript.THAI, Character.UnicodeScript.ARABIC, Character.UnicodeScript.HEBREW, Character.UnicodeScript.DEVANAGARI,
        Character.UnicodeScript.TAMIL, Character.UnicodeScript.TELUGU, Character.UnicodeScript.BENGALI,
    )

    private fun hasLetters(text: String, scripts: Set<Character.UnicodeScript>, inRow: Int): Boolean {
        var count = 0
        for (code in text.codePoints().toArray()) {
            count = if (code > 0x500 && Character.UnicodeScript.of(code) in scripts) count + 1 else 0
            if (count >= inRow) return true
        }
        return false
    }

    // MARK: Жанры каталога: приходят по-английски или по-русски, это зависит от страны

    enum class Genre(pattern: String) {
        HipHop("""\b(hip-?\s?hop|rap|trap|grime|хип-?\s?хоп|рэп)\b"""),
        Pop("""\b(pop|поп)\b"""),
        Rock("""\b(rock|рок)\b"""),
        Metal("""\b(metal|метал)"""),
        Alternative("""\b(alternative|indie|punk|grunge|emo|new wave|goth|альтернатив|инди|панк|гранж|эмо\b|новая волна)"""),
        Electronic("""\b(electr|techno|trance|house|dubstep|ambient|downtempo|breakbeat|jungle|drum|idm|industrial|garage|электр|техно|транс\b|хаус|дабстеп|эмбиент|даунтемпо|брейкбит|драм|индастриал)"""),
        Dance("""\b(dance|disco|танцевальн\w*|диско)\b"""),
        Soul("""r\s?&\s?b|\b(rnb|soul|funk|motown|соул|фанк|ритм-н-блюз)"""),
        Jazz("""\b(jazz|bebop|bop|swing|big band|bossa|ragtime|джаз|бибоп|свинг|босса)"""),
        Blues("""\b(blues|блюз)"""),
        Vocal("""\b(vocal|easy listening|standards|crooners|вокал|л[её]гкая музыка|эстрад)"""),
        Classical("""\b(classical|opera|orchestral|chamber|baroque|choral|piano|romantic era|renaissance|опер|оркестр|камерн|барокко|хоров|фортепиано|классическая музыка|классическая$|классика)"""),
        NewAge("""\b(new age|healing|meditation|relaxation|nature|нью-?\s?эйдж|медитац|релакс|звуки природы)"""),
        Instrumental("""\b(instrumental|инструментал)"""),
        Reggae("""\b(reggae|dancehall|ska|dub|rocksteady|регги|дэнсхолл|дансхолл|ска|даб)\b"""),
        Latin("""\b(latin|reggaeton|salsa|bachata|mexican|urbano|español|spanish|tropical|cumbia|flamenco|tango|bolero|música|латин|реггетон|сальса|бачата|фламенко|танго)"""),
        Korean("""\b[kк]-?\s?(pop|поп)\b|\b(korean|корейск)"""),
        Soundtrack("""\b(soundtrack|original score|musical|disney|anime|broadway|саундтрек|мюзикл|дисней|аниме|музыка из фильмов|кино)"""),
        Chanson("""chanson|шансон"""),
        Folk("""\b(folk|country|bluegrass|singer|songwriter|фолк|кантри|народн|авторск|бард)"""),
        Holiday("""\b(holiday|christmas|праздн|рождеств|новогодн)"""),
        /** Не музыка для радио: детское, юмор, караоке, фитнес-каверы, книги и проповеди */
        Other("""\b(children|kids|comedy|novelty|karaoke|fitness|workout|spoken|audiobook|podcast|christian|gospel|детск|комед|юмор|караоке|фитнес|аудиокниг|подкаст|разговорн|христианск|госпел)""");

        private val regex = rx(pattern)

        companion object {
            fun of(names: List<String>): Set<Genre> =
                if (names.isEmpty()) emptySet() else entries.filterTo(HashSet()) { genre -> names.any(genre.regex::containsMatchIn) }
        }
    }

    /** `own` — нужен хотя бы один жанр (пусто — любой), `alien` — главный жанр песни таким быть не может */
    private class Rule(val own: Set<Genre> = emptySet(), val alien: Set<Genre> = setOf(Genre.Other, Genre.Holiday))

    private val rules: Map<String, Rule> = with(Genre) {
        val usual = setOf(Genre.Other, Genre.Holiday)
        mapOf(
            "rrupop" to Rule(alien = usual + setOf(Genre.HipHop, Genre.Rock, Genre.Metal, Genre.Alternative, Genre.Chanson, Genre.Jazz, Genre.Classical, Genre.Latin, Genre.Korean)),
            "rrurap" to Rule(own = setOf(Genre.HipHop)),
            "schanson" to Rule(alien = usual + setOf(Genre.HipHop, Genre.Rock, Genre.Metal, Genre.Alternative, Genre.Electronic, Genre.Dance, Genre.Soul, Genre.Classical, Genre.Latin, Genre.Korean)),
            "g18" to Rule(own = setOf(Genre.HipHop)),
            "g14" to Rule(
                own = setOf(Genre.Pop, Genre.Dance, Genre.Soul, Genre.Electronic, Genre.Alternative, Genre.Latin, Genre.Vocal, Genre.Soundtrack, Genre.Folk),
                alien = usual + setOf(Genre.HipHop, Genre.Metal, Genre.Classical, Genre.Jazz, Genre.Chanson, Genre.Korean),
            ),
            "g21" to Rule(own = setOf(Genre.Rock, Genre.Metal, Genre.Alternative)),
            "g7" to Rule(own = setOf(Genre.Electronic, Genre.Dance)),
            "g17" to Rule(own = setOf(Genre.Dance, Genre.Electronic, Genre.Pop)),
            "ptechhouse" to Rule(own = setOf(Genre.Electronic, Genre.Dance)),
            "ptechno" to Rule(own = setOf(Genre.Electronic, Genre.Dance)),
            "g15" to Rule(own = setOf(Genre.Soul)),
            "g20" to Rule(own = setOf(Genre.Alternative, Genre.Rock)),
            "g1153" to Rule(own = setOf(Genre.Metal, Genre.Rock)),
            "g11" to Rule(own = setOf(Genre.Jazz, Genre.Blues, Genre.Vocal)),
            "g5" to Rule(own = setOf(Genre.Classical, Genre.Instrumental, Genre.NewAge)),
            "g24" to Rule(own = setOf(Genre.Reggae)),
            "g12" to Rule(own = setOf(Genre.Latin)),
            "g51" to Rule(own = setOf(Genre.Korean)),
            // Песни из мультфильмов у каталога — «детские», а «Хо-хо-хо» бывает и в кино
            "g16" to Rule(own = setOf(Genre.Soundtrack, Genre.Classical, Genre.Instrumental, Genre.NewAge), alien = emptySet()),
            "mchill" to Rule(alien = usual + Genre.Metal),
            "mworkout" to Rule(alien = usual + setOf(Genre.Classical, Genre.Jazz, Genre.NewAge)),
            "mgym" to Rule(alien = usual + setOf(Genre.Classical, Genre.Jazz, Genre.NewAge)),
            "mparty" to Rule(alien = usual + setOf(Genre.Classical, Genre.Jazz, Genre.NewAge, Genre.Metal)),
            "mfocus" to Rule(alien = usual + Genre.Metal),
            "mdrive" to Rule(alien = usual + setOf(Genre.Classical, Genre.NewAge)),
            "mlove" to Rule(alien = usual + setOf(Genre.Metal, Genre.HipHop)),
            "msad" to Rule(alien = usual + setOf(Genre.Metal, Genre.Dance)),
            "msleep" to Rule(alien = setOf(Genre.Metal, Genre.HipHop, Genre.Dance, Genre.Holiday)),
        )
    }

    // MARK: Русские станции

    /** Гости в названии: «Дни и ночи (feat. Юлия Савичева)» */
    private val guests = rx("""\b(?:feat|ft|при уч\w*)\.?\s+([^()\[\]]+)""")

    /**
     * Что поёт исполнитель. Имён в подписи бывает несколько — решает первое знакомое. Имя ищем и в названии: их меняют
     * местами («Прованс - Ёлка»), а бывает, что подписан канал («Мурат Насыров Я это ты»)
     */
    private fun scene(song: Song): Set<Scene>? {
        val names = mutableListOf(song.artist)
        names += Names.all(song.artist.replace("/", ", "))
        guests.find(song.title)?.let { names += Names.all(it.groupValues[1]) }
        // Без русских букв это чаще совпадение: «Asia - Heat Of The Moment» — не группа «Азия»
        if (isRussian(song.title) || isRussian(song.artist)) {
            names += song.title
            val words = song.title.split(' ').filter { it.isNotEmpty() }
            for (count in 2..3) if (words.size > count) {
                names += words.take(count).joinToString(" ")
                names += words.takeLast(count).joinToString(" ")
            }
        }
        return names.firstNotNullOfOrNull(RussianArtists::scene)
    }

    private val latinWord = rx("[a-z]{2}")
    private val russianWord = rx("[а-яё]{2}")
    /** Слова, которыми русские каналы и сам YouTube подписывают чужие песни: «In Da Club (перевод)», «HYBE LABELS и ещё 3» */
    private val captionWords = rx(
        """\b(перевод|текст|премьера|клип|песн|хит|слова|ремикс|субтитр|кавер|официальн|видео|трек|музык|караоке|минус|саундтрек|из фильма|русск|версия|лирика|ещ[её]\b)\w*""",
    )
    /** Буквы соседних алфавитов: украинского, казахского, татарского, сербского… */
    private const val FOREIGN = "іїєґўәғқңөұүһҗђјљњћџѓќѕІЇЄҐЎӘҒҚҢӨҰҮҺҖЂЈЉЊЋЏЃЌЅ"

    fun isRussian(title: String): Boolean {
        if (title.any { it in FOREIGN }) return false
        if (!latinWord.containsMatchIn(title)) return russianWord.containsMatchIn(title)
        return russianWord.containsMatchIn(captionWords.replace(title, " "))
    }

    // MARK: Новогоднее

    private val holidayWords = rx(
        """\b(christmas|x-?mas|santa claus|santa baby|jingle bells?|let it snow|feliz navidad|winter wonderland|новогодн|новый год|новым годом|рождеств|дед мороз)""",
    )

    fun isHoliday(title: String) = holidayWords.containsMatchIn(title)

    /** С декабря до старого Нового года */
    fun isHolidaySeason(now: Calendar = Calendar.getInstance()): Boolean =
        now.get(Calendar.MONTH) == Calendar.DECEMBER || (now.get(Calendar.MONTH) == Calendar.JANUARY && now.get(Calendar.DAY_OF_MONTH) <= 14)

    // MARK: Плейлисты из поиска

    private val notRadio = rx("""karaoke|караоке|cover|кавер|remix|ремикс|nightcore|slowed|sped up|type beat|podcast|подкаст|tutorial|reaction|\b8d\b|christmas|x-?mas|новогод|рождеств|\bkids\b|children|classroom|nursery|детск""")
    private val otherCountries = rx("bollywood|hindi|punjabi|tamil|telugu|arab|turk|türk|indonesia|pinoy|brasil|brazil|russian|русск")

    /** Название плейлиста говорит о жанре станции. «Хиты 2000-х» на «Русский поп» не годятся: там поют все */
    fun suits(playlist: String, station: RadioStation): Boolean {
        if (notRadio.containsMatchIn(playlist) || (station.scene == null && otherCountries.containsMatchIn(playlist))) return false
        val (own, alien) = playlistWords[station.id] ?: return true
        return own.containsMatchIn(playlist) && alien?.containsMatchIn(playlist) != true
    }

    /** Почти весь плейлист — один исполнитель */
    fun isOneArtist(artists: List<String>): Boolean =
        artists.size >= 8 && (artists.groupingBy { it }.eachCount().values.maxOrNull() ?: 0) * 5 > artists.size * 2

    private val playlistWords: Map<String, Pair<Regex, Regex?>> = mapOf(
        "rrupop" to ("русск|russian|росси" to """рэп|реп\b|\brap\b|рок\b|\brock|шансон|кирг|казах|узбек|армян|зарубеж"""),
        "rrurap" to ("""рэп|\bреп\b|русск\w* хип|russian (rap|hip)""" to "кирг|казах|узбек|армян|зарубеж|америк"),
        "schanson" to ("шансон|круг" to "франц|french"),
        "g18" to ("""hip ?-?hop|\brap\b|хип-?\s?хоп|рэп""" to """r ?& ?b|\brnb\b|lo-?fi"""),
        "g14" to ("""\bpop\b|\bпоп""" to """\bk-?\s?pop|rock|rap\b"""),
        "g21" to ("""\brock\b|\bрок""" to """\bpop\b"""),
        "g7" to ("""electr|\bedm\b|trance|электр""" to null),
        "g17" to ("""\bdance\b|eurodance|танцевальн""" to null),
        "ptechhouse" to ("tech ?-?house" to null),
        "ptechno" to ("techno" to null),
        "g15" to ("""r ?& ?b|\brnb\b""" to """hip ?-?hop|\brap\b"""),
        "g20" to ("""alternative|\balt\b|indie|grunge|альтернатив|инди""" to null),
        "g1153" to ("metal|метал" to null),
        "g11" to ("jazz|джаз" to null),
        "g5" to ("classical|piano|классическ" to null),
        "g24" to ("reggae|регги" to null),
        "g12" to ("latin|reggaeton|spanish|латин|реггетон" to null),
        "g51" to ("""k-?\s?pop""" to null),
        "g16" to ("soundtrack|movie|film|score|саундтрек|кино" to null),
    ).mapValues { (_, words) -> rx(words.first) to words.second?.let(::rx) }
}
