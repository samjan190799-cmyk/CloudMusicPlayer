package com.samvel.cloudmusicplayer.core

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject

/** Ролик YouTube как есть: заголовок и канал ещё не разобраны на «исполнитель — название» */
data class Video(val id: String, val title: String, val channel: String, val seconds: Int) {
    val display: SongText.Name get() = SongText.display(title, channel)

    fun song(): Song {
        val name = display
        return Song.youTube(id, name.title, name.artist, seconds)
    }
}

/**
 * Обычный YouTube (клиент WEB) и поиск песен YouTube Music (WEB_REMIX).
 * Ответы разбираются обходом всего дерева: Google меняет вложенность, а «рендереры» и модели
 * (`videoRenderer`, `lockupViewModel`…) остаются узнаваемыми.
 */
object YouTube {
    private const val VERSION = "2.20251110.01.00"
    private const val MUSIC_VERSION = "1.20251110.01.00"
    private const val VISITOR = "visitorData"

    private const val VIDEOS_TAB = "EgZ2aWRlb3PyBgQKAjoA"
    private const val PLAYLISTS_TAB = "EglwbGF5bGlzdHPyBgQKAkIA"
    /** Вкладка «Релизы» (альбомы и синглы) — есть у каналов исполнителей и автоматических каналов-«тем» */
    private const val RELEASES_TAB = "EghyZWxlYXNlc_IGBQoDsgEA"
    private const val ONLY_CHANNELS = "EgIQAg=="
    private const val ONLY_VIDEOS = "EgIQAQ=="
    private const val ONLY_PLAYLISTS = "EgIQAw=="
    /** Фильтр «Песни» поиска YouTube Music (официальные дорожки с исполнителем, альбомом и длительностью) */
    private const val MUSIC_SONGS = "EgWKAQIIAWoKEAoQAxAEEAkQBQ=="

    data class Videos(val videos: List<Video>, val next: String?)
    data class Items(val items: List<Item>, val next: String?)
    data class ChannelInfo(val id: String, val title: String, val description: String, val avatar: String?, val subscribers: String)
    data class ChannelPage(val info: ChannelInfo?, val videos: List<Video>, val next: String?)

    // MARK: Кто спрашивает

    var visitorData: String?
        get() = Core.prefs.get(VISITOR)
        set(value) = Core.prefs.put(VISITOR, value)

    // MARK: Поиск

    suspend fun searchVideos(query: String, next: String? = null): Videos? {
        val root = post("search", if (next != null) page(next) else buildJsonObject { put("query", query); put("params", ONLY_VIDEOS) }) ?: return null
        return collect(root, "")
    }

    suspend fun searchChannels(query: String): Items? {
        val root = post("search", buildJsonObject { put("query", query); put("params", ONLY_CHANNELS) }) ?: return null
        return items(root) { node ->
            node["channelRenderer"]?.let { listOfNotNull(channelItem(it)) } ?: channelLockup(node)?.let { listOf(it) }
        }
    }

    /** Из плейлистов радио берёт песни станции */
    suspend fun searchPlaylists(query: String): List<Item>? {
        val root = post("search", buildJsonObject { put("query", query); put("params", ONLY_PLAYLISTS) }) ?: return null
        return items(root) { node ->
            node["playlistRenderer"]?.let { listOfNotNull(playlistItem(it)) } ?: playlistLockup(node)?.let { listOf(it) }
        }.items
    }

    /** До этого времени «миксов» не просим: YouTube в них отказал, а отказ идёт до десяти секунд */
    @Volatile private var mixClosedUntil = 0L

    /**
     * «Микс» YouTube — чем он сам продолжил бы эту песню (около 25 роликов, первым — она). Дают его не всем: в странах ЕС
     * он приходит только после согласия на cookie, а общим адресам — VPN, мобильным операторам — YouTube в нём отказывает.
     * Тогда берём то, что стоит на странице рядом с роликом: песен там меньше, но они из той же музыки. null — не ответил
     */
    suspend fun mix(videoId: String): List<Video>? {
        if (Core.now() >= mixClosedUntil) {
            val (status, root) = answer("next", buildJsonObject { put("videoId", videoId); put("playlistId", "RD$videoId") })
            if (status == 0) return null
            val videos = mutableListOf<Video>()
            root?.walk { node ->
                val renderer = node["playlistPanelVideoRenderer"] ?: return@walk false
                video(renderer, "")?.let { videos += it }
                true
            }
            if (videos.isNotEmpty()) return videos
            if (root != null) return beside(root)
            mixClosedUntil = Core.now() + 180_000
        }
        return post("next", buildJsonObject { put("videoId", videoId) })?.let(::beside)
    }

