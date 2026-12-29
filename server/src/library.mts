import { Buffer } from "node:buffer"
import { Refusal } from "./refusal.mts"
import { pause, update, type Store } from "./store.mts"

/** Песня общей медиатеки: без файла, но с тем, по чему её найдёт любое устройство */
export interface Song {
  /** Номер ролика YouTube со звуком */
  video?: string
  /** Номер в каталоге Apple */
  apple?: string
  title: string
  artist: string
  album?: string
  seconds?: number
  cover?: string
  explicit?: true
  /** Свой файл: сам он остаётся на устройстве, на других песня ищется по названию */
  file?: true
  /** Когда добавили, а в истории — когда слушали */
  at?: number
  /** Сколько раз слушали */
  count?: number
}

export interface Playlist {
  id: string
  name: string
  at: number
  songs: Song[]
}

/** Исполнитель или канал, на который подписаны */
export interface Artist {
  id: string
  kind: string
  title: string
  cover?: string
  at: number
}

export interface Album {
  id: string
  kind: string
  title: string
  artist: string
  cover?: string
  year?: number
  count?: number
  at: number
  /** Только у тех, которые другое устройство само не откроет */
  songs?: Song[]
}

/** Что человек рассказал ассистенту */
export interface Note {
  text: string
  artist?: string
  song?: string
  opinion?: string
  at: number
}

/** Любимая радиостанция (★). Порядок в списке — свой: станции переставляют пальцем */
export interface Station {
  /** Номер в каталоге Radio Browser, один на всех устройствах. У станций, которых там нет, — «builtin-…» */
  id: string
  name: string
  /** Адрес эфира. У многих станций он без https */
  url: string
  logo?: string
  country?: string
  code?: string
  codec?: string
  bitrate?: number
  /** Эфир не сплошным потоком, а кусками по списку */
  hls?: true
}

/** Песня, которую назвала радиостанция («Что играло») */
export interface Heard {
  text: string
  station: string
  at: number
}

export interface Library {
  format: 1
  /** Свежие — первыми */
  favorites: Song[]
  playlists: Playlist[]
  dislikes: Song[]
  follows: Artist[]
  albums: Album[]
  notes: Note[]
  history: Song[]
  /** Скачанное и свои файлы — у каждого устройства свои */
  songs: Record<string, Song[]>
  stations: Station[]
  heard: Heard[]
  /** Мелочи, настроенные под себя: порядок жанров, фильтры песен, заметки. Что они значат, знают сами приложения */
  extras: Record<string, string>
  /** За какой день уже есть копия */
  day?: string
}

interface Change<T> {
  add: T[]
  remove: T[]
}

interface SongChange extends Change<Song> {
  /** Эти песни устройство уже показывало, а теперь узнало о них больше: нашёлся ролик, номер Apple или обложка */
  fill: Song[]
}

/** Что изменилось на устройстве с прошлой синхронизации */
interface Changes {
  favorites: SongChange
  dislikes: SongChange
  songs: SongChange
  follows: Change<Artist>
  albums: Change<Album>
  notes: Change<Note>
  /** `count` — сколько раз слушали с прошлого раза */
  history: SongChange
  /** «Очистить историю» */
  clearsHistory: boolean
  /** `before` — каким плейлист видело устройство: без него не понять, песню удалили или она появилась позже */
  playlists: { add: Playlist[]; remove: { id: string }[]; edit: (Playlist & { before: Song[] })[] }
  /** Устройство нашло ролики для песен, у которых их не было */
  found: Song[]
  /** Какими станции видело устройство и какими сделало. Нет — их не трогали */
  stations?: { was: string[]; now: Station[] }
  heard: Change<Heard>
  /** `isFirst` — устройство общих настроек ещё не видело: оно их принимает, а не меняет */
  extras: { set: [string, string][]; remove: string[]; isFirst: boolean }
}

const LIMITS = {
  favorites: 10_000, dislikes: 3000, songs: 5000, follows: 1000, albums: 1000, notes: 100, history: 300, playlists: 500, tracks: 3000,
  stations: 500, heard: 300, extras: 1000,
}
/** Ответ сервера не может быть больше 6 МБ */
const MAX_BYTES = 5_000_000
const BACKUPS = 7

