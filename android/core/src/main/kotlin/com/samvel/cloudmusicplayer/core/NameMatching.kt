package com.samvel.cloudmusicplayer.core

/**
 * Сравнение имён и названий с точностью до транслита.
 * Apple Music пишет исполнителя кириллицей («Арам Асатрян») или армянскими буквами, а на YouTube тот же
 * исполнитель — латиницей («Aram Asatryan»). Оба имени сводятся к «скелету» — согласные латиницей без повторов:
 * «Арам Асатрян», «Aram Asatryan» и «Արամ Ասատրյան» дают один и тот же «rmstrn».
 */
object NameMatching {
    /** Кириллица и армянские буквы → латиница (как пишут имена: я → ya, х → kh) */
    private val letters: Map<Char, String> = mapOf(
        'а' to "a", 'б' to "b", 'в' to "v", 'г' to "g", 'д' to "d", 'е' to "e",
        'ё' to "yo", 'ж' to "zh", 'з' to "z", 'и' to "i", 'й' to "y", 'к' to "k",
        'л' to "l", 'м' to "m", 'н' to "n", 'о' to "o", 'п' to "p", 'р' to "r",
        'с' to "s", 'т' to "t", 'у' to "u", 'ф' to "f", 'х' to "kh", 'ц' to "ts",
        'ч' to "ch", 'ш' to "sh", 'щ' to "shch", 'ъ' to "", 'ы' to "y", 'ь' to "",
        'э' to "e", 'ю' to "yu", 'я' to "ya", 'і' to "i", 'ї' to "yi", 'є' to "ye",
        'ґ' to "g",
        'ա' to "a", 'բ' to "b", 'գ' to "g", 'դ' to "d", 'ե' to "e", 'զ' to "z",
        'է' to "e", 'ը' to "e", 'թ' to "t", 'ժ' to "zh", 'ի' to "i", 'լ' to "l",
        'խ' to "kh", 'ծ' to "ts", 'կ' to "k", 'հ' to "h", 'ձ' to "dz", 'ղ' to "gh",
        'ճ' to "ch", 'մ' to "m", 'յ' to "y", 'ն' to "n", 'շ' to "sh", 'ո' to "o",
        'չ' to "ch", 'պ' to "p", 'ջ' to "j", 'ռ' to "r", 'ս' to "s", 'վ' to "v",
        'տ' to "t", 'ր' to "r", 'ց' to "ts", 'ւ' to "u", 'փ' to "p", 'ք' to "k",
        'օ' to "o", 'ֆ' to "f", 'և' to "ev",
    )

    /** Всё латиницей, строчными (кириллица и армянский переводятся, остальное — как есть) */
    fun latinized(text: String): String = buildString {
        for (character in text.composed().lower()) append(letters[character] ?: character)
    }

    /** Только буквы и цифры, строчные: «MC Hammer!» → «mchammer» */
    fun normalized(text: String): String = buildString {
        for (code in text.lower().codePoints().toArray()) if (isAlnum(code)) appendCodePoint(code)
    }

    /** Имя латиницей для поискового запроса («Арам Асатрян» → «Aram Asatryan»); null — переводить нечего */
    fun latinName(text: String): String? {
        val latin = latinized(text)
        if (latin == text.composed().lower() || latin.isEmpty()) return null
        return latin.split(" ").joinToString(" ") { word -> word.replaceFirstChar { it.uppercase() } }
    }

    /** «Скелет» для сравнения: латиница, без диакритики, по словам; согласные без повторов */
    fun skeleton(text: String): String = latinized(text).withoutDiacritics().words().joinToString("") { consonants(it) }

    private val sounds = listOf(
        "shch" to "s", "sch" to "s", "sh" to "s", "ch" to "c", "ts" to "c", "tz" to "c", "zh" to "j",
        "kh" to "h", "gh" to "g", "ph" to "f", "dz" to "z", "ck" to "k", "q" to "k", "x" to "ks", "w" to "v",
    )

    /** Разные написания одного звука сводятся к одному («kh» и «h», «ts» и «c», «x» и «ks»), гласные убираются */
    private fun consonants(word: String): String {
        var text = word
        for ((from, to) in sounds) text = text.replace(from, to)
        val result = StringBuilder()
        var last: Char? = null
        for (character in text) {
            if (character in "aeiouy") continue
            // Звонкие и глухие парные согласные пишут по-разному (восточный и западный армянский: Vardi / Varti,
            // Partez / Bardez), для сравнения это один звук
            val sound = when (character) { 'b' -> 'p'; 'd' -> 't'; 'g' -> 'k'; else -> character }
            if (sound != last) result.append(sound)
            last = sound
        }
        return result.toString()
    }