    private fun beside(root: JsonElement): List<Video> =
        root["contents"]["twoColumnWatchNextResults"]["secondaryResults"]?.let { collect(it, "").videos }.orEmpty()

    /** Есть ли связь с YouTube: любой его ответ — связь есть. Отказал поиск или «микс» — это не обрыв, песни найдутся иначе */
    suspend fun isReachable(): Boolean = Http.get("https://www.youtube.com/generate_204", timeoutMs = 5_000).status != 0

    // MARK: По вставленной ссылке

    sealed interface Linked {
        data class Found(val video: Video) : Linked
        /** Эфир идёт, ещё не начался или только что закончился — записи, которую можно включить, нет */
        data object Live : Linked
        /** Удалено, закрыто автором, или такого видео нет */
        data object Missing : Linked
    }

    /**
     * Название, автор и длительность видео по номеру; null — YouTube не ответил.
     * Короткий ответ `player` бывает пустым («подтвердите, что вы не бот»). Обходить это не нужно: название и автора
     * видит на странице видео любой посетитель, нет там только длительности (она придёт вместе со ссылкой на звук)
     */
    suspend fun video(id: String): Linked? {
        val details = post("player", buildJsonObject { put("videoId", id) })?.get("videoDetails")
        val title = details["title"].str
        if (!title.isNullOrEmpty()) {
            if (listOf("isLive", "isUpcoming", "isPostLiveDvr").any { details[it].bool == true }) return Linked.Live
            return Linked.Found(Video(id, title, details["author"].str ?: "", details["lengthSeconds"].int ?: 0))
        }

        val page = post("next", buildJsonObject { put("videoId", id) }) ?: return null
        var name = ""
        var author = ""
        var isLive = false
        page.walk { node ->
            val main = node["videoPrimaryInfoRenderer"]
            val owner = node["videoOwnerRenderer"]
            when {
                name.isEmpty() && main != null -> {
                    name = text(main["title"])
                    isLive = main["viewCount"]["videoViewCountRenderer"]["isLive"].bool == true
                    true
                }
                author.isEmpty() && owner != null -> { author = text(owner["title"]); true }
                else -> false
            }
        }
        if (name.isEmpty()) return Linked.Missing
        return if (isLive) Linked.Live else Linked.Found(Video(id, name, author.ifEmpty { "YouTube" }, 0))
    }

    /** Куда ведёт адрес с именем: «@имя», «/c/…», клип. Второе значение — ответил ли YouTube */
    suspend fun resolve(address: String): Pair<PastedLink?, Boolean> {
        val (status, root) = answer("navigation/resolve_url", buildJsonObject { put("url", address) })
        // Такого имени нет — YouTube отвечает 404, это тоже ответ
        return root["endpoint"]?.let { PastedLink.destination(it) } to (status == 200 || status == 404)
    }

    // MARK: Канал

    suspend fun channelVideos(id: String, name: String = "", next: String? = null): ChannelPage? {
        val root = post("browse", if (next != null) page(next) else buildJsonObject { put("browseId", id); put("params", VIDEOS_TAB) }) ?: return null
        val info = if (next == null) channelInfo(root, id) else null
        val collected = collect(root, info?.title?.ifEmpty { null } ?: name)
        return ChannelPage(info, collected.videos, collected.next)
    }

    suspend fun channelPlaylists(id: String, next: String? = null): Items? = playlistTab(id, PLAYLISTS_TAB, next)
    /** Альбомы и синглы исполнителя (плейлисты-альбомы OLAK…) */
    suspend fun channelReleases(id: String, next: String? = null): Items? = playlistTab(id, RELEASES_TAB, next)

