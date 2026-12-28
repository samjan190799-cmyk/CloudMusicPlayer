package com.samvel.cloudmusicplayer.core

/**
 * Программа плеера YouTube без лишнего разбора.
 *
 * В ней 3 МБ и двадцать тысяч операторов, а подпись считают одна-две функции. Полный разбор (Meriyah) — шесть секунд на
 * сервере, минута и сотни мегабайт памяти на автомагнитоле. Поэтому здесь программа только нарезается на операторы
 * верхнего уровня, а разбирает ejs те из них, где нужная функция может быть. Остальные идут в решатель как есть.
 *
 * Условия отбора повторяют core.min.js и взяты с запасом: лишний оператор — потерянная миллисекунда. Если программа
 * выглядит непривычно — `null`, и её разбирают целиком
 */
internal class PlayerProgram private constructor(
    /** Короткая программа для ejs: то же начало и конец, но операторов — единицы */
    val sample: String,
    /** Все операторы, которые ejs оставил бы в решателе */
    private val kept: String,
) {
    /** Ответ ejs на короткую программу → решатель, в котором операторы все */
    fun solver(answer: String): String? {
        val head = answer.indexOf(MARK).takeIf { it >= 0 } ?: return null
        val tail = answer.lastIndexOf("_result.n =").takeIf { it > head } ?: return null
        return buildString(kept.length + answer.length) {
            append(answer, 0, head)
            append(kept)
            append(answer, tail, answer.length)
        }
    }

    /** Что за оператор: по этому ejs решает, оставить ли его */
    internal enum class Kind { Function, Variables, Assignment, Literal, Call, Compound, Empty, Other }

    /** Оператор в тексте. `sign` — где стоит знак присваивания, а у вызова — где открывается последняя скобка */
    internal class Piece(val from: Int, val to: Int, val kind: Kind, val sign: Int)

    internal class Unusual(message: String) : Exception(message)

    companion object {
        private const val MARK = "\"CUT-HERE\";"
        private val ending = Regex("""\}\)(\.call\(this\)|\([\w$]+\));?\s*""")

        fun of(text: String): PlayerProgram? = try {
            build(text)
        } catch (e: Unusual) {
            Core.log("Программа плеера непривычная — разбираю целиком: ${e.message}")
            null
        }

        private fun build(text: String): PlayerProgram {
            val cutter = JsCutter(text, 0, text.length)
            // «(function(){…}).call(this);» или «var _yt_player={};(function(g){…})(_yt_player);»: во втором ejs убирает первый оператор
            val isNamed = cutter.openMain()
            val opening = cutter.position
            val pieces = cutter.pieces()
            val closing = cutter.closeMain()
            if (!ending.matches(text.substring(closing))) throw Unusual("другой конец")
            if (pieces.size < 100) throw Unusual("операторов всего ${pieces.size}")

            val makers by lazy { constructors(text, pieces) }
            val kept = pieces.filterIndexed { i, piece ->
                when {
                    i == 0 && isNamed -> false
                    piece.kind == Kind.Call -> squeezed(text, piece.from, piece.sign) in makers
                    else -> piece.kind != Kind.Other && piece.kind != Kind.Empty
                }
            }
            val sample = buildString {
                append(text, 0, opening)
                if (isNamed) append(text, pieces[0].from, pieces[0].to)
                append(MARK)
                append(choose(text, kept))
                append(text, closing, text.length)
            }
            // Выбрано так много, что проще разобрать всё
            if (sample.length > maxOf(text.length / 3, 200_000)) throw Unusual("нужных операторов слишком много")
            return PlayerProgram(sample, buildString(text.length) { for (piece in kept) append(text, piece.from, piece.to).append('\n') })
        }

        /** Как `z` в ejs: функции, которые прямо в теле меняют чей-нибудь `prototype`. Их вызовы строят классы */
        private fun constructors(text: String, pieces: List<Piece>): Set<String> = buildSet {
            for (piece in pieces) {
                if (piece.kind != Kind.Assignment || !text.startsWith("function", piece.sign + 1)) continue
                if (".prototype=" !in text.substring(piece.from, piece.to)) continue
                val body = JsCutter(text, piece.sign + 1, piece.to).body() ?: continue
                if (body.any { it.kind == Kind.Assignment && squeezed(text, it.from, it.sign).endsWith(".prototype") }) add(squeezed(text, piece.from, piece.sign))
            }
        }

        private fun squeezed(text: String, from: Int, to: Int) = text.substring(from, to).filterNot(Char::isWhitespace)

        // MARK: Отбор: что ejs должен увидеть, чтобы найти функцию

        /** То, что ejs может разобрать отдельно. Одно объявление «var a=…,b=…» бывает в сотни килобайт, поэтому оно — по частям */
        private class Unit(val from: Int, val to: Int, val kind: Kind, val name: String)

        private fun units(text: String, piece: Piece): List<Unit> = when (piece.kind) {
            Kind.Variables -> JsCutter(text, piece.from, piece.to).variables().map { (name, from, to) -> Unit(from, to, Kind.Variables, name) }
            Kind.Assignment -> listOf(Unit(piece.from, piece.to, piece.kind, squeezed(text, piece.from, piece.sign).substringAfterLast('.')))
            Kind.Function -> listOf(Unit(piece.from, piece.to, piece.kind, declared.matchAt(text, piece.from)?.groupValues?.get(1) ?: ""))
            else -> listOf(Unit(piece.from, piece.to, piece.kind, ""))
        }

        private fun choose(text: String, kept: List<Piece>): String {
            val units = ArrayList<Unit>(kept.size + 1000)
            val chosen = java.util.TreeSet<Int>()
            // Слова программы лежат в одной таблице, а в коде — только номера: из них видно, где складывают «alr» и «yes»
            var table: List<String>? = null
            kept.forEachIndexed { i, piece ->
                for (unit in units(text, piece)) {
                    if (i < 30 && table == null) {
                        table = JsCutter(text, unit.from, unit.to).table()?.takeIf { "set" in it && "alr" in it && "yes" in it }
                        if (table != null) chosen += units.size
                    }
                    units += unit
                }
            }
            val alr = table?.indexOf("alr") ?: 0
            val toSet = (table?.indexOf("set") ?: 0) xor alr
            val toYes = (table?.indexOf("yes") ?: 0) xor alr

            val names = mutableSetOf<String>()
            units.forEachIndexed { i, unit ->
                if (unit.kind != Kind.Function && unit.kind != Kind.Variables && unit.kind != Kind.Assignment) return@forEachIndexed
                val body = text.substring(unit.from, unit.to)
                val isDirect = ("\"alr\"" in body && "\"yes\"" in body) || ("'alr'" in body && "'yes'" in body)
                if (!isDirect) {
                    if (table == null || "new " !in body || ("!0" !in body && "true" !in body)) return@forEachIndexed
                    val numbers = numbers(body)
                    if (numbers.none { it xor toSet in numbers && it xor toYes in numbers }) return@forEachIndexed
                }
                chosen += i
                if (unit.name.isNotEmpty()) names += unit.name
            }
            // Функция одна на несколько дел, и первые два числа говорят, какое нужно: их ejs берёт из места, где её зовут
            for (name in names) for (at in calls(text, name)) {
                units.binarySearch { if (it.to <= at) -1 else if (it.from > at) 1 else 0 }.takeIf { it >= 0 }?.let { chosen += it }
            }
            return buildString {
                for (i in chosen) {
                    val isVariable = units[i].kind == Kind.Variables
                    if (isVariable) append("var ")
                    append(text, units[i].from, units[i].to).append(if (isVariable) ";\n" else "\n")
                }
            }
        }

        private val declared = Regex("""(?:async\s+)?function\s*\*?\s*([\w$]+)""")

        /** Все целые числа из текста. `1E3` — это 1000: так их сокращают */
        private fun numbers(body: String): Set<Int> {
            val found = HashSet<Int>()
            var i = 0
            while (i < body.length) {
                if (body[i] !in '0'..'9' || (i > 0 && (JsCutter.isName(body[i - 1]) || body[i - 1] == '.'))) { i++; continue }
                var end = i
                while (end < body.length && JsCutter.isName(body[end])) end++
                val number = body.substring(i, end)
                val value = if (number.startsWith("0x") || number.startsWith("0X")) number.drop(2).toLongOrNull(16) else number.toLongOrNull() ?: number.toDoubleOrNull()?.toLong()
                value?.let { found += it.toInt() }
                i = end
            }
            return found
        }

        /** Где функцию зовут с числом впереди: `name(6,` или `(0,g.name)(6,` */
        private fun calls(text: String, name: String): List<Int> = buildList {
            var at = text.indexOf(name)
            while (at >= 0) {
                var next = at + name.length
                if ((at == 0 || !JsCutter.isName(text[at - 1])) && next < text.length) {
                    if (text[next] == ')') next++
                    if (text.getOrNull(next) == '(') {
                        do next++ while (text.getOrNull(next)?.isWhitespace() == true)
                        if (text.getOrNull(next)?.let { it in '0'..'9' } == true) add(at)
                    }
                }
                at = text.indexOf(name, at + name.length)
            }
        }
    }
}

