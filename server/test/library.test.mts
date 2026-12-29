import assert from "node:assert/strict"
import { test } from "node:test"
import { identity, mergeSongs, type Heard, type Song } from "../src/library.mts"
import { Device, key, song, station } from "./device.mts"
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
  assert.equal(again.body.etag, answer.body.etag)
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

test("★ с телефона появляются на компьютере в том же порядке, снятые пропадают", async () => {
  const { devices: [iphone, computer] } = await start()
  iphone.star(station(1, { url: "https://radio.example/1.m3u8", logo: "https://radio.example/1.png", country: "Россия", code: "RU", codec: "AAC", bitrate: 64, hls: true }))
  iphone.star(station(2))
  iphone.star(station(3))
  await iphone.sync()
  await computer.sync()
  assert.equal(computer.stations, "3 2 1")
  assert.deepEqual(computer.now.stations, iphone.now.stations, "адрес, логотип и остальное — те же")
  computer.unstar(station(2))
  computer.star(station(4))
  await computer.sync()
  await iphone.sync()
  assert.equal(iphone.stations, "4 3 1")
})

test("на обоих устройствах уже были свои станции: складываются, одинаковая остаётся одна", async () => {
  const { devices: [iphone, computer] } = await start()
  for (const n of [1, 2, 3]) iphone.star(station(n))
  for (const n of [2, 4]) computer.star(station(n))
  await iphone.sync()
  await computer.sync()
  await iphone.sync()
  assert.equal(computer.stations, "4 3 2 1")
  assert.equal(iphone.stations, computer.stations)
})

test("станции переставили на телефоне, а на компьютере в это время добавили и убрали", async () => {
  const { devices: [iphone, computer] } = await start()
  for (const n of [4, 3, 2, 1]) iphone.star(station(n))
  await iphone.sync()
  await computer.sync()
  iphone.now.stations.reverse()
  computer.unstar(station(3))
  computer.star(station(5))
  await computer.sync()
  await iphone.sync()
  await computer.sync()
  assert.equal(iphone.stations, "5 4 2 1")
  assert.equal(computer.stations, iphone.stations)
})

test("прежние версии приложений о станциях не знают — и не портят их", async () => {
  const { api, devices: [iphone, old] } = await start()
  iphone.star(station(1))
  iphone.now.heard = [{ text: "Кино — Кукушка", station: "Радио 1", at: 1000 }]
  iphone.now.extras = { "filter.explicit": "false" }
  await iphone.sync()
  const first = await api("sync", { have: "", changes: { favorites: { add: [song(1)] } } }, old.token)
  const second = await api("sync", { have: first.body.etag, changes: { favorites: { add: [song(2)] } } }, old.token)
  assert.deepEqual(second.body.library.stations, [station(1)])
  assert.equal(second.body.library.heard.length, 1)
  // Приложение обновили: своих станций общая медиатека ещё не видела, поэтому они добавляются, а не заменяют её
  const third = await api("sync", { have: second.body.etag, changes: { stations: { was: [], now: [station(2)] } } }, old.token)
  assert.deepEqual(third.body.library.stations.map(({ name }: { name: string }) => name), ["Радио 2", "Радио 1"])
  assert.equal((await api("sync", { have: third.body.etag, wantsAll: true, changes: {} }, old.token)).body.library.stations.length, 2)
})

test("адрес станции изменился: верен тот, что пришёл последним", async () => {
  const { devices: [iphone, computer] } = await start()
  iphone.star(station(1, { logo: "https://radio.example/1.png" }))
  await iphone.sync()
  await computer.sync()
  computer.now.stations = [station(1, { url: "https://new.example/1.mp3" })]
  await computer.sync()
  await iphone.sync()
  assert.deepEqual(iphone.now.stations, [station(1, { url: "https://new.example/1.mp3", logo: "https://radio.example/1.png" })])
})

test("«Что играло»: записи складываются, повтор и вторая такая же из той же минуты — нет", async () => {
  const { devices: [iphone, car] } = await start()
  const now = Date.now() - HOUR
  const heard = (text: string, at: number) => ({ text, station: "Радио 1", at })
  iphone.now.heard = [heard("Кино — Кукушка", now)]
  // Машина слушала ту же станцию, а час назад на ней звучала ещё одна песня — и та же «Кукушка»
  car.now.heard = [heard("Кино — Кукушка", now + 40_000), heard("Сплин — Выхода нет", now - 100_000), heard("Кино — Кукушка", now - HOUR)]
  await iphone.sync()
  await car.sync()
  await iphone.sync()
  assert.deepEqual(iphone.now.heard, [heard("Кино — Кукушка", now), heard("Сплин — Выхода нет", now - 100_000), heard("Кино — Кукушка", now - HOUR)])
  assert.deepEqual(car.now.heard, iphone.now.heard)
  // Одну запись стёрли
  iphone.now.heard.splice(1, 1)
  await iphone.sync()
  await car.sync()
  assert.equal(car.now.heard.length, 2)
  // «Очистить» и сразу новая песня
  iphone.now.heard = [heard("Земфира — Искала", now + HOUR)]
  await iphone.sync()
  await car.sync()
  assert.deepEqual(car.now.heard, iphone.now.heard)
  assert.equal(car.now.heard.length, 1)
})