    private suspend fun playlistTab(id: String, params: String, next: String?): Items? {
        val root = post("browse", if (next != null) page(next) else buildJsonObject { put("browseId", id); put("params", params) }) ?: return null
        return items(root) { node ->
            node["gridPlaylistRenderer"]?.let { listOfNotNull(playlistItem(it)) } ?: playlistLockup(node)?.let { listOf(it) }
        }
    }

    // MARK: Плейлист

    /** Страница плейлиста и признак, что показать нечего: он удалён или открыт только владельцу */
    data class PlaylistAnswer(val item: Item?, val videos: List<Video>, val next: String?, val isClosed: Boolean)

    suspend fun playlist(id: String, next: String? = null): PlaylistAnswer {
        val root = post("browse", if (next != null) page(next) else buildJsonObject { put("browseId", id) })
            ?: return PlaylistAnswer(null, emptyList(), null, false)
        val collected = collect(root, "")
        if (collected.videos.isEmpty()) {
            return PlaylistAnswer(null, emptyList(), null, root["alerts"].list.any { it["alertRenderer"]["type"].str == "ERROR" })
        }
        var title = root["metadata"]["playlistMetadataRenderer"]["title"].str ?: ""
        var owner = ""
        root.walk { node ->
            val header = node["playlistHeaderRenderer"] ?: return@walk false
            if (title.isEmpty()) title = text(header["title"])
            owner = text(header["ownerText"])
            true
        }
        val item = Item(
            Item.Kind.Playlist, id, title.ifEmpty { "Плейлист" }, subtitle = owner,
            cover = "https://i.ytimg.com/vi/${collected.videos[0].id}/hqdefault.jpg", count = collected.videos.size,
        )
        return PlaylistAnswer(item, collected.videos, collected.next, false)
    }

    // MARK: Песни YouTube Music

    private const val SILENT_UNTIL = "musicSearchUnavailableUntil"
    private const val SILENCE = "musicSearchSilence"
    private var emptyAnswers = 0

    /** В Армении поиск YouTube Music отвечает пустотой: до этого времени пары ищем сразу в обычном YouTube */
    val isMusicSilent: Boolean get() = Core.now() < (Core.prefs.long(SILENT_UNTIL) ?: 0)

    @Synchronized
    private fun noteMusic(hadItems: Boolean) {
        val silence = Core.prefs.long(SILENCE) ?: 0
        if (hadItems) {
            emptyAnswers = 0
            if (silence > 0) { Core.prefs.put(SILENCE, null); Core.prefs.put(SILENT_UNTIL, null) }
            return
        }
        // Ответы на запросы, которые ушли ещё до паузы, её не удлиняют
        if (isMusicSilent) return
        emptyAnswers += 1
        // Уже молчал — хватит одного пустого ответа: проверили, всё по-прежнему
        val limit = if (silence > 0) 1 else 3
        if (emptyAnswers < limit) return
        emptyAnswers = 0
        // Полчаса, а если и потом молчит — вдвое дольше, до суток
        val length = (silence * 2).coerceIn(1_800_000L, 86_400_000L)
        Core.prefs.put(SILENCE, length.toString())
        Core.prefs.put(SILENT_UNTIL, (Core.now() + length).toString())
        Core.log("YouTube Music не отдаёт результаты поиска — ${length / 60_000} мин ищем в обычном YouTube")
    }

    /** null — не ответил; пустой список — в этой стране YouTube Music на поиск молчит */
    suspend fun searchMusicSongs(query: String): List<Song>? {
        val body = buildJsonObject {
            putJsonObject("context") { putJsonObject("client") { put("clientName", "WEB_REMIX"); put("clientVersion", MUSIC_VERSION); put("hl", "ru"); put("gl", "RU") } }
            put("query", query)
            put("params", MUSIC_SONGS)
        }
        val answer = Http.post(
            "https://music.youtube.com/youtubei/v1/search?prettyPrint=false", body.toString(),
            mapOf("Origin" to "https://music.youtube.com", "Referer" to "https://music.youtube.com/"), 10_000,
        )
        val root = answer.json.takeIf { answer.status == 200 } ?: return null
        val rows = mutableListOf<JsonElement>()
        for (key in listOf("contents", "continuationContents")) root[key]?.walk { node ->
            node["musicResponsiveListItemRenderer"]?.let { rows += it; true } ?: false
        }
        noteMusic(rows.isNotEmpty())
        return rows.mapNotNull(::musicSong).distinctBy { it.id }
    }