export const emptyLibrary = (): Library => ({
  format: 1, favorites: [], playlists: [], dislikes: [], follows: [], albums: [], notes: [], history: [], songs: {},
  stations: [], heard: [], extras: {},
})

// MARK: Синхронизация

export interface Answer {
  etag: string
  /** Нет — у устройства уже всё это есть */
  library?: Library
}

/**
 * Устройство присылает, что у него изменилось, и получает общую медиатеку целиком. Объединяет изменения сервер:
 * правила одни для iPhone и Android, и поправить их можно, не выпуская новых версий приложений.
 * В запросе: `have` — метка медиатеки, которую устройство уже видело (пусто — только вошло), `changes` — что изменилось,
 * `now` — его часы, `wantsAll` — прислать всё, даже если нового нет: у устройства пропал его список
 */
export async function sync(store: Store, account: string, device: string, request: unknown, now: number): Promise<Answer> {
  const source = record(request)
  const have = typeof source.have === "string" ? source.have : ""
  const sent = record(source.changes)
  const changes = readChanges(sent, clock(source.now, now))
  // Те же изменения со временем, какое стоит у самого устройства: с ними сверяем, что записал сервер
  const asSent = readChanges(sent, (at) => at as number)
  const key = `library/${account}`
  for (let attempt = 0; attempt < 8; attempt++) {
    const entry = await store.get<Library>(key)
    // Общей медиатеки нет, а устройство её помнит. Пустой ответ стёр бы песни на телефоне — просим прислать всё заново
    if (!entry && have) throw new Refusal(409, "start_over", "Медиатека на сервере начата заново")
    const library = { ...emptyLibrary(), ...entry?.value }
    const next = apply(library, changes, device, !have)
    const text = JSON.stringify(next)
    // У устройства было всё, что лежит здесь, и после записи присланного у него то же самое — хватит новой метки
    const isEnough = entry?.etag === have && source.wantsAll !== true && isWordForWord(sent, asSent, library, next)
    if (text === JSON.stringify(library)) {
      return isEnough ? { etag: have } : { etag: entry?.etag ?? "", library: without(library, device) }
    }
    if (Buffer.byteLength(text) > MAX_BYTES) throw new Refusal(413, "too_big", "Медиатека слишком большая для сервера")
    if (entry) next.day = await backUp(store, account, entry.value, now)
    const etag = entry ? await store.replace(key, next, entry.etag) : await store.create(key, next)
    if (etag) return isEnough ? { etag } : { etag, library: without(next, device) }
    await pause(attempt)
  }
  throw new Refusal(503, "busy", "Сервер занят. Попробуйте ещё раз")
}

/** Что копится само, пока человек слушает и скачивает */
const LOG = new Set(["history", "heard", "songs"])

/**
 * Прислали только прослушанное, «что играло» и свой список скачанного, и всё записано слово в слово: у устройства уже ровно то,
 * что теперь на сервере. Слать всю медиатеку после каждой песни незачем — это десятки килобайт.
 * Хоть что-то легло иначе (песня слилась с другой строкой, повтор на радио не записан, время поправлено) — шлём всё
 */
function isWordForWord(sent: Record<string, unknown>, { history, heard }: Changes, was: Library, now: Library): boolean {
  if (!Object.keys(sent).every((part) => LOG.has(part))) return false
  if (history.remove.length + history.fill.length > 0) return false
  // «Что играло» у приложений не длиннее нашего: самые старые строки они выбрасывают и присылают это как удаление
  if (!heard.remove.every((gone) => was.heard.some((known) => isSameRecord(known, gone)))) return false
  if (now.heard.length !== was.heard.length - heard.remove.length + heard.add.length) return false
  // Остального объединение тоже не тронуло
  const parts = Object.keys(now) as (keyof Library)[]
  if (parts.some((part) => !LOG.has(part) && JSON.stringify(now[part]) !== JSON.stringify(was[part]))) return false
  return (
    history.add.every((song) => {
      // Без номера песню различают только по подписи, а приложения сравнивают подписи не совсем как мы
      if (!song.video && !song.apple) return false
      const [before, another] = was.history.filter((known) => isSameSong(known, song))
      // Прежняя строка — под тем же номером и с той же подписью. Иначе здесь они слились, а на устройстве их может быть две
      if (another || (before && !NAMES_SONG.every((field) => before[field] === song[field]))) return false
      const expected = { ...song, count: (before ? (before.count ?? 1) : 0) + (song.count ?? 1) }
      return now.history.some((known) => isSameRecord(known, expected))
    }) && heard.add.every((song) => now.heard.some((known) => isSameRecord(known, song)))
  )
}