/**
 * Режет JavaScript на операторы. Содержимое скобок не разбирает — только пропускает, поэтому хватает одного прохода.
 * Непонятное место — `Unusual`, а не догадка
 */
internal class JsCutter(private val text: String, private var at: Int, private val end: Int) {
    private enum class Token { End, Word, Number, Text, Template, Regex, Sign }

    // Текущая лексема — от `start` до `at`
    private var start = at
    private var token = Token.End
    /** Дальше может стоять значение — значит, «/» начинает регулярное выражение, а не делит */
    private var isValueNext = true
    /** То же самое, но для текущей лексемы */
    private var wasValueNext = true
    private var isAfterDot = false
    private var isAfterBrace = false
    /** Где кончился последний оператор */
    private var stop = at

    val position get() = at

    private fun fail(what: String): Nothing =
        throw PlayerProgram.Unusual("$what («${text.substring(start.coerceAtMost(end), (start + 40).coerceAtMost(end)).replace('\n', ' ')}»)")

    private fun isSign(sign: Char) = token == Token.Sign && text[start] == sign && at == start + 1
    private fun isWord(word: String) = token == Token.Word && at - start == word.length && text.startsWith(word, start)

    // MARK: Лексемы

    private fun next() {
        blank()
        start = at
        wasValueNext = isValueNext
        if (at >= end) { token = Token.End; return }
        val c = text[at]
        val wasDot = isAfterDot
        val wasBrace = isAfterBrace
        isAfterDot = false
        isAfterBrace = false
        when {
            c in '0'..'9' || (c == '.' && at + 1 < end && text[at + 1] in '0'..'9') -> { number(); token = Token.Number; isValueNext = false }
            isName(c) -> {
                do at++ while (at < end && isName(text[at]))
                token = Token.Word
                isValueNext = !wasDot && at - start <= 10 && text.substring(start, at) in beforeValue
            }
            c == '"' || c == '\'' -> { quoted(c); token = Token.Text; isValueNext = false }
            c == '`' -> { val from = start; template(); start = from; token = Token.Template; isValueNext = false }
            c == '/' && wasBrace -> fail("«/» после «}»")
            c == '/' && wasValueNext -> { regex(); token = Token.Regex; isValueNext = false }
            else -> {
                at += signLength(c)
                token = Token.Sign
                when (c) {
                    ')', ']' -> isValueNext = false
                    '}' -> { isValueNext = false; isAfterBrace = true }
                    '.' -> { isAfterDot = at == start + 1; isValueNext = !isAfterDot }
                    '?' -> if (at == start + 2 && text[start + 1] == '.') { isAfterDot = true; isValueNext = false } else isValueNext = true
                    // «a++» — значение кончилось, «++a» — ещё не начиналось
                    '+', '-' -> if (at != start + 2 || text[start + 1] != c) isValueNext = true
                    else -> isValueNext = true
                }
            }
        }
    }

