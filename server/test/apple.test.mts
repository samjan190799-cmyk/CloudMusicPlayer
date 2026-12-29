import assert from "node:assert/strict"
import { createServer } from "node:http"
import { test } from "node:test"
import { createRemoteJWKSet, SignJWT, UnsecuredJWT } from "jose"
import { appleCheck } from "../src/apple.mts"
import { fakeApple } from "./apple.mts"
import { connect, OpenStore } from "./helpers.mts"

const MINUTE = 60_000
const iphone = { name: "iPhone", kind: "iphone", key: "iphone-1" }
const ipad = { name: "iPad", kind: "ipad", key: "ipad-1" }
const car = { name: "Магнитола", kind: "car", key: "car-1" }
const password = "музыка везде"
/** Такие номера и выдаёт Apple */
const WHO = "001234.5f6a7b8c9d0e4f1a8b2c3d4e5f6a7b8c.0911"

const apple = await fakeApple()

function start() {
  const store = new OpenStore()
  const clock = { now: Date.UTC(2026, 11, 28, 12) }
  const api = connect(store, () => clock.now, apple.check)
  const enter = async (who: string, device: object, creates?: boolean) => (await api("apple", { ...(await apple.proof(who, clock.now)), device, creates })).body
  return { store, clock, api, enter }
}

test("новые аккаунты через Apple входят в те же двадцать за сутки", async () => {
  const { enter } = start()
  for (let n = 0; n < 20; n++) await enter(`${WHO}.${n}`, iphone, true)
  assert.equal((await enter(`${WHO}.20`, iphone, true) as { error?: string }).error, "full")
  // В свой аккаунт вход открыт
  assert.ok((await enter(`${WHO}.1`, ipad) as { token?: string }).token)
})

test("первый вход с Apple сначала спрашивает, второе устройство попадает в тот же аккаунт", async () => {
  const { api, store, enter } = start()
  assert.deepEqual(await enter(WHO, iphone), { isNew: true })
  assert.deepEqual(store.names, [])
  const first = await enter(WHO, iphone, true)
  assert.equal(first.login, "")
  const second = await enter(WHO, ipad)
  const me = (await api("me", {}, second.token)).body
  assert.deepEqual([me.login, me.hasApple, me.devices.map(({ kind }: any) => kind).sort()], ["", true, ["ipad", "iphone"]])
  // Другой человек — другой аккаунт
  const other = await enter("001234.other.0911", car, true)
  assert.equal((await api("me", {}, other.token)).body.devices.length, 1)
})

test("аккаунт создают с двух устройств сразу — он один", async () => {
  const { api, store, enter } = start()
  const [first, second, third] = await Promise.all([enter(WHO, iphone, true), enter(WHO, ipad, true), enter(WHO, car, true)])
  assert.equal((await api("me", {}, first.token)).body.devices.length, 3)
  assert.equal(second.token.split(".")[0], third.token.split(".")[0])
  assert.deepEqual(store.names.map((name) => name.split("/")[0]), ["account", "apple"])
})

test("чужой, старый и поддельный ответ Apple никого не впускает", async () => {
  const { api, store, clock } = start()
  const { token, nonce } = await apple.proof(WHO, clock.now)
  const stranger = await fakeApple()
  const claims = { sub: WHO, iss: "https://appleid.apple.com", aud: "com.samvel.cloudmusicplayer.V7J345DY58", nonce, exp: clock.now / 1000 + 600 }
  const answers: Record<string, object> = {
    "подписано не Apple": await stranger.proof(WHO, clock.now),
    "неизвестный ключ": await apple.proof(WHO, clock.now, { kid: "чужой" }),
    "выдан другому приложению": await apple.proof(WHO, clock.now, { aud: "com.other.app" }),
    "выдан не Apple": await apple.proof(WHO, clock.now, { iss: "https://example.com" }),
    "просрочен": await apple.proof(WHO, clock.now - 20 * MINUTE),
    "строка не та": { token, nonce: "совсем-другая-строка" },
    "отпечаток вместо строки": { token, nonce: JSON.parse(Buffer.from(token.split(".")[1]!, "base64url").toString()).nonce },
    "строки нет": { token },
    "без подписи": { token: new UnsecuredJWT(claims).encode(), nonce },
    "подпись словом": { token: await new SignJWT(claims).setProtectedHeader({ alg: "HS256", kid: "own" }).sign(Buffer.from("x".repeat(32))), nonce },
    "изменён": { token: token.replace(/\.([^.]+)\./, (_, body) => `.${Buffer.from(Buffer.from(body, "base64url").toString().replace("001234", "001235")).toString("base64url")}.`), nonce },
    "мусор": { token: "a.b.c", nonce },
    "пусто": {},
    "не строка": { token: { toString: 1 }, nonce: 5 },
  }
  for (const [what, proof] of Object.entries(answers)) {
    const { status, body } = await api("apple", { ...proof, device: iphone, creates: true })
    assert.deepEqual([status, body.error], [401, "wrong_apple"], what)
  }
  assert.deepEqual(store.names, [])
  assert.equal((await api("apple", { token, nonce, device: iphone, creates: true })).status, 200)
})

