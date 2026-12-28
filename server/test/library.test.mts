import assert from "node:assert/strict"
import { test } from "node:test"
import { identity, mergeSongs, type Song } from "../src/library.mts"
import { Device, key, song } from "./device.mts"
import { connect, OpenStore } from "./helpers.mts"

const HOUR = 3_600_000

/** Аккаунт и несколько вошедших в него устройств */
async function start(count = 2, store = new OpenStore()) {
  const clock = { shift: 0 }
  const api = connect(store, () => Date.now() + clock.shift)
  const devices: Device[] = []
  for (let n = 0; n < count; n++) {
    const device = new Device(api, `Устройство ${n + 1}`)
    const sign = { login: "samvel", password: "музыка везде", device: { name: device.name, key: `${n}` } }
    device.token = (await api(n ? "signin" : "signup", sign)).body.token
    devices.push(device)
  }
  return { api, store, clock, devices: devices as [Device, Device, ...Device[]] }
}

test("♥ с одного устройства появляется на другом, снятое — пропадает", async () => {
  const { devices: [iphone, car] } = await start()
  iphone.like(song(1), 1000)
  iphone.like(song(2), 2000)
  await iphone.sync()
  await car.sync()
  assert.equal(car.titles(), "2 1")
  car.unlike(song(1))
  car.like(song(3), 3000)
  await car.sync()
  await iphone.sync()
  assert.equal(iphone.titles(), "3 2")
})

test("оба устройства были со своими песнями: складываются, одинаковая остаётся одна", async () => {
  const { devices: [iphone, car] } = await start()
  iphone.like({ video: "aaaaaaaaaaa", title: "Кукушка", artist: "Кино" }, 1000)
  iphone.like(song(1), 2000)
  // Та же песня, но другой ролик и номер Apple
  car.like({ video: "bbbbbbbbbbb", apple: "77", title: "КУКУШКА", artist: "Кино feat. Кто-то" }, 3000)
  car.like(song(2), 5000)
  await iphone.sync()
  await car.sync()
  assert.deepEqual(car.now.favorites.map(key), ["video000002", "video000001", "aaaaaaaaaaa"])
  assert.equal(car.now.favorites.at(-1)!.apple, "77", "номер Apple достался общей песне")
  await iphone.sync()
  assert.deepEqual(iphone.now.favorites, car.now.favorites)
})

test("на новом устройстве два ролика одной песни: общая узнаётся один раз, второй не пропадает", async () => {
  const { devices: [iphone, car] } = await start()
  iphone.like({ video: "aaaaaaaaaaa", title: "Кукушка", artist: "Кино" }, 1000)
  car.like({ video: "bbbbbbbbbbb", title: "Кукушка", artist: "Кино" }, 3000)
  car.like({ video: "ccccccccccc", title: "Кукушка", artist: "Кино" }, 4000)
  await iphone.sync()
  await car.sync()
  assert.equal(car.now.favorites.length, 2)
})

test("второй ролик той же песни можно полюбить отдельно: ♥ не гаснет", async () => {
  const { devices: [iphone] } = await start(1)
  iphone.like({ video: "aaaaaaaaaaa", title: "Кукушка", artist: "Кино" }, 1000)
  await iphone.sync()
  iphone.like({ video: "bbbbbbbbbbb", title: "Кукушка", artist: "Кино" }, 2000)
  await iphone.sync()
  assert.equal(iphone.now.favorites.length, 2)
})

test("песня из каталога Apple узнаётся, когда у неё находится ролик", async () => {
  const { devices: [android, iphone] } = await start()
  android.like({ apple: "123", title: "Звезда по имени Солнце", artist: "Кино" }, 1000)
  await android.sync()
  await iphone.sync()
  assert.equal(iphone.now.favorites[0]!.video, undefined)
  // Android нашёл ролик и присылает песню ещё раз, уже с ним
  const { status } = await connectChange(android, { favorites: { add: [{ apple: "123", video: "ddddddddddd", title: "Звезда по имени Солнце", artist: "Кино" }] } })
  assert.equal(status, 200)
  await iphone.sync()
  assert.deepEqual(iphone.now.favorites.map(({ video, apple, at }) => [video, apple, at]), [["ddddddddddd", "123", 1000]])
})

test("свои файлы без исполнителя не сливаются в одну песню", async () => {
  const { devices: [iphone, car] } = await start()
  iphone.like({ title: "Track 01", artist: "Неизвестный исполнитель" }, 1000)
  car.like({ title: "Track 01", artist: "", video: "eeeeeeeeeee" }, 2000)
  await iphone.sync()
  await car.sync()
  assert.equal(car.now.favorites.length, 2)
})