test("после заставки станция снова прислала ту же песню: лишней строки не остаётся и у того, кто её записал", async () => {
  const { devices: [iphone, car] } = await start()
  const now = Date.now() - HOUR
  const heard = (text: string, at: number) => ({ text, station: "Радио 1", at })
  const right = [heard("Радио 1 — всегда с вами", now + 170_000), heard("Кино — Кукушка", now)]
  iphone.now.heard = structuredClone(right)
  await iphone.sync()
  await car.sync()
  iphone.now.heard.unshift(heard("Кино — Кукушка", now + 200_000))
  await iphone.sync()
  await car.sync()
  assert.deepEqual(car.now.heard, right)
  assert.deepEqual(iphone.now.heard, right)
})

test("мелочи: верно последнее, а новое устройство чужих настроек не меняет", async () => {
  const { devices: [iphone, car] } = await start()
  iphone.now.extras = { "order.radio.genres": '["g14","g18"]', "filter.explicit": "false" }
  await iphone.sync()
  car.now.extras = { "filter.explicit": "true", "filter.dark": "false" }
  const joined = await connectChange(car, { extras: { set: car.now.extras, isFirst: true } })
  assert.deepEqual(joined.body.library.extras, { "order.radio.genres": '["g14","g18"]', "filter.explicit": "false", "filter.dark": "false" })
  await car.sync()
  assert.equal(car.now.extras["filter.explicit"], "true", "а дальше решает тот, кто менял последним")
  delete car.now.extras["order.radio.genres"]
  await car.sync()
  await iphone.sync()
  assert.deepEqual(iphone.now.extras, { "filter.dark": "false", "filter.explicit": "true" })
})

test("мелочей слишком много: забываются самые старые", async () => {
  const { devices: [iphone] } = await start(1)
  for (let n = 0; n < 1000; n++) iphone.now.extras[`note.${n}`] = `заметка ${n}`
  await iphone.sync()
  iphone.now.extras["note.0"] = "исправили"
  iphone.now.extras["note.1000"] = "новая"
  await iphone.sync()
  assert.equal(Object.keys(iphone.now.extras).length, 1000)
  assert.equal(iphone.now.extras["note.0"], "исправили")
  assert.equal(iphone.now.extras["note.1000"], "новая")
  assert.equal(iphone.now.extras["note.1"], undefined)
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
    stations: {
      was: [null, 5, "нет такой"],
      now: [null, {}, { id: "a", name: "Файл", url: "file:///etc/passwd" }, { id: "b", name: "Скрипт", url: "javascript:1" }, { id: "c", name: "", url: "https://c.ru/1" },
        { id: "d", name: "Есть", url: "HTTP://D.ru:8000/1", logo: "http://d.ru/1.png", code: "Россия", bitrate: "много", hls: 1, лишнее: 1 }, { id: "d", name: "Повтор", url: "https://d.ru/2" }],
    },
    heard: { add: [null, {}, { text: "  " }, { text: "Песня", station: 5, at: "вчера" }], remove: "x" },
    extras: { set: { "": "x", "1": "x", "с пробелом": "x", "../x": "x", __proto__: "x", number: 5, long: "x".repeat(4001), "order.radio": "[]" }, remove: { a: 1 } },
  })
  assert.equal(status, 200)
  assert.deepEqual(body.library.stations, [{ id: "d", name: "Есть", url: "HTTP://D.ru:8000/1" }])
  assert.deepEqual(body.library.heard.map(({ text, station }: any) => [text, station]), [["Песня", ""]])
  assert.deepEqual(body.library.extras, { "order.radio": "[]" })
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
  /** Порядок важен только у станций и песен плейлиста, у остального он один на всех */
  const shared = ({ songs: _, ...local }: Device["now"]) => local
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
      const act = pick(16)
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
      else if (act === 9) device.star(station(pick(12)))
      else if (act === 10) device.unstar(station(pick(12)))
      else if (act === 11) device.now.stations.sort(() => random() - 0.5)
      else if (act === 12) device.now.extras[`order.${pick(3)}`] = `${step}`
      else if (act === 13) delete device.now.extras[`order.${pick(3)}`]
      else await device.sync(random() < 0.3 ? () => device.like(song(pick(12)), (time += 10)) : undefined)
    }
    for (let round = 0; round < 2; round++) for (const device of devices) await device.sync()
    const { favorites, dislikes, playlists, stations } = devices[0].now
    for (const device of devices) assert.deepEqual(shared(device.now), shared(devices[0].now), `вариант ${seed}`)
    assert.equal(new Set(stations.map(({ id }) => id)).size, stations.length, "станции не двоятся")
    const hearts = favorites.map(key)
    assert.equal(new Set(hearts).size, hearts.length, "повторов нет")
    assert.ok(!dislikes.some((mark) => hearts.includes(key(mark))), "у песни не бывает и ♥, и 👎")
    for (const { id, name, songs } of playlists) {
      assert.ok(names.get(id)?.includes(name), `«${name}» — такого имени плейлисту не давали`)
      assert.equal(new Set(songs.map(key)).size, songs.length)
    }
  }
})