    private fun blank() {
        while (at < end) {
            val c = text[at]
            when {
                c <= ' ' || c == '\u00A0' || c == '\uFEFF' || c == '\u2028' || c == '\u2029' -> at++
                c != '/' || at + 1 >= end -> return
                text[at + 1] == '/' -> { while (at < end && text[at] != '\n' && text[at] != '\r') at++ }
                text[at + 1] == '*' -> at = text.indexOf("*/", at + 2).takeIf { it in 0..<end }?.plus(2) ?: fail("комментарий не закрыт")
                else -> return
            }
        }
    }

    private fun number() {
        if (text[at] == '0' && at + 1 < end && text[at + 1] in "xXoObB") {
            at += 2
            while (at < end && isName(text[at])) at++
            return
        }
        var isWhole = true
        while (at < end) {
            val c = text[at]
            when {
                c in '0'..'9' || c == '_' || c == 'n' -> at++
                c == '.' && isWhole -> { isWhole = false; at++ }
                c == 'e' || c == 'E' -> { isWhole = false; at++; if (at < end && (text[at] == '+' || text[at] == '-')) at++ }
                else -> return
            }
        }
    }

    private fun quoted(quote: Char) {
        at++
        while (at < end) {
            when (text[at]) {
                '\\' -> at += 2
                quote -> { at++; return }
                '\n' -> fail("строка не закрыта")
                else -> at++
            }
        }
        fail("строка не закрыта")
    }