const NAMES_SONG = ["video", "apple", "title", "artist"] as const

/** Любым из способов, которыми узнают песню */
function isSameSong(first: Song, second: Song): boolean {
  if ((first.video && first.video === second.video) || (first.apple && first.apple === second.apple)) return true
  const name = identity(first)
  return name !== null && name === identity(second)
}

function isSameRecord(first: object, second: object): boolean {
  const entries = Object.entries(second)
  return Object.keys(first).length === entries.length && entries.every(([key, value]) => (first as Record<string, unknown>)[key] === value)
}

/** Свой список скачанного устройство и так знает */
function without({ day: _, ...library }: Library, device: string): Library {
  return { ...library, songs: Object.fromEntries(Object.entries(library.songs).filter(([other]) => other !== device)) }
}

/** Устройства больше нет в аккаунте — нет и его списка скачанного */
export async function forgetDevices(store: Store, account: string, devices: string[]): Promise<void> {
  if (devices.length === 0) return
  await update<Library>(store, `library/${account}`, (library) => {
    if (!devices.some((device) => library.songs[device])) return null
    return { ...library, songs: Object.fromEntries(Object.entries(library.songs).filter(([device]) => !devices.includes(device))) }
  })
}

/** Раз в день — копия того, что было: если что-то пойдёт не так, песни можно вернуть. Возвращает день копии */
async function backUp(store: Store, account: string, library: Library, now: number): Promise<string> {
  const day = new Date(now).toISOString().slice(0, 10)
  if (library.day === day) return day
  const prefix = `backup/${account}/`
  await store.create(prefix + day, library)
  for (const key of (await store.keys(prefix)).sort().slice(0, -BACKUPS)) await store.remove(key)
  return day
}

// MARK: Объединение

/** `isFirst` — устройство только вошло и приносит всё, что на нём было */
export function apply(library: Library, changes: Changes, device: string, isFirst: boolean): Library {
  const complete = completion(changes.found)
  const favorites = complete(changeSongs(library.favorites, changes.favorites, isFirst ? "first" : "video"))
  const dislikes = complete(changeSongs(library.dislikes, changes.dislikes, "name"))
  const [liked, disliked] = settle(favorites, dislikes)
  const songs = { ...library.songs }
  const own = changeSongs(songs[device] ?? [], changes.songs, "video")
  if (own.length) songs[device] = newest(own, LIMITS.songs)
  else delete songs[device]
  return {
    format: 1,
    favorites: newest(liked, LIMITS.favorites),
    playlists: changePlaylists(library.playlists, changes.playlists).map((playlist) => {
      const songs = complete(playlist.songs)
      return songs === playlist.songs ? playlist : { ...playlist, songs }
    }),
    dislikes: newest(disliked, LIMITS.dislikes),
    follows: newest(changeItems(library.follows, changes.follows, artistKeys), LIMITS.follows),
    albums: newest(changeItems(library.albums, changes.albums, albumKeys), LIMITS.albums),
    notes: newest(changeItems(library.notes, changes.notes, (note) => [plain(note.text)]), LIMITS.notes),
    history: complete(changeHistory(changes.clearsHistory ? [] : library.history, changes.history)),
    songs,
    stations: changeStations(library.stations, changes.stations),
    heard: changeHeard(library.heard, changes.heard),
    extras: changeExtras(library.extras, changes.extras),
    ...(library.day ? { day: library.day } : {}),
  }
}

/**
 * Как узнаём ту же песню. Номера ролика и Apple — всегда. Название с исполнителем — если у одной из двух ещё нет
 * ролика («video»), всегда («name») или когда устройство только вошло («first»): иначе песня, которую любили
 * на двух телефонах, стояла бы в избранном дважды. Два ролика одной песни, добавленные на одном устройстве, — разные
 */
type Sameness = "video" | "name" | "first"

