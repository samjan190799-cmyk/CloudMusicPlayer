import type { Visitor } from "./accounts.mts"
import type { Store } from "./store.mts"

export interface Patience {
  /** Сколько держать ответ, если нового нет */
  hold: number
  /** Как часто смотреть на метку медиатеки */
  look: number
  /** То же, когда остальные устройства человека давно не в сети: менять медиатеку пока некому */
  lookAlone: number
}

/** Netlify ждёт ответа сорок секунд, а мобильная сеть молчащее соединение может оборвать и раньше */
const PATIENCE: Patience = { hold: 25_000, look: 2000, lookAlone: 4000 }

/** Отметка «был в сети» обновляется раз в четверть часа */
const ONLINE = 16 * 60_000

/**
 * «Есть новое?» — спрашивает приложение, пока оно на экране. Нет — ответ придерживаем и отвечаем сразу, как только
 * медиатеку изменит другое устройство. Саму медиатеку не качаем: хватает её метки
 */
export async function news(store: Store, visitor: Visitor, have: unknown, now: number, patience = PATIENCE): Promise<{ isNew: boolean }> {
  const isAlone = !visitor.account.devices.some(({ id, seen }) => id !== visitor.device.id && now - seen < ONLINE)
  const pause = isAlone ? patience.lookAlone : patience.look
  for (let waited = 0; ; waited += pause) {
    // Метки нет — в аккаунте ещё ни одной песни, и у устройства она тоже пустая
    if (((await store.tag(`library/${visitor.account.id}`)) ?? "") !== have) return { isNew: true }
    if (waited + pause > patience.hold) return { isNew: false }
    await new Promise((done) => setTimeout(done, pause))
  }
}
