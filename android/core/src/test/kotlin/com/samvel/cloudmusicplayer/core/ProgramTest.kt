package com.samvel.cloudmusicplayer.core

import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Программа плеера YouTube: свой JavaScript, короткий путь и запасной. Программа здесь придуманная — с местами, где легко ошибиться */
class ProgramTest {
    private val log = java.util.concurrent.CopyOnWriteArrayList<String>()

    @Before fun prepare() { Core.js = OwnJs(); Core.logger = { log += it; println(it) } }

    // MARK: JavaScript

    @Test fun `Текст доходит до JavaScript и обратно без потерь`() = runBlocking {
        val js = OwnJs().open()
        val text = "Привет «ёж» 🎵 \"кавычки\" \\ строка\n\t Ընկեր \u2028 " + "я".repeat(300_000)
        js.set("текст", text)
        assertEquals(text.length.toString(), js.eval("globalThis['текст'].length"))
        assertEquals(text, js.eval("globalThis['текст']"))
        assertEquals("42", js.eval("String(40 + 2)"))
        assertNull(js.eval("null"))
        js.close()
    }

    @Test fun `Ошибка в JavaScript — обычная ошибка, и дальше можно работать`() = runBlocking {
        val js = OwnJs().open()
        val problem = runCatching { js.eval("нетТакого.поля") }.exceptionOrNull()
        assertTrue("$problem", problem is Exception && "нетТакого" in problem.message.orEmpty())
        // Бесконечная вложенность — ошибка, а не упавшее приложение
        assertNotNull(runCatching { js.eval("(function f() { return f() + 1 })()") }.exceptionOrNull())
        assertEquals("ok", js.eval("'ok'"))
        js.close()
    }

    @Test fun `Зависший JavaScript прерывается, закрытый не отменяет того, кто ждёт`() = runBlocking {
        val js = OwnJs().open()
        assertNull(withTimeoutOrNull(300) { js.eval("for (;;) {}") })
        assertEquals("после прерывания работает", "ok", withTimeoutOrNull(5_000) { js.eval("'ok'") })
        val waiting = async { runCatching { js.eval("for (;;) {}") } }
        delay(200)
        js.close()
        val problem = withTimeoutOrNull(5_000) { waiting.await() }?.exceptionOrNull()
        assertTrue("$problem", problem is IllegalStateException)
        assertTrue(runCatching { js.eval("'ok'") }.exceptionOrNull() is IllegalStateException)
    }

    // MARK: Программа

    private fun solve(js: JsSession, n: String) = runBlocking { js.eval("__ytSolver.n('$n')") to js.eval("__ytSolver.sig('$n')") }

    private fun check(program: String, isShort: Boolean) = runBlocking {
        log.clear()
        val (_, js) = YouTubeLinks.solver(program)
        assertEquals("короткий путь: $log", isShort, log.none { "целиком" in it })
        assertEquals("fedcba!" to "bcdef", solve(js, "abcdef"))
        js.close()
    }

    @Test fun `Короткий путь — программа для телевизора`() = check("(function(){'use strict';$tricky$classes$plain}).call(this);\n", isShort = true)

    @Test fun `Короткий путь — слова в таблице, классы строит функция`() =
        check("var _yt_player={};(function(g){var window=this;/* «'» и ` в комментарии */'use strict';$table$tricky$classes$hidden})(_yt_player);\n", isShort = true)