test("♥ и 👎 одной песне на разных устройствах: верно то, что поставили позже", async () => {
  for (const [liked, disliked, hearts, marks] of [[1000, 2000, 0, 1], [2000, 1000, 1, 0]] as const) {
    const { devices: [iphone, car] } = await start()
    iphone.like(song(1), liked)
    car.dislike(song(1), disliked)
    await iphone.sync()
    await car.sync()
    await iphone.sync()
    for (const device of [iphone, car]) assert.deepEqual([device.now.favorites.length, device.now.dislikes.length], [hearts, marks])
  }
})

test("плейлист: чужие песни, удаления и порядок не теряются", async () => {
  const { devices: [iphone, car] } = await start()
  iphone.now.playlists.push({ id: "p1", name: "Дорога", at: 1000, songs: [1, 2, 3, 4].map((n) => song(n)) })
  await iphone.sync()
  await car.sync()
  // iPhone добавил песню в конец и удалил первую, машина переставила и добавила свою в начало
  iphone.playlist("p1").songs = [2, 3, 4, 5].map((n) => song(n))
  car.playlist("p1").songs = [6, 4, 3, 2, 1].map((n) => song(n))
  car.playlist("p1").name = "В дорогу"
  await iphone.sync()
  await car.sync()
  await iphone.sync()
  assert.equal(car.titles(car.playlist("p1").songs), "6 4 5 3 2")
  assert.deepEqual(iphone.now.playlists, car.now.playlists)
  assert.equal(iphone.playlist("p1").name, "В дорогу")
})

test("узнали ролик песни: удалённая не возвращается, а разные ролики её не раздваивают", async () => {
  const { devices: [iphone, car] } = await start()
  const [first, second] = [{ title: "Кукушка", artist: "Кино" }, { title: "Звезда", artist: "Кино" }]
  const playlist = (songs: unknown[], more = {}) => ({ id: "p1", at: 1000, songs, ...more })
  await connectChange(iphone, { favorites: { add: [first, second] }, playlists: { add: [playlist([first, second], { name: "Дорога" })] } })
  await connectChange(car, { favorites: { remove: [first], fill: [{ ...second, video: "aaaaaaaaaaa" }] } })
  const found = [{ ...first, video: "ccccccccccc" }, { ...second, video: "bbbbbbbbbbb" }]
  const { library } = (await connectChange(iphone, {
    favorites: { fill: found }, playlists: { edit: [playlist(found, { before: [first, second] })] },
  })).body
  assert.deepEqual(library.favorites.map(({ title, video }: Song) => [title, video]), [["Звезда", "aaaaaaaaaaa"]])
  // Ролик на устройстве сменился, а потом песню убрали: она уходит, хоть на сервере у неё прежний ролик
  const other = { ...second, video: "ddddddddddd" }
  const after = (await connectChange(iphone, { playlists: { edit: [playlist([found[0]], { before: [found[0], other] })] } })).body.library.playlists[0]
  assert.deepEqual([after.name, after.songs.map(({ title }: Song) => title)], ["Дорога", ["Кукушка"]])
})

test("iPhone находит ролики для песен без звука: они дополняются везде, а списки не меняются", async () => {
  const { devices: [android, iphone] } = await start()
  const star: Song = { apple: "123", title: "Звезда по имени Солнце", artist: "Кино" }
  const own: Song = { title: "Кукушка", artist: "Кино", file: true }
  android.like(star, 1000)
  android.like(own, 2000)
  android.like(song(1), 3000)
  android.dislike({ title: "Спокойная ночь", artist: "Кино" }, 4000)
  android.now.playlists = [{ id: "дорога", name: "Дорога", at: 1, songs: [song(2), own, star, song(3)] }]
  await android.sync()
  await iphone.sync()
  const found = [
    { apple: "123", video: "ddddddddddd", title: "Звезда по имени Солнце", artist: "Кино", seconds: 225 },
    { video: "eeeeeeeeeee", title: "Кукушка", artist: "Кино" },
    { video: "fffffffffff", title: "Спокойная ночь", artist: "Кино" },
    // У этой ролик уже есть, а той в медиатеке вовсе нет
    { video: "ggggggggggg", title: "Песня 1", artist: "Кино" },
    { video: "hhhhhhhhhhh", title: "Чужая", artist: "Никто" },
    { title: "Без ролика", artist: "Кино" },
  ]
  const answer = await iphone.api("sync", { have: iphone.have, now: Date.now(), wantsAll: true, changes: { found } }, iphone.token)
  assert.equal(answer.status, 200)
  const { favorites, playlists, dislikes } = answer.body.library
  assert.deepEqual(favorites.map(key), ["video000001", "eeeeeeeeeee", "ddddddddddd"])
  assert.deepEqual([favorites[2].seconds, favorites[2].at, favorites[1].file], [225, 1000, undefined])
  assert.deepEqual(playlists[0].songs.map(key), ["video000002", "eeeeeeeeeee", "ddddddddddd", "video000003"])
  assert.deepEqual(dislikes.map(key), ["fffffffffff"])
  // Для Android это те же самые песни
  await android.sync()
  assert.deepEqual(android.now.favorites, favorites)
  // Повтор ничего не меняет
  const again = await iphone.api("sync", { have: answer.body.etag, now: Date.now(), changes: { found } }, iphone.token)
  assert.deepEqual([again.body.etag, again.body.library], [answer.body.etag, undefined])
})