class Songs {
  readonly list: Song[] = []
  private readonly videos = new Map<string, Song>()
  private readonly apples = new Map<string, Song>()
  private readonly names = new Map<string, Song[]>()

  constructor(list: Song[] = []) {
    for (const song of list) this.add(song)
  }

  /** Та же запись: общий номер или, пока ролик одной из двух неизвестен, название с исполнителем */
  find(song: Song): Song | undefined {
    const known = (song.video && this.videos.get(song.video)) || (song.apple && this.apples.get(song.apple))
    return known || this.named(song).find((other) => !other.video || !song.video)
  }

  /** Та же песня, пусть и другим роликом */
  named(song: Song): Song[] {
    const name = identity(song)
    return (name && this.names.get(name)) || []
  }

  findAny(song: Song): Song | undefined {
    return this.find(song) ?? this.named(song)[0]
  }

  add(song: Song): Song {
    this.list.push(song)
    this.remember(song)
    return song
  }

  /** Дополнить тем, чего о песне ещё не знали */
  fill(known: Song, song: Song): void {
    const { at: _, count: __, file: ___, ...details } = song
    for (const [key, value] of Object.entries(details)) {
      if (known[key as keyof Song] === undefined) Object.assign(known, { [key]: value })
    }
    // Нашёлся сам ролик — это уже не файл с одного телефона
    if (known.file && !song.file) delete known.file
    this.remember(known)
  }

  private remember(song: Song): void {
    if (song.video && !this.videos.has(song.video)) this.videos.set(song.video, song)
    if (song.apple && !this.apples.has(song.apple)) this.apples.set(song.apple, song)
    const name = identity(song)
    if (!name) return
    const named = this.names.get(name)
    if (!named) this.names.set(name, [song])
    else if (!named.includes(song)) named.push(song)
  }
}

function changeSongs(list: Song[], change: SongChange, sameness: Sameness): Song[] {
  if (change.add.length + change.remove.length + change.fill.length === 0) return list
  const old = new Songs(list.map((song) => ({ ...song })))
  const gone = new Set(change.remove.map((song) => old.findAny(song)))
  const songs = new Songs(old.list.filter((song) => !gone.has(song)))
  const before = new Set(songs.list)
  for (const song of change.add) {
    let known = sameness === "name" ? songs.findAny(song) : songs.find(song)
    // По названию прежняя песня узнаётся один раз: второй ролик с тем же названием — уже другая запись
    if (sameness === "first") known ??= songs.named(song).find((other) => before.has(other))
    if (known) {
      before.delete(known)
      songs.fill(known, song)
    } else {
      songs.add({ ...song })
    }
  }
  // Дополняем только то, что ещё в списке: на другом устройстве песню могли тем временем убрать.
  // Ролики для неё тоже могли найти разные — песня от этого не раздваивается
  for (const song of change.fill) {
    const known = songs.findAny(song)
    if (known) songs.fill(known, song)
  }
  return songs.list
}

/**
 * Дополняет найденными роликами песни, у которых их нет, где бы они ни стояли. Сами песни не появляются
 * и не пропадают: на iPhone песня без ролика не видна, и о её месте в списках он ничего сказать не может
 */
function completion(found: Song[]): (list: Song[]) => Song[] {
  if (found.length === 0) return (list) => list
  const known = new Songs(found)
  return (list) => {
    if (!list.some((song) => !song.video && known.findAny(song))) return list
    const songs = new Songs(list.map((song) => ({ ...song })))
    for (const song of songs.list) {
      const same = song.video ? undefined : known.findAny(song)
      if (same) songs.fill(song, same)
    }
    return songs.list
  }
}

/** У песни и ♥, и 👎 (поставили на разных устройствах) — верим тому, что поставили позже */
function settle(favorites: Song[], dislikes: Song[]): [Song[], Song[]] {
  const marks = new Songs(dislikes)
  const lost = new Set<Song>()
  const liked = favorites.filter((song) => {
    const mark = marks.findAny(song)
    if (!mark) return true
    if ((mark.at ?? 0) >= (song.at ?? 0)) return false
    lost.add(mark)
    return true
  })
  return [liked, dislikes.filter((mark) => !lost.has(mark))]
}

