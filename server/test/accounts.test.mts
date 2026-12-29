import assert from "node:assert/strict"
import { test } from "node:test"
import { handle } from "../src/api.mts"
import { connect, OpenStore } from "./helpers.mts"

const MINUTE = 60_000
const phone = { name: "Телефон", kind: "phone", key: "phone-1" }
const car = { name: "Магнитола", kind: "car", key: "car-1" }

/** Сервер со своими часами */
function start() {
  const store = new OpenStore()
  const clock = { now: Date.UTC(2026, 11, 28, 12) }
  return { store, clock, api: connect(store, () => clock.now) }
}

test("аккаунт создаётся, устройство видит себя и может выйти", async () => {
  const { api } = start()
  const { status, body } = await api("signup", { login: " Samvel ", password: "музыка везде", device: phone })
  assert.equal(status, 200)
  assert.equal(body.login, "Samvel")
  const me = await api("me", {}, body.token)
  assert.deepEqual(me.body.devices.map(({ name, kind, isThis }: any) => [name, kind, isThis]), [["Телефон", "phone", true]])
  assert.equal((await api("signout", {}, body.token)).status, 200)
  assert.equal((await api("me", {}, body.token)).body.error, "signed_out")
})

test("какие бывают устройства: незнакомое считается телефоном", async () => {
  const { api } = start()
  const kinds = ["iphone", "ipad", "phone", "tablet", "car", "computer", "утюг"]
  const { token } = (await api("signup", { login: "samvel", password: "музыка везде", device: { ...phone, kind: kinds[0], key: kinds[0] } })).body
  for (const kind of kinds.slice(1)) await api("signin", { login: "samvel", password: "музыка везде", device: { name: kind, kind, key: kind } })
  const { devices } = (await api("me", {}, token)).body
  assert.deepEqual(devices.map(({ kind }: any) => kind).sort(), ["car", "computer", "ipad", "iphone", "phone", "phone", "tablet"])
})

test("за сутки — не больше двадцати новых аккаунтов", async () => {
  const { api, clock } = start()
  const register = (n: number) => api("signup", { login: `user${n}`, password: "музыка везде", device: { ...phone, key: `phone-${n}` } })
  for (let n = 0; n < 20; n++) assert.equal((await register(n)).status, 200)
  const extra = await register(20)
  assert.deepEqual([extra.status, extra.body], [403, { error: "full", message: "Сегодня новые аккаунты уже не создаются. Попробуйте завтра" }])
  // Тем, кто уже зарегистрирован, это не мешает
  assert.equal((await api("signin", { login: "user1", password: "музыка везде", device: car })).status, 200)
  clock.now += 24 * 60 * MINUTE
  assert.equal((await register(20)).status, 200)
})

test("один и тот же логин второй раз не создать, как его ни напиши", async () => {
  const { api } = start()
  await api("signup", { login: "Me@Mail.ru", password: "музыка везде", device: phone })
  await api("signup", { login: "+374 (91) 12-34-56", password: "музыка везде", device: phone })
  for (const login of ["me@mail.ru", " ME@MAIL.RU ", "37491123456", "+37491123456"]) {
    assert.equal((await api("signup", { login, password: "музыка везде", device: car })).body.error, "taken", login)
    assert.equal((await api("signin", { login, password: "музыка везде", device: car })).status, 200, login)
  }
})

test("логин занимают двое сразу — достаётся одному, лишнего аккаунта не остаётся", async () => {
  const { api, store } = start()
  const answers = await Promise.all([1, 2, 3].map((n) => api("signup", { login: "samvel", password: "музыка везде", device: { key: `${n}` } })))
  assert.deepEqual(answers.map(({ status }) => status).sort(), [200, 409, 409])
  assert.equal(store.names.filter((name) => name.startsWith("account/")).length, 1)
})

test("простые пароли и пустые логины не проходят", async () => {
  const { api } = start()
  for (const password of ["", "1234567", "12345678", "11111111", "qwerty123", "samvel90", "йцукенгш"]) {
    assert.equal((await api("signup", { login: "Samvel90", password, device: phone })).body.error, "bad_password", password)
  }
  assert.equal((await api("signup", { login: "  a ", password: "музыка везде", device: phone })).body.error, "bad_login")
  assert.equal((await api("signup", {})).body.error, "bad_login")
})

test("пароль с «й» подходит, как бы его ни набрала клавиатура", async () => {
  const { api } = start()
  await api("signup", { login: "samvel", password: "мой пароль".normalize("NFD"), device: phone })
  assert.equal((await api("signin", { login: "samvel", password: "мой пароль".normalize("NFC"), device: car })).status, 200)
})

test("неверный пароль и незнакомый логин — один и тот же ответ, после восьми ошибок — пауза", async () => {
  const { api, clock } = start()
  await api("signup", { login: "samvel", password: "музыка везде", device: phone })
  const stranger = await api("signin", { login: "никто", password: "музыка везде", device: car })
  const wrong = await api("signin", { login: "samvel", password: "не тот пароль", device: car })
  assert.deepEqual(stranger, wrong)
  for (let n = 0; n < 7; n++) await api("signin", { login: "samvel", password: "не тот пароль", device: car })
  const locked = await api("signin", { login: "samvel", password: "музыка везде", device: car })
  assert.equal(locked.status, 429)
  assert.match(locked.body.message, /через 15 мин/)
  clock.now += 15 * MINUTE
  assert.equal((await api("signin", { login: "samvel", password: "музыка везде", device: car })).status, 200)
})