test("прослушанное записано слово в слово — приходит только новая метка", async () => {
  const { devices: [iphone, car] } = await start()
  const now = Date.now()
  const play = (at: number) => ({ history: { add: [{ ...song(1), count: 1, at }] } })
  let { etag } = (await connectChange(iphone, { favorites: { add: [{ ...song(9), at: now - HOUR }] } })).body
  for (const changes of [play(now - 9000), play(now - 5000), { heard: { add: [{ text: "Кино — Кукушка", station: "Наше", at: now - 4000 }] } }, { songs: { add: [song(2)] } }]) {
    const { body } = await connectChange(iphone, changes, etag)
    assert.equal(body.library, undefined, JSON.stringify(changes))
    assert.notEqual(body.etag, etag)
    etag = body.etag
  }
  const { library } = (await connectChange(car, {})).body
  assert.deepEqual(library.history.map(({ title, count, at }: Song) => [title, count, at]), [["Песня 1", 2, now - 5000]])
  assert.equal(library.heard.length, 1)
})

test("«Что играло» заполнено: новая песня вытесняет самую старую — тоже хватает метки", async () => {
  const { devices: [iphone, car] } = await start()
  const now = Date.now()
  const air = Array.from({ length: 300 }, (_, n) => ({ text: `Эфир ${n}`, station: "Наше", at: now - HOUR - n * 60_000 }))
  const { etag } = (await connectChange(iphone, { heard: { add: air } })).body
  const { body } = await connectChange(iphone, { heard: { add: [{ text: "Новая", station: "Наше", at: now - 1000 }], remove: [air[299]] } }, etag)
  assert.equal(body.library, undefined)
  const { heard } = (await connectChange(car, {})).body.library
  assert.deepEqual([heard.length, heard[0].text, heard.at(-1).text], [300, "Новая", "Эфир 298"])
})

test("что-то легло не так, как на устройстве, — приходит вся медиатека", async () => {
  const { devices: [iphone] } = await start()
  const now = Date.now()
  const radio = { text: "Кино — Кукушка", station: "Наше", at: now - 9000 }
  const named = { title: "Песня 4", artist: "Кино", at: now - HOUR }
  let { etag } = (await connectChange(iphone, { history: { add: [{ ...song(1), at: now - HOUR }, named] }, heard: { add: [radio] } })).body
  const check = async (what: string, changes: object, { have = etag, clock = now, more = {} } = {}) => {
    const { body } = await iphone.api("sync", { have, now: clock, changes, ...more }, iphone.token)
    assert.ok(body.library, what)
    etag = body.etag
  }
  const play = (more: Partial<Song> = {}) => ({ history: { add: [{ ...song(1), count: 1, at: Date.now() - 100, ...more }] } })
  await check("та же песня другим роликом слилась со старой строкой", play({ video: "drugoivideo" }))
  await check("песня из строки без ролика пришла уже с роликом: на iPhone это две строки", { history: { add: [{ ...song(4), count: 1, at: Date.now() - 100 }] } })
  await check("свой файл без номера", { history: { add: [{ title: "Запись", artist: "Я", file: true, at: Date.now() - 100 }] } })
  await check("повтор в эфире не записан", { heard: { add: [{ ...radio, at: now - 1000 }] } })
  await check("из эфира убрали строку, которой здесь в таком виде нет", { heard: { remove: [{ ...radio, at: radio.at + 1000 }] } })
  await check("часы отстают: время поправлено", play(), { clock: now - HOUR })
  await check("время из будущего подрезано", play({ at: now + 60_000 }))
  await check("вместе с прослушанным поставили ♥", { ...play(), favorites: { add: [{ ...song(1), at: now }] } })
  await check("историю очистили", { clearsHistory: true, ...play() })
  await check("пока не слушали, общее поменялось", play(), { have: "старая метка" })
  await check("просят всё целиком", play(), { more: { wantsAll: true } })
})