    private val typeLabels = setOf("песня", "song", "видео", "video", "клип", "эпизод", "episode")

    /** Одна строка выдачи: «Название» и «Исполнитель • Альбом • 3:45» */
    private fun musicSong(row: JsonElement): Song? {
        val id = row["playlistItemData"]["videoId"].str ?: row.find("watchEndpoint")["videoId"].str ?: return null
        fun column(index: Int) = text(row["flexColumns"][index]["musicResponsiveListItemFlexColumnRenderer"]["text"])
        val title = column(0).trim().ifEmpty { return null }
        val parts = column(1).split(" • ").map { it.trim() }.filter { it.isNotEmpty() }.toMutableList()
        var seconds = parts.lastOrNull()?.takeIf { ":" in it }?.let(::parseClock) ?: 0
        if (seconds > 0) parts.removeAt(parts.lastIndex)
        else seconds = parseClock(text(row["fixedColumns"][0]["musicResponsiveListItemFixedColumnRenderer"]["text"]))
        // Без длительности это не песня (эфир, плейлист и т.п.)
        if (seconds <= 0) return null
        if (parts.firstOrNull()?.lower() in typeLabels) parts.removeAt(0)
        return Song.youTube(id, title, parts.firstOrNull() ?: "YouTube Music", seconds).copy(album = parts.getOrNull(1))
    }

    // MARK: Сеть

    private fun page(token: String) = buildJsonObject { put("continuation", token) }

    suspend fun post(path: String, payload: JsonObject): JsonElement? = answer(path, payload).second

    /** Ответ вместе с кодом HTTP; 0 — ответа не было */
    private suspend fun answer(path: String, payload: JsonObject): Pair<Int, JsonElement?> {
        val body = buildJsonObject {
            putJsonObject("context") { putJsonObject("client") { put("clientName", "WEB"); put("clientVersion", VERSION); put("hl", "ru"); put("gl", "RU") } }
            for ((key, value) in payload) put(key, value)
        }
        val headers = buildMap {
            put("Origin", "https://www.youtube.com")
            put("Referer", "https://www.youtube.com/")
            visitorData?.let { put("X-Goog-Visitor-Id", it) }
        }
        val answer = Http.post("https://$host/youtubei/v1/$path?prettyPrint=false", body.toString(), headers)
        if (answer.status != 200) {
            Core.log("YouTube: $path — ${if (answer.status == 0) "нет ответа" else "HTTP ${answer.status}"}")
            return answer.status to null
        }
        val root = answer.json
        if (path == "search") root["responseContext"]["visitorData"].str?.takeIf { it.isNotEmpty() }?.let { visitorData = it }
        return 200 to root
    }

    /** Проверки на компьютере ходят на второй официальный адрес того же сервиса */
    var host = "www.youtube.com"

    // MARK: Разбор — общие куски

    fun text(node: JsonElement?): String = when (node) {
        is JsonPrimitive -> node.str ?: ""
        is JsonObject -> when {
            node["runs"] is JsonArray -> node["runs"].list.joinToString("") { it["text"].str ?: "" }
            else -> node["simpleText"].str ?: node["content"].str ?: ""
        }
        else -> ""
    }

    /** Ответ без шапки: в ней свои токены (например, «О канале»), не относящиеся к списку */
    private fun withoutHeader(root: JsonElement): JsonElement = if (root is JsonObject) JsonObject(root - "header") else root

    /**
     * Токен подгрузки списка — только из `continuationItemRenderer`. Остальные `continuationCommand`
     * (например, на чипах сортировки «Новые / Популярные / Старые») относятся к другим запросам
     */
    private fun token(node: JsonObject): String? =
        node["continuationItemRenderer"]?.find("continuationCommand")["token"].str?.takeIf { it.isNotEmpty() }

    private fun items(root: JsonElement, read: (JsonObject) -> List<Item>?): Items {
        val found = LinkedHashMap<String, Item>()
        var next: String? = null
        withoutHeader(root).walk { node ->
            if (next == null) next = token(node)
            val items = read(node) ?: return@walk false
            for (item in items) found.putIfAbsent(item.id, item)
            true
        }
        return Items(found.values.toList(), next)
    }

