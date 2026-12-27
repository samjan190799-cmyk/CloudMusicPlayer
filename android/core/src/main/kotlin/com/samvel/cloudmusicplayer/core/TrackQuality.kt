package com.samvel.cloudmusicplayer.core

/**
 * Отсев «плохих» версий песен: ускоренные/замедленные, живые записи, часовые повторы, реакции и т. п.
 * Каверы, караоке и ремиксы — НЕ отсеиваются (владелец попросил их оставить)
 */
object TrackQuality {
    /** Версии, которых не должно быть в радио, даже если они есть в каталоге */
    private val poolMarkers = listOf(
        "sped up", "speed up", "speedup", "slowed", "reverb", "8d", "nightcore",
        "tiktok version", "bass boosted", "daycore",
    )

    /** Чего не должно быть в ролике YouTube, если этого нет в названии самой песни */
    private val videoMarkers = poolMarkers + listOf(
        "live", "концерт", "concert", "живое", "вживую", "parody", "пародия", "reaction", "реакция", "разбор",
        "tutorial", "урок", "lesson", "1 hour", "1 час", "10 hours", "loop", "type beat", "перевод",
        "translation", "shorts",
    )

    /** Версия песни, которой не место в радио (ускоренная, замедленная и т. п.) */
    fun isJunkVersion(title: String): Boolean {
        val words = normalizedWords(title)
        return poolMarkers.any { " $it " in words }
    }

    /**
     * В названии ролика есть пометка «плохой» версии, которой нет в названии песни
     * («Song (Live)» к «Song», но не «Live Forever» к «Live Forever»)
     */
    fun introducesJunk(candidate: String, original: String): Boolean {
        val have = normalizedWords(candidate)
        val wanted = normalizedWords(original)
        return videoMarkers.any { " $it " in have && " $it " !in wanted }
    }

    /** Пометки другой записи: «Песня (Remix)» — не то же, что «Песня». Ничего не отсеивают — только различают */
    private val recordingMarkers = listOf(
        "remix", "ремикс", "mix", "live", "концерт", "acoustic", "акуст", "instrumental", "инструментал",
        "karaoke", "караоке", "минус", "cover", "кавер", "slowed", "reverb", "sped", "nightcore",
        "remake", "reprise", "demo", "демо",
    )

    fun recordingMarks(text: String): Set<String> {
        val words = text.words()
        return recordingMarkers.filter { mark -> words.any { it.startsWith(mark) } }.toSet()
    }

    /** Допустимая разница длительностей, секунд: у клипа бывает вступление, но не вдвое длиннее */
    fun allowedGap(seconds: Int): Int = maxOf(40, seconds / 4)

    /** Строка из слов через пробел, с пробелами по краям — для поиска целых слов и фраз */
    private fun normalizedWords(text: String): String = " " + text.replace('ё', 'е').replace('Ё', 'Е').words().joinToString(" ") + " "
}