function changeHistory(list: Song[], change: SongChange): Song[] {
  const songs = new Songs(list.map((song) => ({ ...song })))
  for (const song of change.add) {
    const known = songs.findAny(song)
    if (!known) {
      songs.add({ ...song, count: song.count ?? 1 })
      continue
    }
    songs.fill(known, song)
    // То же самое время — значит, это уже записано: ответ в прошлый раз не дошёл до устройства
    if (known.at === song.at) continue
    known.count = (known.count ?? 1) + (song.count ?? 1)
    known.at = Math.max(known.at ?? 0, song.at ?? 0)
  }
  return newest(songs.list, LIMITS.history)
}

/** Подписки, альбомы и память ассистента: одинаковые — если совпал любой ключ */
function changeItems<T extends { at: number }>(list: T[], change: Change<T>, keys: (item: T) => string[]): T[] {
  const isSame = (first: T, second: T) => keys(first).some((key) => keys(second).includes(key))
  const result = list.filter((item) => !change.remove.some((gone) => isSame(item, gone)))
  for (const item of change.add) {
    const index = result.findIndex((known) => isSame(known, item))
    // Уже есть — только дополняем тем, чего не знали
    if (index < 0) result.push(item)
    else result[index] = { ...item, ...result[index]! }
  }
  return result
}

/** Любимые станции меняют, как плейлист: чужие добавления и удаления остаются, порядок — того, кто переставлял последним */
function changeStations(list: Station[], change: Changes["stations"]): Station[] {
  if (!change) return list
  const known = new Map(list.map((station) => [station.id, station]))
  // Адрес эфира меняется: верен тот, что у устройства, где станцию только что трогали
  for (const station of change.now) known.set(station.id, { ...known.get(station.id), ...station })
  const ids = mergeOrder(list.map(({ id }) => id), change.was, change.now.map(({ id }) => id))
  return ids.slice(0, LIMITS.stations).map((id) => known.get(id)!)
}

/**
 * Одну песню записали два устройства, которые слушали вместе, или одно, но ответ до него не дошёл и оно прислало её ещё раз.
 * За эти минуты станция ту же песню не повторит
 */
const SAME_TIME = 10 * 60_000

function changeHeard(list: Heard[], change: Change<Heard>): Heard[] {
  const isSame = (first: Heard, second: Heard) =>
    first.text === second.text && first.station === second.station && Math.abs(first.at - second.at) < SAME_TIME
  const result = list.filter((song) => !change.remove.some((gone) => isSame(song, gone)))
  for (const song of change.add) if (!result.some((known) => isSame(known, song))) result.push(song)
  return newest(result, LIMITS.heard)
}

/** Верно то, что записали последним. Свежее — в конце: не помещается — забываем самое старое */
function changeExtras(extras: Library["extras"], change: Changes["extras"]): Library["extras"] {
  const result = new Map(Object.entries(extras))
  for (const key of change.remove) result.delete(key)
  for (const [key, value] of change.set) {
    if (result.get(key) === value || (change.isFirst && result.has(key))) continue
    result.delete(key)
    result.set(key, value)
  }
  return Object.fromEntries([...result].slice(-LIMITS.extras))
}

const artistKeys = (artist: Artist) => [`${artist.kind}:${artist.id}`, `${artist.kind}/${plain(artist.title)}`]
const albumKeys = (album: Album) => [`${album.kind}:${album.id}`, `${album.kind}/${plain(album.artist)}/${plain(album.title)}`]

// MARK: Плейлисты

function changePlaylists(list: Playlist[], change: Changes["playlists"]): Playlist[] {
  const gone = new Set(change.remove.map(({ id }) => id))
  const result = list.filter(({ id }) => !gone.has(id))
  for (const playlist of change.add) {
    const known = result.findIndex(({ id }) => id === playlist.id)
    // Устройство вернулось в аккаунт со своей копией плейлиста: ничего не теряем
    if (known < 0) result.push(playlist)
    else result[known] = { ...result[known]!, songs: mergeSongs(result[known]!.songs, [], playlist.songs) }
  }
  for (const { before, ...playlist } of change.edit) {
    // Пока меняли здесь, плейлист удалили на другом устройстве — он удалён
    const known = result.findIndex(({ id }) => id === playlist.id)
    if (known < 0) continue
    const { name, songs } = result[known]!
    result[known] = {
      ...result[known]!,
      name: playlist.name || name,
      songs: mergeSongs(songs, before, playlist.songs).slice(0, LIMITS.tracks),
    }
  }
  return newest(result, LIMITS.playlists)
}