test("удалённый плейлист не возвращается, даже если в него добавили песню", async () => {
  const { devices: [iphone, car] } = await start()
  iphone.now.playlists.push({ id: "P1", name: "Дорога", at: 1000, songs: [song(1)] })
  await iphone.sync()
  await car.sync()
  assert.equal(car.now.playlists[0]!.id, "p1", "номер плейлиста — строчными: iPhone и Android пишут его по-разному")
  iphone.now.playlists = []
  car.playlist("p1").songs.push(song(2))
  await iphone.sync()
  await car.sync()
  assert.equal(car.now.playlists.length, 0)
})

test("объединение списков", () => {
  const list = (text: string) => [...text].map((letter) => song(letter))
  for (const [current, before, after, result, what] of [
    ["abc", "abc", "abcd", "abcd", "добавили в конец"],
    ["abcx", "abc", "abcd", "abcdx", "добавили оба"],
    ["ac", "abc", "abcd", "acd", "там удалили, здесь добавили"],
    ["abcx", "abc", "ac", "acx", "здесь удалили, там добавили"],
    ["cba", "abc", "abcd", "cdba", "там переставили, здесь добавили после c"],
    ["abcx", "abc", "cab", "cxab", "здесь переставили, там добавили после c"],
    ["ab", "abc", "cba", "ba", "там удалили c, здесь переставили"],
    ["", "abc", "abcd", "d", "там удалили всё"],
    ["abc", "", "bcd", "abcd", "устройство вернулось со своей копией"],
    ["abc", "abc", "", "", "здесь удалили всё"],
    ["xab", "ab", "yab", "yxab", "оба добавили в начало"],
  ] as const) {
    assert.equal(mergeSongs(list(current), list(before), list(after)).map((s) => s.title.at(-1)).join(""), result, what)
  }
})

test("история складывается, а повтор запроса ничего не удваивает", async () => {
  const { devices: [iphone, car] } = await start()
  const now = Date.now()
  const plays = (count: number, at: number) => ({ history: { add: [{ ...song(1), count, at }] } })
  await connectChange(iphone, plays(3, now - 5000))
  await connectChange(iphone, plays(3, now - 5000))
  const { body } = await connectChange(car, plays(2, now - 1000))
  assert.deepEqual(body.library.history.map(({ count, at }: Song) => [count, at]), [[5, now - 1000]])
  const cleared = await connectChange(car, { clearsHistory: true, history: { add: [{ ...song(2), at: now }] } })
  assert.deepEqual(cleared.body.library.history.map(({ title, count }: Song) => [title, count]), [["Песня 2", 1]])
})

test("подписки, альбомы и память ассистента", async () => {
  const { devices: [iphone, car] } = await start()
  await connectChange(iphone, {
    follows: { add: [{ id: "42", kind: "artist", title: "Кино", at: 1000 }] },
    albums: { add: [{ id: "7", kind: "album", title: "Группа крови", artist: "Кино", at: 1000 }, { id: "pl.1", kind: "playlist", title: "Рок", at: 900, songs: [song(1)] }] },
    notes: { add: [{ text: "Любит Кино", artist: "Кино", opinion: "love", at: 1000 }] },
  })
  const { library } = (await connectChange(car, {
    follows: { add: [{ id: "dz:9", kind: "artist", title: "КИНО", cover: "https://img/1.jpg", at: 2000 }] },
    albums: { add: [{ id: "dz:7", kind: "album", title: "Группа крови", artist: "Кино", year: 1988, at: 2000 }], remove: [{ id: "pl.1", kind: "playlist", title: "Рок" }] },
    notes: { add: [{ text: "любит кино!", at: 2000 }] },
  })).body
  assert.deepEqual(library.follows, [{ id: "42", kind: "artist", title: "Кино", cover: "https://img/1.jpg", at: 1000 }])
  assert.deepEqual(library.albums, [{ id: "7", kind: "album", title: "Группа крови", artist: "Кино", year: 1988, at: 1000 }])
  assert.deepEqual(library.notes, [{ text: "Любит Кино", artist: "Кино", opinion: "love", at: 1000 }])
})