    private fun template() {
        at++
        while (at < end) {
            val c = text[at]
            when {
                c == '\\' -> at += 2
                c == '`' -> { at++; return }
                c == '$' && at + 1 < end && text[at + 1] == '{' -> { at += 2; isValueNext = true; isAfterDot = false; isAfterBrace = false; inside('}', false) }
                else -> at++
            }
        }
        fail("шаблон не закрыт")
    }

    private fun regex() {
        at++
        var isInSet = false
        while (at < end) {
            when (text[at]) {
                '\\' -> at++
                '[' -> isInSet = true
                ']' -> isInSet = false
                '\n' -> fail("выражение не закрыто")
                '/' -> if (!isInSet) { at++; while (at < end && isName(text[at])) at++; return }
            }
            at++
        }
        fail("выражение не закрыто")
    }

    private fun signLength(c: Char): Int {
        val c1 = if (at + 1 < end) text[at + 1] else ' '
        val c2 = if (at + 2 < end) text[at + 2] else ' '
        return when (c) {
            '.' -> if (c1 == '.' && c2 == '.') 3 else 1
            '?' -> if (c1 == '?') { if (c2 == '=') 3 else 2 } else if (c1 == '.' && c2 !in '0'..'9') 2 else 1
            '=' -> if (c1 == '=') { if (c2 == '=') 3 else 2 } else if (c1 == '>') 2 else 1
            '!' -> if (c1 == '=') { if (c2 == '=') 3 else 2 } else 1
            '+', '-', '&', '|', '*' -> if (c1 == c) { if (c2 == '=' && c != '+' && c != '-') 3 else 2 } else if (c1 == '=') 2 else 1
            '%', '^', '/' -> if (c1 == '=') 2 else 1
            '<' -> if (c1 == '<') { if (c2 == '=') 3 else 2 } else if (c1 == '=') 2 else 1
            '>' -> when {
                c1 == '>' && c2 == '>' -> if (at + 3 < end && text[at + 3] == '=') 4 else 3
                c1 == '>' -> if (c2 == '=') 3 else 2
                c1 == '=' -> 2
                else -> 1
            }
            else -> 1
        }
    }

    // MARK: Скобки

    private var closers = CharArray(64)
    /** «if (…)», «for (…)»: после такой скобки начинается оператор, а не продолжается значение */
    private var heads = BooleanArray(64)
    private var depth = 0

