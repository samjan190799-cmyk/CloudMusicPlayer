import assert from "node:assert/strict"
import { test } from "node:test"
import { recognize } from "../src/accounts.mts"
import { news } from "../src/news.mts"
import { connect, OpenStore } from "./helpers.mts"

const PATIENCE = { hold: 400, look: 20, lookAlone: 150 }

/** Аккаунт, где с телефона уже отправили медиатеку. `ask` — «есть новое?» от компьютера */
async function start() {
  const store = new OpenStore()
  const clock = { now: Date.now() }
  const api = connect(store, () => clock.now)
  const sign = (name: string) => ({ login: "samvel", password: "музыка везде", device: { name, key: name } })
  const phone: string = (await api("signup", sign("iPhone"))).body.token
  const computer: string = (await api("signin", sign("Компьютер"))).body.token
  const like = (video: string) => api("sync", { have: "", changes: { favorites: { add: [{ video, title: video, artist: "Кино" }] } } }, phone)
  const { etag } = (await like("aaaaaaaaaaa")).body
  let looks = 0
  const tag = store.tag.bind(store)
  store.tag = (key) => (looks++, tag(key))
  const ask = async (have: unknown) => {
    const from = performance.now()
    const { isNew } = await news(store, await recognize(store, computer, clock.now), have, clock.now, PATIENCE)
    return { isNew, time: performance.now() - from }
  }
  return { store, api, clock, phone, computer, like, etag, ask, looks: () => looks }
}

test("медиатека уже другая — ответ сразу", async () => {
  const { ask, etag } = await start()
  for (const have of ["", '"старая"', undefined]) {
    const { isNew, time } = await ask(have)
    assert.ok(isNew && time < 100)
  }
  assert.equal((await ask(etag)).isNew, false)
})

test("нового нет — ответ ждёт, а как только медиатеку изменили, приходит", async () => {
  const { ask, etag, like } = await start()
  setTimeout(() => like("bbbbbbbbbbb"), 120)
  const { isNew, time } = await ask(etag)
  assert.ok(isNew)
  assert.ok(time > 100 && time < 300, `${time} мс`)
})

test("менять медиатеку некому — смотрим реже", async () => {
  const { ask, etag, clock, looks, api, computer } = await start()
  clock.now += 3_600_000
  await api("me", {}, computer)
  assert.equal((await ask(etag)).isNew, false)
  assert.ok(looks() <= 4, `${looks()} раз`)
})

test("устройство отключили — отказ, как и на остальные запросы", async () => {
  const { api, computer, phone } = await start()
  const { devices } = (await api("me", {}, phone)).body
  await api("device/remove", { id: devices.find(({ name }: { name: string }) => name === "Компьютер").id }, phone)
  const { status, body } = await api("news", { have: "" }, computer)
  assert.deepEqual([status, body.error], [401, "signed_out"])
  assert.equal((await api("news", { have: "" }, phone)).body.isNew, true)
})

test("аккаунт ещё пустой — ждём первую песню, а медиатека пропала — это тоже новость", async () => {
  const { ask, etag, like, store } = await start()
  for (const key of await store.keys("library/")) await store.remove(key)
  assert.equal((await ask(etag)).isNew, true)
  assert.equal((await ask("")).isNew, false)
  setTimeout(() => like("ccccccccccc"), 60)
  assert.equal((await ask("")).isNew, true)
})

test("аккаунт удалили — отказ", async () => {
  const { ask, etag, api, phone, computer } = await start()
  await api("delete", {}, phone)
  await assert.rejects(ask(etag), { code: "signed_out" })
  assert.equal((await api("news", { have: etag }, computer)).status, 401)
})