/**
 * Плейлист меняли с двух сторон. `current` — общий, `before` и `after` — каким устройство его видело и каким сделало.
 * Чужие добавления и удаления остаются, порядок — того, кто переставлял песни последним
 */
export function mergeSongs(current: Song[], before: Song[], after: Song[]): Song[] {
  // Одну и ту же песню во всех трёх списках представляет один объект
  const songs = new Songs(current.map((song) => ({ ...song })))
  const shared = songs.list.slice()
  // Звук для песни на устройстве могли найти в другом ролике — узнаём её по названию, если это место никем не занято
  const taken = new Set([...before, ...after].map((song) => songs.find(song)))
  const known = (song: Song) => songs.find(song) ?? songs.named(song).find((other) => !taken.has(other)) ?? songs.add({ ...song })
  const was = unique(before.map(known))
  const now = unique(
    after.map((song) => {
      const same = known(song)
      songs.fill(same, song)
      return same
    }),
  )
  return mergeOrder(shared, was, now)
}

/** Список меняли с двух сторон. `shared` — общий, `was` и `now` — каким его видело устройство и каким сделало */
function mergeOrder<T>(shared: T[], was: T[], now: T[]): T[] {
  const [inShared, inWas, inNow] = [new Set(shared), new Set(was), new Set(now)]
  const isMoved = !isEqual(was.filter((item) => inNow.has(item)), now.filter((item) => inWas.has(item)))
  if (isMoved) {
    const result = now.filter((item) => inShared.has(item) || !inWas.has(item))
    return insert(result, shared, (item) => !inWas.has(item) && !inNow.has(item))
  }
  const result = shared.filter((item) => inNow.has(item) || !inWas.has(item))
  return insert(result, now, (item) => !inWas.has(item) && !inShared.has(item))
}

/** Недостающее встаёт туда, где стояло: сразу после того, что было перед ним */
function insert<T>(result: T[], source: T[], isMissing: (item: T) => boolean): T[] {
  let place = 0
  for (const item of source) {
    if (isMissing(item)) result.splice(place++, 0, item)
    else if (result.includes(item)) place = result.indexOf(item) + 1
  }
  return result
}

const unique = <T,>(items: T[]) => [...new Set(items)]
const isEqual = <T,>(first: T[], second: T[]) => first.length === second.length && first.every((item, index) => item === second[index])

// MARK: Названия

/** «На дне (feat. Егор Крид)» и «На дне» — одна песня, а «(Remix)» и «(Live)» — уже другие записи */
const GUESTS = /\s*[([]\s*(?:feat|ft|featuring|with|при уч)(?!\p{L})[^)\]]*[)\]]|\s+(?:feat|ft|featuring)(?!\p{L}).*$/giu
const MORE_ARTISTS = /\s+(?:feat|ft)\.?\s|, | & | x | и | vs\.? | with /iu
const NOBODY = new Set([
  "", "неизвестныйисполнитель", "unknownartist", "unknown", "variousartists", "youtube", "youtubemusic", "радио",
  "медиатека", "загрузки", "googledrive", "яндексдиск", "устройствофайлы", "файлыios", "импорт", "telegram",
  "telegramaudio", "скачанныйфайл", "applemusic",
])

/** «исполнитель|название». Без исполнителя песню не узнать: «Track 01» бывает в каждом альбоме */
export function identity(song: Song): string | null {
  const artist = plain(song.artist.replace(" - Topic", "").split(MORE_ARTISTS)[0]!)
  const title = plain(song.title.replace(GUESTS, ""))
  return NOBODY.has(artist) || !title ? null : `${artist}|${title}`
}

/** Только буквы и цифры, строчные: «MC Hammer!» → «mchammer» */
function plain(source: string): string {
  return source.normalize("NFC").toLowerCase().replaceAll("ё", "е").replace(/[^\p{L}\p{M}\p{N}]/gu, "")
}