test("переустановленное приложение не остаётся в списке вторым устройством", async () => {
  const { api } = start()
  const first = await api("signup", { login: "samvel", password: "музыка везде", device: phone })
  const second = await api("signin", { login: "samvel", password: "музыка везде", device: phone })
  assert.equal((await api("me", {}, second.body.token)).body.devices.length, 1)
  assert.equal((await api("me", {}, first.body.token)).status, 401)
})

test("машина входит по коду: телефон видит её название и разрешает", async () => {
  const { api, store } = start()
  const { token } = (await api("signup", { login: "samvel", password: "музыка везде", device: phone })).body
  const { code, secret, seconds } = (await api("link/start", { device: car })).body
  assert.match(code, /^\d{8}$/)
  assert.equal(seconds, 600)
  assert.deepEqual((await api("link/claim", { code, secret })).body, { isReady: false })
  assert.deepEqual((await api("link/look", { code: `${code.slice(0, 4)} ${code.slice(4)}` }, token)).body.device, { name: "Магнитола", kind: "car" })
  assert.equal((await api("link/confirm", { code }, token)).status, 200)
  const ready = (await api("link/claim", { code, secret })).body
  assert.equal(ready.isReady, true)
  assert.equal(ready.login, "samvel")
  const { devices } = (await api("me", {}, ready.token)).body
  assert.deepEqual(devices.map(({ name }: any) => name).sort(), ["Магнитола", "Телефон"])
  // Ответ мог не дойти: второй такой же вопрос снова впускает, а машина в списке остаётся одна
  const again = (await api("link/claim", { code, secret })).body
  assert.equal((await api("me", {}, again.token)).body.devices.length, 2)
  assert.ok(!store.text.includes(secret))
})

test("чужой код, чужой секрет и старый код никого не впускают", async () => {
  const { api, clock, store } = start()
  const { token } = (await api("signup", { login: "samvel", password: "музыка везде", device: phone })).body
  const other = (await api("signup", { login: "другой", password: "музыка везде", device: { key: "x" } })).body
  const { code, secret } = (await api("link/start", { device: car })).body
  assert.equal((await api("link/confirm", { code })).body.error, "signed_out")
  assert.equal((await api("link/confirm", { code: "00000000" === code ? "00000001" : "00000000" }, token)).body.error, "gone")
  await api("link/confirm", { code }, token)
  assert.equal((await api("link/confirm", { code }, other.token)).body.error, "gone")
  assert.equal((await api("link/claim", { code, secret: "подобрал" })).body.error, "gone")
  clock.now += 11 * MINUTE
  assert.equal((await api("link/claim", { code, secret })).body.error, "gone")
  await api("link/start", { device: car })
  assert.equal(store.names.filter((name) => name.startsWith("link/")).length, 1)
})

test("новый пароль: старый больше не подходит, а вошедшие устройства остаются", async () => {
  const { api } = start()
  const { token } = (await api("signup", { login: "samvel", password: "музыка везде", device: phone })).body
  assert.equal((await api("password", { password: "12345678" }, token)).body.error, "bad_password")
  assert.equal((await api("password", { password: "совсем новый" }, token)).status, 200)
  assert.equal((await api("signin", { login: "samvel", password: "музыка везде", device: car })).status, 401)
  assert.equal((await api("signin", { login: "samvel", password: "совсем новый", device: car })).status, 200)
  assert.equal((await api("me", {}, token)).status, 200)
})

test("другое устройство можно переименовать и отключить", async () => {
  const { api } = start()
  const { token } = (await api("signup", { login: "samvel", password: "музыка везде", device: phone })).body
  const second = (await api("signin", { login: "samvel", password: "музыка везде", device: car })).body
  await api("device/rename", { id: second.device, name: "Моя машина" }, token)
  assert.ok((await api("me", {}, token)).body.devices.some(({ name }: any) => name === "Моя машина"))
  await api("device/remove", { id: second.device }, token)
  assert.equal((await api("me", {}, second.token)).body.error, "signed_out")
  assert.equal((await api("me", {}, token)).body.devices.length, 1)
})

test("удалённый аккаунт не оставляет ничего, и логин снова свободен", async () => {
  const { api, store, clock } = start()
  const { token } = (await api("signup", { login: "samvel", password: "музыка везде", device: phone })).body
  const like = (n: number) => ({ changes: { favorites: { add: [{ title: `Песня ${n}`, artist: "Кино" }] } } })
  await api("sync", like(1), token)
  clock.now += 24 * 60 * MINUTE
  await api("sync", like(2), token)
  assert.ok(store.names.some((name) => name.startsWith("backup/")))
  assert.equal((await api("delete", {}, token)).status, 200)
  assert.deepEqual(store.names, [])
  assert.equal((await api("signup", { login: "samvel", password: "музыка везде", device: phone })).status, 200)
})

test("на сервере нет ни пароля, ни ключа устройства", async () => {
  const { api, store } = start()
  const { token } = (await api("signup", { login: "samvel", password: "музыка везде", device: phone })).body
  assert.ok(!store.text.includes("музыка везде"))
  assert.ok(!store.text.includes(token.split(".")[1]))
})

test("непонятные запросы — отказ, а не поломка", async () => {
  const { api, store } = start()
  assert.equal((await api("nothing")).status, 404)
  assert.equal((await api("constructor")).status, 404)
  assert.equal((await api("sync", {}, "garbage")).status, 401)
  assert.equal((await api("sync", {}, "a.b.c")).status, 401)
  for (const body of ["", "{", "[1]", "null", '"текст"']) {
    const response = await handle(new Request("https://server/api/v1/signin", { method: "POST", body }), store)
    assert.ok([400, 401].includes(response.status), body)
  }
  assert.equal((await handle(new Request("https://server/api/v1/me"), store)).status, 404)
})
