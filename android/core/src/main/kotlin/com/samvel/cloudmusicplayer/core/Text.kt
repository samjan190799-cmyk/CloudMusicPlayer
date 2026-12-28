package com.samvel.cloudmusicplayer.core

import java.text.Normalizer
import java.util.Locale

/** Буквы, их знаки и цифры — то же, что `CharacterSet.alphanumerics` на iPhone */
fun isAlnum(code: Int): Boolean = when (Character.getType(code).toByte()) {
    Character.UPPERCASE_LETTER, Character.LOWERCASE_LETTER, Character.TITLECASE_LETTER, Character.MODIFIER_LETTER, Character.OTHER_LETTER,
    Character.NON_SPACING_MARK, Character.ENCLOSING_MARK, Character.COMBINING_SPACING_MARK,
    Character.DECIMAL_DIGIT_NUMBER, Character.LETTER_NUMBER, Character.OTHER_NUMBER -> true
    else -> false
}

/** Приложение говорит по-русски на любом телефоне: названия стран, даты, порядок букв */
val RUSSIAN: Locale = Locale.forLanguageTag("ru")

fun String.lower(): String = lowercase(Locale.ROOT)
fun String.composed(): String = Normalizer.normalize(this, Normalizer.Form.NFC)

/** «é» → «e» */
fun String.withoutDiacritics(): String = buildString {
    for (character in Normalizer.normalize(this@withoutDiacritics, Normalizer.Form.NFD)) {
        if (Character.getType(character) != Character.NON_SPACING_MARK.toInt()) append(character)
    }
}

/** Слова из букв и цифр, строчными */
fun String.words(): List<String> {
    val result = mutableListOf<String>()
    val word = StringBuilder()
    for (code in lower().codePoints().toArray()) {
        if (isAlnum(code)) word.appendCodePoint(code) else if (word.isNotEmpty()) { result += word.toString(); word.clear() }
    }
    if (word.isNotEmpty()) result += word.toString()
    return result
}

/** «3:45» → 225 */
fun parseClock(text: String): Int {
    val parts = text.trim().split(":")
    val numbers = parts.map { it.trim().toIntOrNull() ?: return 0 }
    return if (numbers.isEmpty()) 0 else numbers.fold(0) { total, part -> total * 60 + part }
}

fun clock(seconds: Int): String {
    val s = maxOf(0, seconds)
    return if (s >= 3600) "%d:%02d:%02d".format(Locale.ROOT, s / 3600, s % 3600 / 60, s % 60) else "%d:%02d".format(Locale.ROOT, s / 60, s % 60)
}

/** «1 песня», «2 песни», «5 песен» */
fun plural(count: Int, one: String, few: String, many: String): String {
    val tens = count % 100
    val units = count % 10
    val word = when {
        tens in 11..14 -> many
        units == 1 -> one
        units in 2..4 -> few
        else -> many
    }
    return "$count $word"
}

fun songsCount(count: Int) = plural(count, "песня", "песни", "песен")

/**
 * Выражение без учёта регистра, где границы слов и `\w` понимают русские буквы.
 * На телефоне это так всегда, а Java на компьютере нужен отдельный флаг, которого телефон не знает
 */
fun rx(pattern: String): Regex {
    val flags = java.util.regex.Pattern.CASE_INSENSITIVE or java.util.regex.Pattern.UNICODE_CASE
    return try {
        java.util.regex.Pattern.compile(pattern, flags or 0x100).toRegex()
    } catch (e: IllegalArgumentException) {
        java.util.regex.Pattern.compile(pattern, flags).toRegex()
    }
}
