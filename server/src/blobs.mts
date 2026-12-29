import { getStore } from "@netlify/blobs"
import type { Entry, Store } from "./store.mts"

type Options = Exclude<Parameters<typeof getStore>[0], string>

/**
 * Хранилище Netlify Blobs. Читаем только свежее (`strong`): иначе устройство могло бы получить
 * медиатеку без песни, которую минуту назад добавило другое
 */
export class BlobStore implements Store {
  private readonly blobs: ReturnType<typeof getStore>

  constructor(name = "cloudplayer", options: Omit<Options, "name"> = {}) {
    this.blobs = getStore({ name, consistency: "strong", ...options })
  }

  async get<T>(key: string): Promise<Entry<T> | null> {
    const entry = await this.blobs.getWithMetadata(key, { type: "json", consistency: "strong" })
    if (!entry) return null
    if (!entry.etag) throw new Error("Хранилище не сообщило метку записи")
    return { value: entry.data as T, etag: entry.etag }
  }

  async tag(key: string): Promise<string | null> {
    return (await this.blobs.getMetadata(key, { consistency: "strong" }))?.etag ?? null
  }

  async create(key: string, value: unknown): Promise<string | null> {
    return this.written(await this.blobs.set(key, JSON.stringify(value), { onlyIfNew: true }))
  }

  async replace(key: string, value: unknown, etag: string): Promise<string | null> {
    try {
      return this.written(await this.blobs.set(key, JSON.stringify(value), { onlyIfMatch: etag }))
    } catch (error) {
      // Записи уже нет — Netlify отвечает на это не «не подошло», а ошибкой 404
      if ((await this.get(key)) === null) return null
      throw error
    }
  }

  async remove(key: string): Promise<void> {
    await this.blobs.delete(key)
  }

  async keys(prefix: string): Promise<string[]> {
    return (await this.blobs.list({ prefix })).blobs.map((blob) => blob.key)
  }

  private written(result: { modified: boolean; etag?: string }): string | null {
    if (!result.modified) return null
    if (!result.etag) throw new Error("Хранилище не сообщило метку новой записи")
    return result.etag
  }
}