function newest<T extends { at?: number }>(list: T[], limit: number): T[] {
  // Одинаковое время — порядок прежний: сортировка его сохраняет
  return [...list].sort((a, b) => (b.at ?? 0) - (a.at ?? 0)).slice(0, limit)
}

// MARK: Чтение запроса

/**
 * Часы магнитолы бывают в 2015 году. Время добавления поправляем на столько, на сколько часы устройства отстают
 * от наших, и никогда не верим времени из будущего
 */
function clock(source: unknown, now: number): (at: unknown) => number {
  const shift = typeof source === "number" && Math.abs(now - source) > 2 * 60_000 ? now - source : 0
  return (at) => (typeof at === "number" && Number.isFinite(at) ? Math.min(Math.max(0, Math.round(at + shift)), now) : now)
}

type Clock = ReturnType<typeof clock>

export function readChanges(source: Record<string, unknown>, time: Clock): Changes {
  const playlists = record(source.playlists)
  return {
    favorites: songChange(source.favorites, LIMITS.favorites, time),
    dislikes: songChange(source.dislikes, LIMITS.dislikes, time),
    songs: songChange(source.songs, LIMITS.songs, time),
    follows: change(source.follows, LIMITS.follows, (item) => readArtist(item, time)),
    albums: change(source.albums, LIMITS.albums, (item) => readAlbum(item, time)),
    notes: change(source.notes, LIMITS.notes, (item) => readNote(item, time)),
    history: songChange(source.history, LIMITS.history, time),
    clearsHistory: source.clearsHistory === true,
    playlists: {
      add: list(playlists.add, LIMITS.playlists, (item) => readPlaylist(item, time)),
      remove: list(playlists.remove, LIMITS.playlists, (item) => {
        const id = string(item.id, 64).toLowerCase()
        return id ? { id } : null
      }),
      edit: list(playlists.edit, LIMITS.playlists, (item) => {
        const playlist = readPlaylist(item, time)
        // Имени нет — его не меняли
        return playlist && { ...playlist, name: string(item.name, 200), before: readSongs(item.before) }
      }),
    },
    found: readSongs(source.found).filter((song) => song.video),
    ...(source.stations ? { stations: readStations(record(source.stations)) } : {}),
    heard: change(source.heard, LIMITS.heard, (item) => readHeard(item, time)),
    extras: readExtras(record(source.extras)),
  }
}

function readStations({ was, now }: Record<string, unknown>): { was: string[]; now: Station[] } {
  const known = new Set<string>()
  return {
    was: unique(strings(was, LIMITS.stations, 100)),
    now: list(now, LIMITS.stations, readStation).filter(({ id }) => !known.has(id) && known.add(id)),
  }
}

function readStation(item: Record<string, unknown>): Station | null {
  const [id, name, url] = [string(item.id, 100), string(item.name, 200), string(item.url, 2001)]
  const code = string(item.code, 2).toUpperCase()
  // Обрезанный адрес не сыграл бы
  if (!id || !name || url.length > 2000 || !/^https?:\/\/[^\s/]/i.test(url)) return null
  return tidy<Station>({
    id,
    name,
    url,
    logo: link(item.logo),
    country: string(item.country, 100) || undefined,
    code: /^[A-Z]{2}$/.test(code) ? code : undefined,
    codec: string(item.codec, 20) || undefined,
    bitrate: number(item.bitrate, 10_000),
    hls: item.hls === true || undefined,
  })
}

function readHeard(item: Record<string, unknown>, time: Clock): Heard | null {
  const text = string(item.text, 300)
  return text ? { text, station: string(item.station, 200), at: time(item.at) } : null
}

/** О ключах приложения договариваются сами, здесь следим только за размером */
function readExtras({ set, remove, isFirst }: Record<string, unknown>): Changes["extras"] {
  const isKey = (key: string) => /^[a-z][\w.:-]{0,99}$/i.test(key)
  const isValue = (entry: [string, unknown]): entry is [string, string] => typeof entry[1] === "string" && entry[1].length <= 4000
  return {
    set: Object.entries(record(set)).slice(0, LIMITS.extras).filter(isValue).filter(([key]) => isKey(key)),
    remove: strings(remove, LIMITS.extras, 100).filter(isKey),
    isFirst: isFirst === true,
  }
}

