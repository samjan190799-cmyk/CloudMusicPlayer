package com.samvel.cloudmusicplayer.core

import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** JavaScript в Node вместо V8 телефона */
class Node : JsEngine {
    override suspend fun open(): JsSession = withContext(Dispatchers.IO) {
        val script = File.createTempFile("engine", ".js").apply {
            writeText(Node::class.java.getResource("/engine.js")!!.readText())
            deleteOnExit()
        }
        val process = ProcessBuilder("node", "--max-old-space-size=1500", script.path).redirectError(ProcessBuilder.Redirect.INHERIT).start()
        processes += process
        Session(process)
    }

    private val processes = CopyOnWriteArrayList<Process>()

    /** Так система закрывает V8, когда телефону не хватает памяти: открытые исполнители перестают отвечать */
    fun kill() { for (process in processes) process.destroyForcibly().waitFor(); processes.clear() }

    private class Session(private val process: Process) : JsSession {
        private val input = process.outputStream.bufferedWriter()
        private val output = process.inputStream.bufferedReader()

        private suspend fun send(op: String, name: String, value: String): String? = withContext(Dispatchers.IO) {
            input.write(buildJsonObject { put("op", op); put("name", name); put("value", value) }.toString())
            input.newLine()
            input.flush()
            val answer = parseJson(output.readLine() ?: error("Node закрылся"))
            if (answer["ok"].bool != true) error("JavaScript: ${answer["value"].str?.take(300)}")
            answer["value"].str
        }

        override suspend fun set(name: String, value: String) { send("set", name, value) }
        override suspend fun eval(code: String): String? = send("eval", "", code)
        override fun close() { process.destroy() }
    }
}

/** Паузы между вопросами: YouTube — реже раза в 1,3 с, остальные — подряд */
object Polite {
    private val lock = Mutex()
    private var last = 0L

    fun install() {
        Http.gate = { host ->
            if ("youtube" in host) lock.withLock {
                delay((last + 1_300 - System.currentTimeMillis()).coerceAtLeast(0))
                last = System.currentTimeMillis()
            }
        }
    }
}