    private fun push(closer: Char, isHead: Boolean) {
        if (depth == closers.size) { closers = closers.copyOf(depth * 2); heads = heads.copyOf(depth * 2) }
        closers[depth] = closer
        heads[depth++] = isHead
    }

    private fun isOpening() = token == Token.Sign && at == start + 1 && (text[start] == '(' || text[start] == '[' || text[start] == '{')
    private fun isClosing() = token == Token.Sign && at == start + 1 && (text[start] == ')' || text[start] == ']' || text[start] == '}')
    private fun closer(opening: Char) = when (opening) { '(' -> ')'; '[' -> ']'; else -> '}' }

    /** От открывающей скобки (она — текущая лексема) до закрывающей включительно */
    private fun group(isHead: Boolean = false) = inside(closer(text[start]), isHead)

    private fun inside(closer: Char, isHead: Boolean) {
        val floor = depth
        push(closer, isHead)
        var isHeadNext = false
        while (true) {
            val wasDot = isAfterDot
            next()
            if (token == Token.End) fail("скобка не закрыта")
            if (isOpening()) push(closer(text[start]), isHeadNext && text[start] == '(')
            else if (isClosing()) {
                if (closers[--depth] != text[start]) fail("скобки не сошлись")
                if (heads[depth]) isValueNext = true
                if (depth == floor) return
            }
            isHeadNext = token == Token.Word && !wasDot && (isWord("if") || isWord("for") || isWord("while") || isWord("with"))
        }
    }

    // MARK: Операторы

    /** Все операторы до закрывающей скобки или до конца */
    fun pieces(): List<PlayerProgram.Piece> {
        val found = ArrayList<PlayerProgram.Piece>()
        next()
        while (token != Token.End && !isSign('}')) {
            val from = start
            sign = -1
            val kind = statement()
            found += PlayerProgram.Piece(from, stop, kind, sign)
        }
        return found
    }

    private var sign = -1

    private fun statement(): PlayerProgram.Kind {
        if (isSign('{')) { block(); return PlayerProgram.Kind.Compound }
        if (isSign(';')) { finish(); return PlayerProgram.Kind.Empty }
        if (token != Token.Word) return expression()
        when {
            isWord("function") -> { function(); return PlayerProgram.Kind.Function }
            isWord("async") && asyncFunction.matchesAt(text, start) -> { next(); function(); return PlayerProgram.Kind.Function }
            isWord("var") || isWord("let") || isWord("const") -> { list(); return PlayerProgram.Kind.Variables }
            isWord("class") -> declaredClass()
            isWord("if") -> { next(); head(); statement(); if (isWord("else")) { next(); statement() } }
            isWord("for") -> { next(); if (isWord("await")) next(); head(); statement() }
            isWord("while") || isWord("with") -> { next(); head(); statement() }
            isWord("do") -> { next(); statement(); if (!isWord("while")) fail("do без while"); next(); head(); if (isSign(';')) finish() }
            isWord("switch") -> { next(); head(); block() }
            isWord("try") -> {
                next(); block()
                if (isWord("catch")) { next(); if (isSign('(')) head(); block() }
                if (isWord("finally")) { next(); block() }
            }
            isWord("throw") || isWord("return") || isWord("break") || isWord("continue") || isWord("debugger") -> list()
            else -> return expression()
        }
        return PlayerProgram.Kind.Compound
    }

    /** «(…)» после if, for, while */
    private fun head() {
        if (!isSign('(')) fail("нет скобки")
        group(isHead = true)
        stop = at
        next()
    }

    private fun block() {
        if (!isSign('{')) fail("нет блока")
        group()
        stop = at
        isValueNext = true
        next()
    }

    /** Точка с запятой — оператор кончился */
    private fun finish() {
        stop = at
        isValueNext = true
        next()
    }

    private fun function() {
        next()
        if (isSign('*')) next()
        if (token == Token.Word) next()
        if (!isSign('(')) fail("функция без скобок")
        group()
        next()
        block()
    }

    private fun declaredClass() {
        next()
        while (!isSign('{')) { if (token == Token.End) fail("класс без тела"); if (isOpening()) group(); next() }
        block()
    }