    @Test fun `Короткий путь — функция внутри большого объявления`() =
        check("(function(){'use strict';$tricky$classes var other=[${"[1],".repeat(20_000)}1],${plain.replace("var ", "").replace("};\nKx=", "},\nKx=")}}).call(this);", isShort = true)

    @Test fun `Непривычное разбирается целиком`() {
        // Между операторами нет точки с запятой
        check("(function(){'use strict';var lost,found;lost=1\nfound=2;$tricky$classes$plain}).call(this);\n", isShort = false)
        assertTrue("$log", log.any { "непривычная" in it })
    }

    @Test fun `Нарезка видит границы операторов`() {
        val pieces = JsCutter(tricky, 0, tricky.length).pieces().map { it.kind.name to tricky.substring(it.from, it.to) }
        assertEquals(tricky.lines().filter { it.isNotBlank() }.size, pieces.size)
        for ((line, piece) in tricky.lines().filter { it.isNotBlank() }.zip(pieces)) assertEquals(line.substringAfter("*/"), "${piece.second}//${piece.first}")
    }

    /** Каждая строка — один оператор и его вид. Кавычки, скобки и «/» стоят там, где их легко принять не за то */
    private val tricky = """
        var a0=1,b0=4,c0={d:"}",e:'{'},f0=/[/"'{]+\/(?=a)/g,g0,h0,i0,k0,n0,o0,p0,u0,v0,w0,x0;//Variables
        g0=a0/b0/2;//Assignment
        h0=function(a){if(a)/["'(]/.test(a)&&(a="(");for(var i=0;i<1;i++)/}/.exec("}");return/[)/]/.test(a)?a/2/1:/{/g};//Assignment
        i0=function(a){return`x${'$'}{a?`}${'$'}{"}"}`:'`'}/${'$'}{/`/.source}`};//Assignment
        function j0(a,b){do a--;while(a>0);b:for(;;){break b}switch(a){case /x/.test("x"):return a;default:return{a:1}}}//Function
        if(a0){k0=1}else if(b0)k0=2;else k0=3;//Compound
        l0:{if(a0)break l0;k0=4}//Compound
        try{null.x}catch(e){k0="}"}finally{k0=5}//Compound
        for(var m0=0;m0<3;m0++)if(m0)continue;else k0++;//Compound
        while(k0-->0);//Compound
        "строка; с точкой";//Literal
        a0&&(n0=1);//Other
        new Array(3);//Other
        a0++;//Other
        a0,b0=5;//Other
        (o0=6);//Assignment
        (function(){p0="}"})();//Call
        Object.freeze({a:/;/});//Call
        async function q0(a){return await a}//Function
        class R0{static s(){return"}"}get t(){return/}/}}//Compound
        u0=a=>({b:a/1E3});//Assignment
        v0=a0===4?b0:c0;//Assignment
        a0===5?b0=1:c0;//Other
        c0.d>>>=1;//Assignment
        w0=1..toString()+.5+0x1F+1e-7+a0++/2/1;//Assignment
        c0["x;"]=function(){};//Assignment
        x0=c0?.d??b0;//Assignment
        ;//Empty
    """.trimIndent() + "\n"

    private val filler = "var inherits,build,Base,Url,far," + (0..120).joinToString(",") { "z$it" } + ";" + (0..120).joinToString("") { "z$it=function(a){return a+$it};" }

    /** Ссылка: имена методов, как у YouTube, ничего не говорят, а «n» меняет безымянный */
    private val classes = """
        $filler
        inherits=function(a,b){function c(){}c.prototype=b.prototype;a.prototype=new c;a.prototype.constructor=a};
        build=function(a,b){a.prototype=Object.create(b.prototype)};
        Base=function(a,b){this.p={};this.x=b};
        Base.prototype.set=function(a,b){this.p[a]=b};
        Base.prototype.get=function(a){return this.p[a]===void 0?null:this.p[a]};
        Base.prototype.clone=function(){return this};
        Url=function(a,b){Base.call(this,a,b)};
        build(Url,Base);
        Url.prototype.k1=function(){var a=this.p.n;a&&(this.p.n=a.split("").reverse().join("")+"!")};
    """.trimIndent()

    /** Простой вид: слова «alr» и «yes» видны прямо в функции */
    private val plain = """
        var sign=function(a){return a.slice(1)};
        var Kx=function(a,b,c){a=new Url(a,!0);a.set("alr","yes");c&&a.set(b,encodeURIComponent(sign(decodeURIComponent(c))));return a};
    """.trimIndent()

    private val table = "var words='${(0..600).joinToString("{") { mapOf(17 to "set", 230 to "alr", 409 to "yes", 512 to "\\'").getOrDefault(it, "w$it") }}'.split(\"{\");"

    /** Спрятанный вид: вместо слов номера, и функция сама решает, что делать, по первым двум числам */
    private val hidden = """
        var ${"$"}r,sign=function(a){return a.slice(1)};
        ${"$"}r=function(e,f,a,b,c){var k=f^e;if(e<<1&4)return z1(a);(e|2)==6&&(a=new Url(a,!0),a[words[k^${1000 xor 17}]](words[k^${1000 xor 230}],words[k^${1000 xor 409}]),c&&a[words[k^${1000 xor 17}]](b,encodeURIComponent(sign(decodeURIComponent(c)))));return a};
        far=function(a,b,c){return ${"$"}r(a,7),${"$"}r(4,${1000 xor 4},a,b,c)};
    """.trimIndent()
}
