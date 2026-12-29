import { handle } from "../src/api.mts"
import type { AppleCheck } from "../src/apple.mts"
import { MemoryStore, type Store } from "../src/store.mts"
import type { Api } from "./device.mts"

/** Хранилище, в которое можно заглянуть */
export class OpenStore extends MemoryStore {
  get text(): string {
    return JSON.stringify([...this.entries])
  }

  /** Без числа новых аккаунтов за день: это не данные человека */
  get names(): string[] {
    return [...this.entries.keys()].filter((key) => !key.startsWith("newcomers/")).sort()
  }

  copy(): OpenStore {
    const copy = new OpenStore()
    for (const [key, text] of this.entries) copy.entries.set(key, text)
    return copy
  }
}

/** Запросы — такие же, как по сети, только без неё. `clock` — который час у сервера */
export function connect(store: Store, clock: () => number = Date.now, apple?: AppleCheck): Api {
  return async (name, body = {}, token = "") => {
    const response = await handle(
      new Request(`https://server/api/v1/${name}`, {
        method: "POST",
        headers: token ? { authorization: `Bearer ${token}` } : {},
        body: JSON.stringify(body),
      }),
      store,
      clock(),
      apple,
    )
    return { status: response.status, body: await response.json() }
  }
}