    /** Слово и всё после него до точки с запятой: содержимое неважно */
    private fun list() {
        isValueNext = true
        stop = at
        isMember = false
        next()
        while (true) {
            if (isSign(';')) { finish(); return }
            if (token == Token.End || isSign('}')) return
            step()
        }
    }

    /** Одна лексема, а скобка — целиком. Два значения подряд — здесь пропущена точка с запятой, а угадывать их границу нельзя */
    private fun step() {
        val isInfix = isWord("in") || isWord("of") || isWord("instanceof")
        val isValue = token == Token.Number || token == Token.Text || (token == Token.Word && !isInfix) || isSign('{')
        if (isValue && !wasValueNext && !isMember) fail("два значения подряд")
        when {
            isWord("function") && !isMember -> {
                next()
                if (isSign('*')) next()
                if (token == Token.Word) next()
                if (!isSign('(')) fail("функция без скобок")
                group()
                next()
                if (!isSign('{')) fail("функция без тела")
                group()
            }
            isWord("class") && !isMember -> {
                next()
                while (!isSign('{')) { if (token == Token.End) fail("класс без тела"); if (isOpening()) group(); next() }
                group()
            }
            isOpening() -> group()
            isClosing() -> fail("лишняя скобка")
        }
        stop = at
        isMember = isAfterDot
        next()
    }

    /** Текущая лексема — имя после точки */
    private var isMember = false

    private fun expression(): PlayerProgram.Kind {
        val from = start
        val first = token
        val isNew = isWord("new")
        val isConstant = first == Token.Number || first == Token.Text || first == Token.Regex || isWord("true") || isWord("false") || isWord("null")
        val isBracketed = isSign('(')
        var count = 0
        var isSequence = false
        /** До этого места — только имена, точки и скобки */
        var isPlain = true
        var call = -1
        isMember = false
        while (true) {
            if (isSign(';')) { finish(); break }
            if (token == Token.End || isSign('}')) break
            if (count == 1 && first == Token.Word && isSign(':')) { next(); statement(); return PlayerProgram.Kind.Compound }
            call = if (isSign('(')) start else -1
            if (token == Token.Sign && !isOpening() && !isDot()) {
                if (isSign(',')) isSequence = true
                else if (isAssignment() && isPlain && sign < 0) sign = start
                isPlain = false
            }
            step()
            count++
        }
        return when {
            isSequence -> PlayerProgram.Kind.Other
            sign >= 0 -> PlayerProgram.Kind.Assignment
            count == 1 && isConstant -> PlayerProgram.Kind.Literal
            // «({a: b} = c);» — то же, что без скобок
            count == 1 && isBracketed -> {
                val inner = JsCutter(text, from + 1, text.lastIndexOf(')', stop - 1))
                inner.next()
                inner.expression().also { sign = inner.sign }
            }
            call >= 0 && isPlain && !isNew -> { sign = call; PlayerProgram.Kind.Call }
            else -> PlayerProgram.Kind.Other
        }
    }

    private fun isDot() = text[start] == '.' && at == start + 1 || (text[start] == '?' && at == start + 2 && text[start + 1] == '.')

    private fun isAssignment(): Boolean {
        if (text[at - 1] != '=') return false
        val length = at - start
        // ==, ===, !=, !==, <=, >= — сравнения
        return length == 1 || !(text[start] == '=' || text[start] == '!' || (length == 2 && (text[start] == '<' || text[start] == '>')))
    }

    // MARK: Устройство программы

    /** Дойти до тела главной функции; `true` — перед ней объявлено имя */
    fun openMain(): Boolean {
        next()
        val isNamed = isWord("var")
        if (isNamed) list()
        if (!isSign('(')) fail("другое начало")
        next()
        if (!isWord("function")) fail("другое начало")
        next()
        if (token == Token.Word) next()
        if (!isSign('(')) fail("другое начало")
        group()
        next()
        if (!isSign('{')) fail("другое начало")
        isValueNext = true
        return isNamed
    }