test("ключи Apple не скачались — просим повторить, а не говорим «не подошло»", async () => {
  const server = createServer((_, answer) => answer.writeHead(500).end()).listen(0, "127.0.0.1")
  await new Promise((done) => server.once("listening", done))
  const { port } = server.address() as { port: number }
  for (const address of [`http://127.0.0.1:${port}/keys`, "http://127.0.0.1:1/keys"]) {
    const api = connect(new OpenStore(), Date.now, appleCheck(createRemoteJWKSet(new URL(address))))
    const { status, body } = await api("apple", { ...(await apple.proof(WHO)), device: iphone, creates: true })
    assert.deepEqual([status, body.error], [503, "busy"], address)
  }
  server.close()
})

test("к аккаунту Apple добавляют логин с паролем и входят с ним", async () => {
  const { api, enter } = start()
  await api("signup", { login: "занятый", password, device: car })
  const { token } = await enter(WHO, iphone, true)
  assert.equal((await api("password", { password }, token)).body.error, "bad_login")
  assert.equal((await api("password", { password: "123", login: "samvel" }, token)).body.error, "bad_password")
  assert.equal((await api("password", { password, login: "Занятый" }, token)).body.error, "taken")
  assert.equal((await api("signin", { login: "samvel", password, device: car })).status, 401)
  assert.equal((await api("password", { password, login: " Samvel " }, token)).status, 200)
  // Ответ не дошёл, и приложение повторило
  assert.equal((await api("password", { password, login: "Samvel" }, token)).status, 200)
  const second = (await api("signin", { login: "samvel", password, device: car })).body
  assert.equal(second.login, "Samvel")
  assert.equal((await api("me", {}, second.token)).body.devices.length, 2)
  // Дальше меняется только пароль: логин у аккаунта один
  assert.equal((await api("password", { password: "совсем новый", login: "другой" }, token)).status, 200)
  assert.equal((await api("signin", { login: "samvel", password: "совсем новый", device: car })).status, 200)
  assert.equal((await api("signin", { login: "другой", password: "совсем новый", device: car })).status, 401)
})

test("логин задают с двух устройств сразу — остаётся один, второй никем не занят", async () => {
  const { api, store, enter } = start()
  const [first, second] = [await enter(WHO, iphone, true), await enter(WHO, ipad)]
  const answers = await Promise.all([
    api("password", { password, login: "первый" }, first.token),
    api("password", { password, login: "второй" }, second.token),
  ])
  assert.deepEqual(answers.map(({ status }) => status).sort(), [200, 409])
  assert.equal(store.names.filter((name) => name.startsWith("login/")).length, 1)
  const { login } = (await api("me", {}, first.token)).body
  assert.equal((await api("signin", { login, password, device: car })).status, 200)
})

test("к логину подключают Apple, и вход с Apple открывает тот же аккаунт", async () => {
  const { api, enter, clock } = start()
  const { token } = (await api("signup", { login: "samvel", password, device: iphone })).body
  assert.equal((await api("me", {}, token)).body.hasApple, false)
  const add = async (who: string, key: string) => api("apple/add", await apple.proof(who, clock.now), key)
  assert.equal((await add(WHO, token)).status, 200)
  assert.equal((await add(WHO, token)).status, 200)
  assert.equal((await enter(WHO, ipad)).login, "samvel")
  // Чужим Apple уже открывается другой аккаунт
  const other = (await api("signup", { login: "другой", password, device: car })).body
  assert.equal((await add(WHO, other.token)).body.error, "taken")
  assert.equal((await api("apple/add", { token: "a.b.c", nonce: "0123456789abcdef" }, token)).body.error, "wrong_apple")
  assert.equal((await add(WHO, "somebody.else")).body.error, "signed_out")
  // Сменили Apple на другую — прежняя больше не открывает
  assert.equal((await add("001234.second.0911", token)).status, 200)
  assert.deepEqual(await enter(WHO, ipad), { isNew: true })
  assert.equal((await enter("001234.second.0911", ipad)).login, "samvel")
})

test("машина входит в аккаунт Apple по коду", async () => {
  const { api, enter } = start()
  const { token } = await enter(WHO, iphone, true)
  const { code, secret } = (await api("link/start", { device: car })).body
  await api("link/confirm", { code }, token)
  const ready = (await api("link/claim", { code, secret })).body
  assert.deepEqual([ready.isReady, ready.login], [true, ""])
  assert.equal((await api("sync", { changes: {} }, ready.token)).body.hasApple, true)
})

test("удалённый аккаунт Apple не оставляет ничего, а сам номер на сервере не лежит", async () => {
  const { api, store, enter } = start()
  const { token } = await enter(WHO, iphone, true)
  assert.ok(!store.text.includes(WHO))
  await api("password", { password, login: "samvel" }, token)
  await api("sync", { changes: { favorites: { add: [{ title: "Кукушка", artist: "Кино" }] } } }, token)
  assert.equal((await api("delete", {}, token)).status, 200)
  assert.deepEqual(store.names, [])
  assert.deepEqual(await enter(WHO, iphone), { isNew: true })
})