test("скачанное видно другим устройствам и уходит вместе с устройством", async () => {
  const { api, devices: [iphone, car] } = await start()
  iphone.now.songs = [song(1), { title: "Своя запись", artist: "Друг", file: true }]
  await iphone.sync()
  const seen = (await connectChange(car, {})).body
  const id = seen.devices.find(({ name }: any) => name === "Устройство 1").id
  assert.deepEqual(seen.library.songs[id].map(({ title, file }: Song) => [title, file]), [["Песня 1", undefined], ["Своя запись", true]])
  assert.deepEqual((await connectChange(iphone, {})).body.library.songs, {}, "свой список устройству не нужен")
  await api("signout", {}, iphone.token)
  assert.deepEqual((await connectChange(car, {})).body.library.songs, {})
})

test("ничего не изменилось — медиатека не передаётся", async () => {
  const { store, devices: [iphone, car] } = await start()
  iphone.now.songs = [song(1)]
  car.now.songs = [song(2)]
  await iphone.sync()
  await car.sync()
  await iphone.sync()
  const before = store.text
  const answers = [await connectChange(car, {}, car.have), await connectChange(iphone, {}, iphone.have), await connectChange(car, {}, car.have)]
  assert.ok(answers.every(({ body }) => body.library === undefined && body.etag === iphone.have))
  assert.equal(store.text, before)
  const all = await car.api("sync", { have: car.have, wantsAll: true }, car.token)
  assert.equal(all.body.etag, car.have)
  assert.ok(all.body.library, "список пропал — присылаем всё")
})

test("часы магнитолы отстают на годы: время песен поправляется, будущему не верим", async () => {
  const { devices: [iphone, car] } = await start()
  const now = Date.now()
  await connectChange(iphone, { favorites: { add: [{ ...song(1), at: now - HOUR }] } })
  const wrong = Date.UTC(2015, 0, 1)
  const { library } = (await connectChange(car, { favorites: { add: [{ ...song(2), at: wrong - 1000 }, { ...song(3), at: wrong + 40 * HOUR }] } }, "", wrong)).body
  assert.deepEqual(library.favorites.map(({ title }: Song) => title), ["Песня 3", "Песня 2", "Песня 1"])
  assert.ok(library.favorites.every(({ at }: Song) => at! <= Date.now()))
})

test("общая медиатека пропала с сервера — устройство присылает свою, а не остаётся пустым", async () => {
  const { store, devices: [iphone] } = await start(1)
  iphone.like(song(1))
  await iphone.sync()
  for (const name of store.names) if (name.startsWith("library/")) await store.remove(name)
  await iphone.sync()
  assert.equal(iphone.titles(), "1")
  assert.ok(store.names.some((name) => name.startsWith("library/")))
})

test("все пишут одновременно — не теряется ни одна песня", async () => {
  const { devices } = await start(8)
  for (const [n, device] of devices.entries()) device.like(song(n), 1000 + n)
  await Promise.all(devices.map((device) => device.sync()))
  await Promise.all(devices.map((device) => device.sync()))
  for (const device of devices) assert.equal(device.titles(), "7 6 5 4 3 2 1 0")
})

test("копия медиатеки — раз в день, хранится неделя", async () => {
  const { store, clock, devices: [iphone] } = await start(1)
  for (let day = 0; day < 12; day++) {
    for (const n of [1, 2]) await connectChange(iphone, { favorites: { add: [song(day * 10 + n)] } })
    clock.shift += 24 * HOUR
  }
  const backups = store.names.filter((name) => name.startsWith("backup/"))
  assert.equal(backups.length, 7)
  assert.equal((await store.get<{ favorites: Song[] }>(backups.at(-1)!))!.value.favorites.length, 22, "копия — то, что было до первого изменения за день")
})