    private fun secure(url: String) = if (url.startsWith("//")) "https:$url" else url

    /** Квадратная аватарка канала нужного размера */
    private fun avatar(url: String, size: Int = 600): String {
        val value = secure(url)
        if ("ggpht.com" !in value && "googleusercontent.com" !in value) return value
        val equals = value.lastIndexOf('=')
        return if (equals > value.lastIndexOf('/')) value.substring(0, equals) + "=s$size-c-k-c0x00ffffff-no-rj" else value
    }

    /** Последняя (самая крупная) ссылка из списка `thumbnails` */
    private fun lastThumbnail(node: JsonElement?): String? = node["thumbnails"].list.lastOrNull()["url"].str

    /** Первая найденная картинка из списка `sources` (новые модели `lockupViewModel`) */
    private fun source(node: JsonElement?): String? = node?.find("sources").list.lastOrNull()["url"].str

    // MARK: Разбор — каналы

    private fun channelItem(channel: JsonElement): Item? {
        val id = channel["channelId"].str?.takeIf { it.startsWith("UC") } ?: return null
        val title = text(channel["title"]).trim().ifEmpty { return null }
        // В новой выдаче «@имя» лежит в subscriberCountText, а число подписчиков — в videoCountText
        val parts = listOf(text(channel["subscriberCountText"]), text(channel["videoCountText"])).map { it.trim() }.filter { it.isNotEmpty() }
        return Item(Item.Kind.Channel, id, title, parts.joinToString(" • "), lastThumbnail(channel["thumbnail"])?.let(::avatar), title)
    }

    private fun channelLockup(node: JsonObject): Item? {
        if (node["contentType"].str?.contains("CHANNEL") != true) return null
        val id = node["contentId"].str?.takeIf { it.startsWith("UC") } ?: return null
        val title = text(node["metadata"]["lockupMetadataViewModel"]["title"]).trim().ifEmpty { return null }
        return Item(Item.Kind.Channel, id, title, "Канал", source(node["contentImage"])?.let(::avatar), title)
    }

    private fun channelInfo(root: JsonElement, id: String): ChannelInfo {
        val meta = root["metadata"]["channelMetadataRenderer"]
        // Число подписчиков — строка со словом «подписчиков» где-то в шапке
        var subscribers = ""
        root["header"]?.walk { node ->
            if (subscribers.isEmpty()) subscribers = node.values.firstNotNullOfOrNull { value ->
                (value as? JsonPrimitive)?.str?.takeIf { "подписчик" in it.lower() || "subscriber" in it.lower() }
            } ?: ""
            subscribers.isNotEmpty()
        }
        return ChannelInfo(id, meta["title"].str ?: "", meta["description"].str ?: "", lastThumbnail(meta["avatar"])?.let(::avatar), subscribers)
    }

    /** Название исполнителя для автоматического канала-«темы» («Eminem - Topic», «Eminem – тема»), иначе null */
    fun topicArtist(title: String): String? {
        for (suffix in listOf(" - Topic", " – Topic", " — Topic", " - тема", " – тема", " — тема")) {
            if (title.endsWith(suffix)) return title.dropLast(suffix.length).trim().ifEmpty { null }
        }
        return null
    }

    // MARK: Разбор — видео и плейлисты

    private val videoRenderers = listOf("videoRenderer", "gridVideoRenderer", "compactVideoRenderer", "playlistVideoRenderer")

    private fun collect(root: JsonElement, channel: String): Videos {
        val found = LinkedHashMap<String, Video>()
        var next: String? = null
        withoutHeader(root).walk { node ->
            if (next == null) next = token(node)
            for (key in videoRenderers) {
                val renderer = node[key] ?: continue
                video(renderer, channel)?.let { found.putIfAbsent(it.id, it) }
                return@walk true
            }
            videoLockup(node, channel)?.let { found.putIfAbsent(it.id, it); true } ?: false
        }
        return Videos(found.values.toList(), next)
    }

