import type { Heard, Library, Playlist, Song, Station } from "../src/library.mts"

export type Api = (name: string, body?: unknown, token?: string) => Promise<{ status: number; body: any }>

export const song = (n: number | string, more: Partial<Song> = {}): Song =>
  ({ video: `video${String(n).padStart(6, "0")}`, title: `Песня ${n}`, artist: "Кино", ...more })

export const station = (n: number | string, more: Partial<Station> = {}): Station =>
  ({ id: `station-${n}`, name: `Радио ${n}`, url: `http://radio.example/${n}.mp3`, ...more })

/** То, что приложение видит как свою медиатеку */
interface Local {
  favorites: Song[]
  dislikes: Song[]
  playlists: Playlist[]
  songs: Song[]
  stations: Station[]
  heard: Heard[]
  extras: Record<string, string>
}

const empty = (): Local => ({ favorites: [], dislikes: [], playlists: [], songs: [], stations: [], heard: [], extras: {} })
export const key = (song: Song) => song.video ?? song.apple ?? `${song.artist}|${song.title}`

/**
 * Приложение в миниатюре: помнит, что было после прошлой синхронизации, и отправляет разницу.
 * По этому же порядку работают iPhone и Android
 */
export class Device {
  now = empty()
  private synced = empty()
  have = ""
  token = ""
  readonly api: Api
  readonly name: string

  constructor(api: Api, name: string) {
    this.api = api
    this.name = name
  }

  /** `during` — что человек успел сделать, пока шёл запрос */
  async sync(during?: () => void): Promise<void> {
    for (let round = 0; round < 5; round++) {
      const sent = structuredClone(this.now)
      const answer = await this.api("sync", { have: this.have, now: Date.now(), changes: diff(this.synced, sent) }, this.token)
      during?.()
      during = undefined
      if (answer.status === 409 && answer.body.error === "start_over") {
        this.have = ""
        this.synced = empty()
        continue
      }
      if (answer.status !== 200) throw new Error(`${this.name}: ${answer.status} ${answer.body.message}`)
      this.synced = sent
      // Пока шёл запрос, что-то изменили: общую медиатеку не ставим, а сначала отправляем и это
      if (JSON.stringify(sent) !== JSON.stringify(this.now)) continue
      if (answer.body.library) this.install(answer.body.library)
      this.have = answer.body.etag
      return
    }
  }

  private install(library: Library): void {
    const { favorites, dislikes, playlists, stations, heard, extras } = library
    this.now = structuredClone({ favorites, dislikes, playlists, songs: this.now.songs, stations, heard, extras })
    this.synced = structuredClone(this.now)
  }

  like(song: Song, at = Date.now()): void {
    this.now.dislikes = this.now.dislikes.filter((other) => key(other) !== key(song))
    if (!this.now.favorites.some((other) => key(other) === key(song))) this.now.favorites.unshift({ ...song, at })
  }

  unlike(song: Song): void {
    this.now.favorites = this.now.favorites.filter((other) => key(other) !== key(song))
  }

  dislike(song: Song, at = Date.now()): void {
    this.unlike(song)
    this.now.dislikes = [{ ...song, at }, ...this.now.dislikes.filter((other) => key(other) !== key(song))]
  }

  /** ★ — новые станции первыми */
  star(station: Station): void {
    if (!this.now.stations.some(({ id }) => id === station.id)) this.now.stations.unshift(station)
  }

  unstar({ id }: Station): void {
    this.now.stations = this.now.stations.filter((station) => station.id !== id)
  }

  get stations(): string {
    return this.now.stations.map(({ name }) => name.replace("Радио ", "")).join(" ")
  }

  playlist(id: string): Playlist {
    return this.now.playlists.find((playlist) => playlist.id === id)!
  }

  titles(list: Song[] = this.now.favorites): string {
    return list.map(({ title }) => title.replace("Песня ", "")).join(" ")
  }
}

export function diff(was: Local, now: Local) {
  const change = (before: Song[], after: Song[]) => {
    const [old, next] = [new Set(before.map(key)), new Set(after.map(key))]
    return { add: after.filter((song) => !old.has(key(song))), remove: before.filter((song) => !next.has(key(song))) }
  }
  const old = new Map(was.playlists.map((playlist) => [playlist.id, playlist]))
  const heard = (song: Heard) => `${song.text}|${song.station}|${song.at}`
  return filled({
    ...(JSON.stringify(was.stations) === JSON.stringify(now.stations) ? {} : { stations: { was: was.stations.map(({ id }) => id), now: now.stations } }),
    heard: {
      add: now.heard.filter((song) => !was.heard.some((other) => heard(other) === heard(song))),
      remove: was.heard.filter((song) => !now.heard.some((other) => heard(other) === heard(song))),
    },
    extras: {
      set: Object.fromEntries(Object.entries(now.extras).filter(([key, value]) => was.extras[key] !== value)),
      remove: Object.keys(was.extras).filter((key) => !(key in now.extras)),
    },
    favorites: change(was.favorites, now.favorites),
    dislikes: change(was.dislikes, now.dislikes),
    songs: change(was.songs, now.songs),
    playlists: {
      add: now.playlists.filter(({ id }) => !old.has(id)),
      remove: was.playlists.filter(({ id }) => !now.playlists.some((playlist) => playlist.id === id)).map(({ id }) => ({ id })),
      edit: now.playlists.flatMap((playlist) => {
        const before = old.get(playlist.id)
        if (!before || JSON.stringify(before) === JSON.stringify(playlist)) return []
        return [{ ...playlist, name: playlist.name === before.name ? "" : playlist.name, before: before.songs }]
      }),
    },
  })
}

/** Пустые разделы приложения не отправляют */
function filled(changes: Record<string, object>): Record<string, object> {
  const isEmpty = (part: object) => Object.values(part).every((value) => Object.keys(value).length === 0)
  return Object.fromEntries(Object.entries(changes).filter(([, part]) => !isEmpty(part)))
}