    /** Закрывающая скобка главной функции */
    fun closeMain(): Int = if (isSign('}')) start else fail("нет конца")

    /** Операторы в теле функции, с которой начинается текст */
    fun body(): List<PlayerProgram.Piece>? {
        next()
        next()
        if (isSign('*')) next()
        if (token == Token.Word) next()
        if (!isSign('(')) return null
        group()
        next()
        if (!isSign('{')) return null
        isValueNext = true
        return pieces()
    }

    /** Таблица слов: «имя = "…".split("…")» или массив больше чем из 500 строк */
    fun table(): List<String>? {
        next()
        while (token != Token.End) {
            if (isOpening()) { group(); next(); continue }
            if (!isSign('=')) { next(); continue }
            next()
            if (token == Token.Text) {
                val words = start to at
                next()
                if (!isSign('.')) continue
                next()
                if (!isWord("split")) continue
                next()
                if (!isSign('(')) continue
                next()
                if (token != Token.Text) return null
                val separator = decoded(start, at)
                if (separator.isEmpty()) return null
                return decoded(words.first, words.second).split(separator)
            }
            if (isSign('[')) words().takeIf { it.size > 500 }?.let { return it }
        }
        return null
    }

    /** «var a=1,b=function(){…};» → имя и место каждой переменной */
    fun variables(): List<Triple<String, Int, Int>> = buildList {
        next()
        isValueNext = true
        next()
        while (token != Token.End && !isSign(';')) {
            val from = start
            val name = if (token == Token.Word) text.substring(start, at) else ""
            var last = at
            while (token != Token.End && !isSign(';') && !isSign(',')) { if (isOpening()) group(); last = at; next() }
            add(Triple(name, from, last))
            if (isSign(',')) next()
        }
    }

    /** Массив: строки — как есть, остальное — пустые, чтобы номера не сбились */
    private fun words(): List<String> {
        val found = ArrayList<String>()
        var value = ""
        var count = 0
        while (true) {
            next()
            when {
                token == Token.End -> fail("массив не закрыт")
                isSign(']') -> { if (count > 0) found += value; next(); return found }
                isSign(',') -> { found += value; value = ""; count = 0 }
                else -> {
                    value = if (count == 0 && token == Token.Text) decoded(start, at) else ""
                    count++
                    if (isOpening()) group()
                }
            }
        }
    }

    private fun decoded(from: Int, to: Int): String {
        val raw = text.substring(from + 1, to - 1)
        if ('\\' !in raw) return raw
        return buildString(raw.length) {
            var i = 0
            while (i < raw.length) {
                val c = raw[i++]
                if (c != '\\' || i == raw.length) { append(c); continue }
                when (val special = raw[i++]) {
                    'n' -> append('\n'); 't' -> append('\t'); 'r' -> append('\r'); 'b' -> append('\b')
                    'f' -> append('\u000C'); 'v' -> append('\u000B'); '0' -> append('\u0000')
                    '\n' -> {}
                    'x' -> { append(raw.substring(i, i + 2).toInt(16).toChar()); i += 2 }
                    'u' -> if (raw.getOrNull(i) == '{') {
                        val close = raw.indexOf('}', i)
                        appendCodePoint(raw.substring(i + 1, close).toInt(16)); i = close + 1
                    } else { append(raw.substring(i, i + 4).toInt(16).toChar()); i += 4 }
                    else -> append(special)
                }
            }
        }
    }

    companion object {
        /** Слова, после которых идёт значение */
        private val beforeValue = setOf(
            "return", "typeof", "instanceof", "in", "of", "new", "delete", "void", "throw", "case", "do", "else", "yield", "await", "async", "extends", "default",
        )

        private val asyncFunction = Regex("""async[ \t]+function\b""")

        fun isName(c: Char) = c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9' || c == '_' || c == '$' || c == '#' || c == '\\' ||
            (c > '\u007F' && c != '\u00A0' && c != '\uFEFF' && c != '\u2028' && c != '\u2029')
    }
}
