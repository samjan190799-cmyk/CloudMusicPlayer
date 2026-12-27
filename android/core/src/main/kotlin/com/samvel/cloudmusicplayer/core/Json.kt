package com.samvel.cloudmusicplayer.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Чужие ответы меняются без предупреждения, поэтому лишние поля не мешают, а путь по дереву не падает */
val json = Json {
    ignoreUnknownKeys = true
    isLenient = true
    encodeDefaults = false
    explicitNulls = false
    coerceInputValues = true
}

fun parseJson(text: String): JsonElement? = runCatching { json.parseToJsonElement(text) }.getOrNull()

operator fun JsonElement?.get(key: String): JsonElement? = (this as? JsonObject)?.let { it[key] }?.takeIf { it !is JsonNull }
operator fun JsonElement?.get(index: Int): JsonElement? = (this as? JsonArray)?.getOrNull(index)

val JsonElement?.str: String? get() = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content
val JsonElement?.int: Int? get() = str?.toDoubleOrNull()?.toInt()
val JsonElement?.long: Long? get() = str?.let { it.toLongOrNull() ?: it.toDoubleOrNull()?.toLong() }
val JsonElement?.double: Double? get() = str?.toDoubleOrNull()
val JsonElement?.bool: Boolean? get() = str?.toBooleanStrictOrNull()
val JsonElement?.list: List<JsonElement> get() = (this as? JsonArray) ?: emptyList()

/** Обход дерева в порядке ответа. `visit` вернул true — внутрь этого узла не заходим */
fun JsonElement.walk(visit: (JsonObject) -> Boolean) {
    when (this) {
        is JsonObject -> {
            if (visit(this)) return
            for (child in values) if (child is JsonObject || child is JsonArray) child.walk(visit)
        }
        is JsonArray -> for (child in this) child.walk(visit)
        else -> Unit
    }
}

/** Первый узел с таким ключом где угодно внутри */
fun JsonElement.find(key: String): JsonElement? {
    var found: JsonElement? = null
    walk { node ->
        if (found == null) found = node[key]
        found != null
    }
    return found
}