    private fun video(renderer: JsonElement, channel: String): Video? {
        val id = renderer["videoId"].str?.takeIf { it.isNotEmpty() } ?: return null
        val title = text(renderer["title"]).trim().ifEmpty { return null }
        var seconds = parseClock(text(renderer["lengthText"]))
        if (seconds == 0) seconds = parseClock(text(renderer["thumbnailOverlays"]?.find("thumbnailOverlayTimeStatusRenderer")["text"]))
        // Без длительности это трансляция или анонс — слушать нечего
        if (seconds <= 0) return null
        val uploader = text(renderer["shortBylineText"]).trim().ifEmpty { text(renderer["ownerText"]).trim() }.ifEmpty { channel }.ifEmpty { "YouTube" }
        return Video(id, title, uploader, seconds)
    }

    private val dashes = listOf(" - ", " – ", " — ", " -- ")

    private fun videoLockup(node: JsonObject, channel: String): Video? {
        if (node["contentType"].str?.contains("VIDEO") != true) return null
        val id = node["contentId"].str?.takeIf { it.isNotEmpty() } ?: return null
        val meta = node["metadata"]["lockupMetadataViewModel"]
        val title = text(meta["title"]).trim().ifEmpty { return null }
        var seconds = 0
        node["contentImage"]?.walk { image ->
            image["thumbnailBadgeViewModel"]?.let { parseClock(text(it["text"])) }?.takeIf { it > 0 }?.let { seconds = it }
            seconds > 0
        }
        if (seconds <= 0) return null
        var uploader = channel
        if (uploader.isEmpty()) {
            val owner = text(meta["metadata"]["contentMetadataViewModel"]["metadataRows"][0]["metadataParts"][0]["text"]).trim()
            // Исполнителя подскажет канал, когда его нет в названии («Исполнитель - Песня») или когда он там стоит
            // вторым: «Numb – Linkin Park». Иначе канал не нужен: им бывает лейбл или подборка
            val dash = dashes.mapNotNull { dash -> title.indexOf(dash).takeIf { it >= 0 }?.let { it to dash } }.minByOrNull { it.first }
            val isArtistLast = dash?.let { NameMatching.normalized(title.substring(it.first + it.second.length)) == NameMatching.normalized(owner) }
            if (isArtistLast != false) uploader = owner
        }
        return Video(id, title, uploader.ifEmpty { "YouTube" }, seconds)
    }

    private val number = Regex("""\d[\d\s\u00A0]*""")

    private fun playlistItem(renderer: JsonElement): Item? {
        val id = renderer["playlistId"].str?.takeIf { it.isNotEmpty() } ?: return null
        val title = text(renderer["title"]).trim().ifEmpty { return null }
        val picture = lastThumbnail(renderer["thumbnails"][0]) ?: lastThumbnail(renderer["thumbnail"])
        val count = text(renderer["videoCountText"]).ifEmpty { text(renderer["videoCountShortText"]) }.ifEmpty { renderer["videoCount"].str ?: "" }
        return Item(
            Item.Kind.Playlist, "VL$id", title, text(renderer["shortBylineText"]).trim(), picture?.let(::secure),
            count = number.find(count)?.value?.filter { it.isDigit() }?.toIntOrNull() ?: 0,
        )
    }

    private fun playlistLockup(node: JsonObject): Item? {
        if (node["contentType"].str?.contains("PLAYLIST") != true) return null
        val id = node["contentId"].str?.takeIf { it.isNotEmpty() } ?: return null
        val meta = node["metadata"]["lockupMetadataViewModel"]
        val title = text(meta["title"]).trim().ifEmpty { return null }
        var badge = ""
        node["contentImage"]?.walk { image ->
            if (badge.isEmpty()) badge = image["thumbnailBadgeViewModel"]?.let { text(it["text"]) } ?: ""
            badge.isNotEmpty()
        }
        val owner = text(meta["metadata"]["contentMetadataViewModel"]["metadataRows"][0]["metadataParts"][0]["text"]).trim()
        return Item(
            Item.Kind.Playlist, "VL$id", title, owner, source(node["contentImage"])?.let(::secure),
            count = number.find(badge)?.value?.filter { it.isDigit() }?.toIntOrNull() ?: 0,
        )
    }
}