test("случайные прослушивания: после каждой сверки у устройства то же, что на сервере", async () => {
  const pool: Song[] = [
    ...[1, 2, 3, 4, 5, 6].map((n) => song(n)),
    song(1, { video: "drugoivideo" }),
    { apple: "123", title: "Песня 2", artist: "Кино" },
    { title: "Песня 4", artist: "Кино" },
    song(5, { album: "Звезда по имени Солнце", seconds: 200 }),
    song(7, { artist: "" }),
  ]
  let short = 0
  for (let seed = 1; seed <= 6; seed++) {
    const random = generator(seed)
    const pick = <T,>(list: T[]) => list[Math.floor(random() * list.length)]!
    const { devices } = await start()
    let now = Date.now() - 2 * HOUR
    // Первый узнаёт песню по номеру, как iPhone, второй — ещё и по названию, как Android. У второго часы чуть спешат
    const listeners = devices.map((device, index) => listener(device, index === 1, index === 1 ? (seed % 3) * 30_000 : 0))
    let one = listeners[0]!
    for (let step = 0; step < 90; step++) {
      // Меньше двух часов на всё: прослушанное не уходит в будущее
      now += Math.floor(random() * 60_000)
      // Слушают по большей части на одном устройстве, иногда берут другое
      if (random() < 0.2) one = pick(listeners)
      const action = random()
      if (action < 0.35) one.play(pick(pool), now)
      // Изредка та же песня звучит снова: такой повтор сервер не записывает
      else if (action < 0.5) one.hear(random() < 0.2 ? "Кукушка" : `Эфир ${seed}-${step}`, "Наше", now)
      else {
        if (await one.sync()) short++
        const { library } = (await connectChange(devices[0], {})).body
        assert.deepEqual(one.seen(), { history: ordered(library.history), heard: ordered(library.heard) }, `seed ${seed}, шаг ${step}`)
      }
    }
  }
  assert.ok(short > 30, `коротких ответов на прослушанное всего ${short} — проверка ничего не проверяет`)
})

const ordered = <T extends object>(list: T[]) => [...list].sort((a, b) => JSON.stringify(Object.entries(a).sort()).localeCompare(JSON.stringify(Object.entries(b).sort())))

/** История и «что играло», как их ведут приложения */
function listener(device: Device, byName: boolean, ahead: number) {
  let history: Song[] = []
  let heard: Heard[] = []
  let was = { history, heard }
  let have = ""
  const isSame = (first: Song, second: Song) => key(first) === key(second) || (byName && identity(first) !== null && identity(first) === identity(second))
  const diff = () => {
    const renamed = was.history.filter((old) => !history.some((song) => key(song) === key(old)))
    const add = history.flatMap((song) => {
      const before = [...was.history.filter((old) => key(old) === key(song)), ...(byName ? renamed.filter((old) => isSame(old, song)) : [])]
      const more = song.count! - before.reduce((sum, old) => sum + old.count!, 0)
      return more > 0 && !before.some((old) => old.at === song.at) ? [{ ...song, count: more }] : []
    })
    const isIn = (list: Heard[], song: Heard) => list.some((other) => other.at === song.at && other.text === song.text)
    const fresh = heard.filter((song) => !isIn(was.heard, song))
    const gone = was.heard.filter((song) => !isIn(heard, song))
    return { ...(add.length ? { history: { add } } : {}), ...(fresh.length + gone.length ? { heard: { add: fresh, remove: gone } } : {}) }
  }
  return {
    play(song: Song, now: number) {
      const same = history.filter((other) => isSame(other, song))
      const count = same.reduce((sum, other) => sum + other.count!, 1)
      history = [{ ...song, at: now + ahead, count }, ...history.filter((other) => !same.includes(other))]
    },
    hear(text: string, station: string, now: number) {
      heard = [{ text, station, at: now + ahead }, ...heard].slice(0, 4)
    },
    /** true — на прослушанное сервер ответил одной меткой */
    async sync(): Promise<boolean> {
      const sent = structuredClone({ history, heard })
      const changes = diff()
      const { body } = await device.api("sync", { have, now: Date.now() + ahead, changes }, device.token)
      if (body.library) ({ history, heard } = body.library)
      else ({ history, heard } = sent)
      was = structuredClone({ history, heard })
      have = body.etag
      return !body.library && Object.keys(changes).length > 0
    },
    seen: () => ({ history: ordered(history), heard: ordered(heard) }),
  }
}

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