    /** Слова, по которым часть названия — пометка о версии, а не название («Remix», «feat.», «Live»…) */
    private val versionWords = setOf(
        "feat", "ft", "featuring", "remix", "live", "version", "mix", "edit", "acoustic", "instrumental", "radio",
        "extended", "original", "cover", "demo", "deluxe", "bonus", "official", "video", "audio", "lyrics", "lyric",
        "karaoke", "slowed", "reverb", "sped", "boosted", "remake", "reprise", "ремикс", "версия", "клип", "караоке", "минус",
    )

    private fun isVersionNote(part: String) = part.words().any { it in versionWords || it.startsWith("remaster") }

    private val partSeparators = listOf("(", ")", "[", "]", "{", "}", "/", "|", " - ", " – ", " — ")

    /**
     * Названия песни в подписи: основное и то, что в скобках или после «/», «|», « - »
     * («Varteri Bardez / Yes Tsarav Em» — два названия одной песни). Пометки о версии отбрасываются
     */
    fun titleParts(title: String): List<String> {
        var text = title
        for (separator in partSeparators) text = text.replace(separator, "\u001F")
        val parts = text.split("\u001F").map { it.trim() }.filter { it.isNotEmpty() }
        val main = parts.firstOrNull() ?: return emptyList()
        return listOf(main) + parts.drop(1).filterNot(::isVersionNote)
    }

    /** Название то же: совпадает любая пара частей (основная или в скобках) с точностью до транслита и написания */
    fun titlesAlike(candidate: String, wanted: String): Boolean {
        val wantedParts = titleParts(wanted)
        return titleParts(candidate).any { part -> wantedParts.any { alike(part, it) } }
    }

    /**
     * Одно и то же имя/название с точностью до транслита (равны или одно начинается с другого).
     * Слишком короткие скелеты не сравниваем — слишком много случайных совпадений
     */
    fun alike(first: String, second: String, minLength: Int = 4): Boolean {
        val a = skeleton(first)
        val b = skeleton(second)
        if (a.length < minLength || b.length < minLength) return false
        return a == b || a.startsWith(b) || b.startsWith(a)
    }

    /**
     * Один ключ на все написания имени: «Моргенштерн», «Моргенштерна» и «MORGENSHTERN». У коротких имён согласных
     * мало («Кино» и «Кони» совпали бы), поэтому они сравниваются с гласными, только без окончания: «Макана» — «MACAN»
     */
    fun nameKey(name: String): String {
        val bones = skeleton(name).replace("c", "k")
        if (bones.length >= 4) return "#$bones"
        val key = spelling(name)
        val stem = key.dropLastWhile { it in "aeiou" }
        return if (stem.length >= 3) stem else key
    }

    private val spellings = listOf("dzh" to "j", "ck" to "k", "c" to "k", "q" to "k", "x" to "ks", "w" to "v", "ph" to "f", "y" to "i")

    /** Имя целиком, но одинаково для кириллицы и латиницы: «Макс Корж» и «Max Korzh», «Нюша» и «NYUSHA» */
    fun spelling(name: String): String {
        var text = latinized(name).withoutDiacritics()
        for ((from, to) in spellings) text = text.replace(from, to)
        val result = StringBuilder()
        for (character in normalized(text)) if (result.isEmpty() || result.last() != character) result.append(character)
        return result.toString()
    }

    /**
     * То же, но и для коротких имён, у которых согласных слишком мало («JONY», «Нюша» и «NYUSHA»): такие ищем
     * целыми словами, с гласными
     */
    fun mentions(text: String, name: String): Boolean {
        if (contains(text, name)) return true
        val wanted = name.words().map(::spelling)
        if (wanted.sumOf { it.length } < 3) return false
        return text.words().map(::spelling).windowed(wanted.size).any { it == wanted }
    }

    /** В тексте (подпись ролика, канал) встречается имя `wanted` — с точностью до транслита */
    fun contains(text: String, wanted: String, minLength: Int = 3): Boolean {
        val key = skeleton(wanted)
        return key.length >= minLength && key in skeleton(text)
    }
}