function change<T>(source: unknown, limit: number, read: (item: Record<string, unknown>) => T | null): Change<T> {
  const { add, remove } = record(source)
  return { add: list(add, limit, read), remove: list(remove, limit, read) }
}

function songChange(source: unknown, limit: number, time: Clock): SongChange {
  const read = (item: Record<string, unknown>) => readSong(item, time)
  return { ...change(source, limit, read), fill: list(record(source).fill, limit, read) }
}

/** Песни плейлиста: порядок в нём свой, время не нужно */
function readSongs(source: unknown): Song[] {
  return list(source, LIMITS.tracks, (item) => readSong(item, null))
}

function readSong(item: Record<string, unknown>, time: Clock | null): Song | null {
  const title = string(item.title, 300)
  const video = string(item.video, 20)
  const apple = string(item.apple, 20)
  if (!title) return null
  return tidy<Song>({
    video: /^[\w-]{11}$/.test(video) ? video : undefined,
    apple: /^\d+$/.test(apple) ? apple : undefined,
    title,
    artist: string(item.artist, 200),
    album: string(item.album, 200) || undefined,
    seconds: number(item.seconds, 86_400),
    cover: link(item.cover),
    explicit: item.explicit === true || undefined,
    file: item.file === true || undefined,
    at: time ? time(item.at) : undefined,
    count: number(item.count, 100_000),
  })
}

function readPlaylist(item: Record<string, unknown>, time: Clock): Playlist | null {
  const id = string(item.id, 64).toLowerCase()
  if (!id) return null
  return { id, name: string(item.name, 200) || "Плейлист", at: time(item.at), songs: readSongs(item.songs) }
}

function readArtist(item: Record<string, unknown>, time: Clock): Artist | null {
  const [id, title] = [string(item.id, 100), string(item.title, 200)]
  if (!id || !title) return null
  return tidy<Artist>({ id, kind: string(item.kind, 20) || "artist", title, cover: link(item.cover), at: time(item.at) })
}

function readAlbum(item: Record<string, unknown>, time: Clock): Album | null {
  const [id, title] = [string(item.id, 200), string(item.title, 300)]
  if (!id || !title) return null
  const songs = readSongs(item.songs)
  return tidy<Album>({
    id,
    kind: string(item.kind, 20) || "album",
    title,
    artist: string(item.artist, 200),
    cover: link(item.cover),
    year: number(item.year, 3000),
    count: number(item.count, 100_000),
    at: time(item.at),
    songs: songs.length ? songs : undefined,
  })
}

function readNote(item: Record<string, unknown>, time: Clock): Note | null {
  const text = string(item.text, 300)
  if (!text) return null
  return tidy<Note>({
    text,
    artist: string(item.artist, 200) || undefined,
    song: string(item.song, 300) || undefined,
    opinion: item.opinion === "love" || item.opinion === "ban" ? item.opinion : undefined,
    at: time(item.at),
  })
}

function record(source: unknown): Record<string, unknown> {
  return source && typeof source === "object" && !Array.isArray(source) ? (source as Record<string, unknown>) : {}
}

function list<T>(source: unknown, limit: number, read: (item: Record<string, unknown>) => T | null): T[] {
  if (!Array.isArray(source)) return []
  return source.slice(0, limit).flatMap((item) => read(record(item)) ?? [])
}

function strings(source: unknown, limit: number, length: number): string[] {
  return Array.isArray(source) ? source.slice(0, limit).map((item) => string(item, length)).filter(Boolean) : []
}

function string(source: unknown, limit: number): string {
  return typeof source === "string" ? source.slice(0, limit).replace(/\p{Cc}/gu, " ").trim() : ""
}

function number(source: unknown, limit: number): number | undefined {
  return typeof source === "number" && source > 0 && source <= limit ? Math.round(source) : undefined
}

/** Обложки — только по https: картинку откроют все устройства человека */
function link(source: unknown): string | undefined {
  const url = string(source, 600)
  return url.startsWith("https://") ? url : undefined
}

/** Пустые поля не храним */
function tidy<T extends object>(source: { [Key in keyof T]: T[Key] | undefined }): T {
  return Object.fromEntries(Object.entries(source).filter(([, value]) => value !== undefined)) as T
}
