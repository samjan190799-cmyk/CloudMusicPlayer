import { createHash } from "node:crypto"

export interface Entry<T> {
  value: T
  etag: string
}

/**
 * Хранилище «ключ → JSON». Пишем только поверх того, что прочитали: если запись за это время изменил кто-то другой,
 * ответ — null, и всё повторяется с новыми данными. Так два устройства не затирают друг друга
 */
export interface Store {
  get<T>(key: string): Promise<Entry<T> | null>
  /** Только метка: по ней видно, что запись изменилась, а саму её качать не нужно. null — записи нет */
  tag(key: string): Promise<string | null>
  /** Новая запись. null — такая уже есть */
  create(key: string, value: unknown): Promise<string | null>
  /** Замена. null — запись уже другая или её нет */
  replace(key: string, value: unknown, etag: string): Promise<string | null>
  remove(key: string): Promise<void>
  keys(prefix: string): Promise<string[]>
}

/** Прочитать, изменить и записать. `change` возвращает новое значение или null — менять нечего */
export async function update<T>(store: Store, key: string, change: (value: T) => T | null): Promise<T | null> {
  for (let attempt = 0; attempt < 8; attempt++) {
    const entry = await store.get<T>(key)
    if (!entry) return null
    const next = change(entry.value)
    if (next === null) return entry.value
    if (await store.replace(key, next, entry.etag)) return next
    await pause(attempt)
  }
  throw new Error(`Не удалось записать ${key.split("/")[0]}: запись всё время меняется`)
}

/** Кто-то записал раньше — ждём чуть-чуть, каждый своё время */
export function pause(attempt: number): Promise<void> {
  return new Promise((done) => setTimeout(done, 20 * (attempt + 1) * (0.5 + Math.random())))
}

/** Для проверок и запуска на своём компьютере */
export class MemoryStore implements Store {
  protected readonly entries = new Map<string, string>()

  async get<T>(key: string): Promise<Entry<T> | null> {
    const text = this.entries.get(key)
    return text === undefined ? null : { value: JSON.parse(text) as T, etag: tag(text) }
  }

  async tag(key: string): Promise<string | null> {
    const text = this.entries.get(key)
    return text === undefined ? null : tag(text)
  }

  async create(key: string, value: unknown): Promise<string | null> {
    if (this.entries.has(key)) return null
    return this.write(key, value)
  }

  async replace(key: string, value: unknown, etag: string): Promise<string | null> {
    const text = this.entries.get(key)
    if (text === undefined || tag(text) !== etag) return null
    return this.write(key, value)
  }

  async remove(key: string): Promise<void> {
    this.entries.delete(key)
  }

  async keys(prefix: string): Promise<string[]> {
    return [...this.entries.keys()].filter((key) => key.startsWith(prefix))
  }

  private write(key: string, value: unknown): string {
    const text = JSON.stringify(value)
    this.entries.set(key, text)
    return tag(text)
  }
}

/** Как у Netlify: метка — хэш содержимого */
function tag(text: string): string {
  return `"${createHash("md5").update(text).digest("hex")}"`
}