test("мусор в запросе не портит медиатеку", async () => {
  const { devices: [iphone] } = await start(1)
  const { status, body } = await connectChange(iphone, {
    favorites: { add: [null, 5, "x", {}, { title: 7 }, { title: "Есть", artist: null, seconds: "x", cover: "javascript:1", video: "../..", at: Infinity, лишнее: 1 }] },
    playlists: { add: [{ name: "без номера" }, { id: "p", songs: "x" }], edit: [{}], remove: [{}, null] },
    history: "x", notes: [1], albums: { add: { a: 1 } }, follows: null,
  })
  assert.equal(status, 200)
  const { at, ...clean } = body.library.favorites[0]
  assert.deepEqual([clean, typeof at, body.library.favorites.length], [{ title: "Есть", artist: "" }, "number", 1])
  assert.deepEqual(body.library.playlists.map(({ id, name, songs }: any) => [id, name, songs]), [["p", "Плейлист", []]])
})

test("как узнаётся песня", () => {
  const is = (a: string, b: string) => identity({ title: a.split(" — ")[1]!, artist: a.split(" — ")[0]! }) === identity({ title: b.split(" — ")[1]!, artist: b.split(" — ")[0]! })
  assert.ok(is("Макс Корж — Тёплый", "МАКС КОРЖ — Теплый"))
  assert.ok(is("Егор Крид — На дне (feat. Кто-то)", "Егор Крид & Другой — На дне"))
  assert.ok(is("Кино - Topic — Кукушка", "Кино — Кукушка"))
  assert.ok(!is("Кино — Кукушка", "Кино — Кукушка (Live)"))
  assert.ok(!is("Кино — Кукушка", "Полина Гагарина — Кукушка"))
  assert.equal(identity({ title: "Track 01", artist: "Google Drive" }), null)
})

test("случайные правки с пяти устройств: все приходят к одному и тому же, лишнего и пропавшего нет", async () => {
  const signed = await start(5)
  for (let seed = 1; seed <= 300; seed++) {
    const random = generator(seed)
    const pick = (limit: number) => Math.floor(random() * limit)
    // Вход считается долго, поэтому он один на все варианты, а медиатека у каждого своя
    const api = connect(signed.store.copy())
    const devices = signed.devices.map(({ name, token }) => Object.assign(new Device(api, name), { token })) as typeof signed.devices
    let time = 1000
    /** Какие имена давали каждому плейлисту */
    const names = new Map<string, string[]>()
    for (let step = 0; step < 60; step++) {
      const device = devices[pick(5)]!
      const some = song(pick(12))
      const at = (time += 10)
      const list = device.now.playlists[pick(device.now.playlists.length)]
      const act = pick(10)
      if (act <= 1) device.like(some, at)
      else if (act === 2) device.unlike(some)
      else if (act === 3) device.dislike(some, at)
      else if (act === 4 && device.now.playlists.length < 3) {
        device.now.playlists.push({ id: `p${step}`, name: `Список ${step}`, at, songs: [song(pick(12))] })
        names.set(`p${step}`, [`Список ${step}`])
      } else if (act === 5 && list && !list.songs.some((other) => key(other) === key(some))) list.songs.splice(pick(list.songs.length + 1), 0, some)
      else if (act === 6 && list) list.songs.splice(pick(list.songs.length), 1)
      else if (act === 7 && list) list.songs.sort(() => random() - 0.5)
      else if (act === 8 && list) names.get(list.id)!.push((list.name = `Имя ${step}`))
      else await device.sync(random() < 0.3 ? () => device.like(song(pick(12)), (time += 10)) : undefined)
    }
    for (let round = 0; round < 2; round++) for (const device of devices) await device.sync()
    const { favorites, dislikes, playlists } = devices[0].now
    for (const device of devices) assert.deepEqual({ ...device.now, songs: [] }, { favorites, dislikes, playlists, songs: [] }, `вариант ${seed}`)
    const hearts = favorites.map(key)
    assert.equal(new Set(hearts).size, hearts.length, "повторов нет")
    assert.ok(!dislikes.some((mark) => hearts.includes(key(mark))), "у песни не бывает и ♥, и 👎")
    for (const { id, name, songs } of playlists) {
      assert.ok(names.get(id)?.includes(name), `«${name}» — такого имени плейлисту не давали`)
      assert.equal(new Set(songs.map(key)).size, songs.length)
    }
  }
})

/** Запрос от имени устройства в обход его собственной памяти */
function connectChange(device: Device, changes: unknown, have = "", now = Date.now()) {
  return device.api("sync", { have, now, changes }, device.token)
}

function generator(seed: number): () => number {
  return () => {
    seed = (seed + 0x6d2b79f5) | 0
    let t = Math.imul(seed ^ (seed >>> 15), 1 | seed)
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
}
