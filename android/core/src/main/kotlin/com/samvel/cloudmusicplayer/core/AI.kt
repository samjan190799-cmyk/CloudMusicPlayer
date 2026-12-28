package com.samvel.cloudmusicplayer.core

import kotlinx.coroutines.delay
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import kotlinx.serialization.json.addJsonObject

/** Модели, ключ к которым человек вставляет сам */
enum class AIProvider(val id: String, val title: String, val keyName: String, val keyPage: String) {
    Gemini("gemini", "Gemini 3.8 Flash", "geminiApiKey", "https://aistudio.google.com/apikey"),
    ChatGPT("chatgpt", "GPT-5", "openaiApiKey", "https://platform.openai.com/api-keys"),
    Claude("claude", "Claude Sonnet 5.5", "anthropicApiKey", "https://platform.claude.com/settings/keys"),
}

/** Реплика разговора с моделью */
data class Line(val isUser: Boolean, val text: String)

object AI {
    /** Если основная модель Gemini перегружена или её нет у ключа — по очереди следующие */
    private val geminiModels = listOf("gemini-3.8-flash", "gemini-flash-latest", "gemini-3.6-flash", "gemini-3.5-flash", "gemini-2.5-flash", "gemini-flash-lite-latest")

    var provider: AIProvider
        get() = Core.prefs.get("selectedAIProvider")?.let { id -> AIProvider.entries.firstOrNull { it.id == id } } ?: AIProvider.Gemini
        set(value) = Core.prefs.put("selectedAIProvider", value.id)

    fun key(provider: AIProvider): String = Core.prefs.get(provider.keyName)?.trim() ?: ""
    val isReady: Boolean get() = key(provider).isNotEmpty()

    class Failure(message: String, val status: Int = 0) : Exception(message) {
        private val text = message.lowercase()
        val isOffline get() = status == 0 && message == OFFLINE
        /** Перегрузка или временный сбой — стоит повторить или взять другую модель */
        val isTransient get() = status in setOf(429, 500, 502, 503, 504, 529) ||
            listOf("high demand", "overloaded", "unavailable", "try again later", "rate limit", "resource exhausted").any { it in text }
        val isAuth get() = status == 401 || status == 403 || "api key" in text || "api_key" in text || "invalid x-api-key" in text
        val isModelMissing get() = status == 404 || "is not found" in text || "not supported" in text
    }

    const val OFFLINE = "нет связи"

    /** Проверкам: вместо настоящей модели */
    var stand: (suspend (system: String, history: List<Line>) -> String)? = null

    /** `memory` — та часть указаний, что меняется от вопроса к вопросу; она идёт после `system` */
    suspend fun complete(system: String, history: List<Line>, memory: String = "", timeoutMs: Long = 90_000, provider: AIProvider = AI.provider): String {
        val key = key(provider)
        val whole = if (memory.isEmpty()) system else system + "\n\n" + memory
        stand?.let { return it(whole, history) }
        return when (provider) {
            AIProvider.Claude -> withRetry { claude(key, system, memory, history, timeoutMs) }
            AIProvider.ChatGPT -> withRetry { openAI(key, whole, history, timeoutMs) }
            AIProvider.Gemini -> {
                var last: Failure = Failure("нет ответа")
                for (model in geminiModels) {
                    try {
                        return withRetry { gemini(key, model, whole, history, timeoutMs) }
                    } catch (e: Failure) {
                        if (!e.isTransient && !e.isModelMissing) throw e
                        last = e
                    }
                }
                throw last
            }
        }
    }

    private suspend fun withRetry(attempt: suspend () -> String): String = try {
        attempt()
    } catch (e: Failure) {
        if (!e.isTransient && !e.isOffline) throw e
        delay(1_500)
        attempt()
    }

