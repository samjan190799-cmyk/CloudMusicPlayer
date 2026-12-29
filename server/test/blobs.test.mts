import assert from "node:assert/strict"
import { mkdtemp, rm } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { test } from "node:test"
import { BlobsServer } from "@netlify/blobs/server"
import { BlobStore } from "../src/blobs.mts"
import { MemoryStore, update, type Store } from "../src/store.mts"
import { Device, song } from "./device.mts"
import { connect } from "./helpers.mts"

/**
 * Netlify Blobs на этом компьютере — тот же сервер, что и у `netlify dev`. Записи сразу с двух сторон он, в отличие
 * от настоящего, не различает, поэтому здесь всё по очереди, а одновременные проверяются на хранилище в памяти
 */
async function withBlobs(check: (store: Store) => Promise<void>): Promise<void> {
  const directory = await mkdtemp(join(tmpdir(), "blobs-"))
  const server = new BlobsServer({ directory, token: "test" })
  const { port } = await server.start()
  const url = `http://localhost:${port}`
  try {
    await check(new BlobStore("cloudplayer", { siteID: "site", token: "test", edgeURL: url, uncachedEdgeURL: url }))
  } finally {
    await server.stop()
    await rm(directory, { recursive: true, force: true })
  }
}

async function checkStore(store: Store): Promise<void> {
  assert.equal(await store.get("account/нет"), null)
  const first = await store.create("account/a", { n: 1 })
  assert.ok(first)
  assert.equal(await store.create("account/a", { n: 2 }), null, "чужую запись новой не затереть")
  assert.deepEqual(await store.get("account/a"), { value: { n: 1 }, etag: first })
  const second = await store.replace("account/a", { n: 2 }, first)
  assert.ok(second && second !== first)
  assert.equal(await store.replace("account/a", { n: 3 }, first), null, "запись с тех пор изменилась")
  assert.equal(await store.replace("account/b", { n: 3 }, first), null, "записи нет")
  assert.equal(await store.get("account/b"), null)
  await store.create("link/1", {})
  assert.deepEqual(await store.keys("account/"), ["account/a"])
  await update<{ n: number }>(store, "account/a", ({ n }) => ({ n: n + 1 }))
  assert.equal((await store.get<{ n: number }>("account/a"))!.value.n, 3)
  await store.remove("account/a")
  await store.remove("account/a")
  assert.equal(await store.get("account/a"), null)
}

test("хранилище в памяти", async () => {
  const store = new MemoryStore()
  await checkStore(store)
  await store.create("n", { n: 0 })
  await Promise.all(Array.from({ length: 6 }, () => update<{ n: number }>(store, "n", ({ n }) => ({ n: n + 1 }))))
  assert.equal((await store.get<{ n: number }>("n"))!.value.n, 6, "шесть правок сразу — все на месте")
})
test("хранилище Netlify Blobs ведёт себя так же", () => withBlobs(checkStore))

test("вход и общая медиатека поверх Netlify Blobs", () =>
  withBlobs(async (store) => {
    const api = connect(store)
    const devices = [new Device(api, "iPhone"), new Device(api, "Магнитола")] as const
    for (const [n, device] of devices.entries()) {
      const { body } = await api(n ? "signin" : "signup", { login: "samvel", password: "музыка везде", device: { name: device.name, key: `${n}` } })
      device.token = body.token
      device.like(song(n), 1000 + n)
    }
    for (const device of [...devices, ...devices]) await device.sync()
    for (const device of devices) assert.equal(device.titles(), "1 0")
    await api("delete", {}, devices[0].token)
    // Остаётся только число новых аккаунтов за день
    assert.deepEqual((await store.keys("")).filter((key) => !key.startsWith("newcomers/")), [])
  }))