    private suspend fun claude(key: String, system: String, memory: String, history: List<Line>, timeoutMs: Long): String {
        val root = send("https://api.anthropic.com/v1/messages", mapOf("x-api-key" to key, "anthropic-version" to "2023-06-01"), timeoutMs, buildJsonObject {
            put("model", "claude-sonnet-5-5")
            // Сюда входят и размышления модели: при 3000 длинный плейлист обрывался на середине
            put("max_tokens", 16000)
            putJsonObject("output_config") { put("effort", "medium") }
            // Начало запроса (правила и песни человека) Claude помнит пять минут и второй раз берёт за него вдесятеро меньше
            putJsonObject("cache_control") { put("type", "ephemeral") }
            putJsonArray("system") {
                addJsonObject { put("type", "text"); put("text", system); putJsonObject("cache_control") { put("type", "ephemeral") } }
                if (memory.isNotEmpty()) addJsonObject { put("type", "text"); put("text", memory) }
            }
            putJsonArray("messages") { for (line in history) addJsonObject { put("role", if (line.isUser) "user" else "assistant"); put("content", line.text) } }
        })
        if (root["stop_reason"].str == "refusal") throw Failure("модель отказалась отвечать на эту просьбу — попробуйте сказать иначе")
        return root["content"].list.mapNotNull { it["text"].str }.joinToString("").ifEmpty { throw Failure("пустой ответ") }
    }

    private suspend fun openAI(key: String, system: String, history: List<Line>, timeoutMs: Long): String {
        val root = send("https://api.openai.com/v1/chat/completions", mapOf("Authorization" to "Bearer $key"), timeoutMs, buildJsonObject {
            put("model", "gpt-5")
            putJsonArray("messages") {
                addJsonObject { put("role", "system"); put("content", system) }
                for (line in history) addJsonObject { put("role", if (line.isUser) "user" else "assistant"); put("content", line.text) }
            }
            putJsonObject("response_format") { put("type", "json_object") }
        })
        return root["choices"][0]["message"]["content"].str?.ifEmpty { null } ?: throw Failure("пустой ответ")
    }

    private suspend fun gemini(key: String, model: String, system: String, history: List<Line>, timeoutMs: Long): String {
        val address = "https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent"
        val root = send(address, mapOf("x-goog-api-key" to key), timeoutMs, buildJsonObject {
            putJsonObject("systemInstruction") { put("parts", buildJsonArray { addJsonObject { put("text", system) } }) }
            putJsonArray("contents") {
                for (line in history) addJsonObject { put("role", if (line.isUser) "user" else "model"); putJsonArray("parts") { addJsonObject { put("text", line.text) } } }
            }
            putJsonObject("generationConfig") { put("responseMimeType", "application/json") }
        })
        return root["candidates"][0]["content"]["parts"].list.mapNotNull { it["text"].str }.joinToString("").ifEmpty { throw Failure("пустой ответ") }
    }

    private suspend fun send(url: String, headers: Map<String, String>, timeoutMs: Long, body: JsonElement): JsonElement? {
        // Ключ — латиница, цифры и знаки. Вставили что-то другое — такой запрос даже не отправить
        if (headers.values.any { value -> value.any { it !in ' '..'~' } }) throw Failure("в ключе посторонние буквы", 401)
        val answer = Http.post(url, body.toString(), headers, timeoutMs)
        if (answer.isOk) return answer.json
        throw Failure(if (answer.status == 0) OFFLINE else answer.json["error"]["message"].str ?: "ошибка HTTP ${answer.status}", answer.status)
    }

    /** «Проверить ключ»: что ответила модель, словами */
    suspend fun check(provider: AIProvider): Pair<Boolean, String> {
        if (key(provider).isEmpty()) return false to "Ключ не вставлен"
        return try {
            complete("Отвечай только JSON: {\"reply\": \"ок\"}", listOf(Line(true, "Скажи «ок»")), provider = provider, timeoutMs = 40_000)
            true to "Ключ рабочий — ${provider.title} отвечает"
        } catch (e: Failure) {
            false to explain(e, provider)
        }
    }

    /** Перегрузка, ключ, интернет — по-разному */
    fun explain(error: Failure, provider: AIProvider = AI.provider): String = when {
        error.isOffline -> "Нет связи с ${provider.title} — проверьте интернет и нажмите «Повторить»."
        error.isAuth -> "Ключ ${provider.title} не подошёл. Проверьте его в Настройках → ИИ (без лишних пробелов)."
        error.isTransient -> "${provider.title} сейчас перегружен — так бывает по несколько минут. Запрос повторён, запасная модель тоже молчит. Нажмите «Повторить» чуть позже."
        else -> "${provider.title} не ответил: ${error.message}"
    }
}
