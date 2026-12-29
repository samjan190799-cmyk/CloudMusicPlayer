import { gzipSync } from "node:zlib"
import * as accounts from "./accounts.mts"
import { appleCheck, type AppleCheck } from "./apple.mts"
import { sync } from "./library.mts"
import { news } from "./news.mts"
import { Refusal } from "./refusal.mts"
import type { Store } from "./store.mts"

type Body = Record<string, unknown>
type Visitor = accounts.Visitor

/** Без ключа устройства: вход и подключение по коду */
const open: Record<string, (store: Store, body: Body, now: number, check: AppleCheck) => Promise<unknown>> = {
  signup: (store, { login, password, device }, now) => accounts.signUp(store, login, password, device, now),
  signin: (store, { login, password, device }, now) => accounts.signIn(store, login, password, device, now),
  apple: async (store, { token, nonce, creates, device }, now, check) =>
    accounts.enterWithApple(store, await check(token, nonce, now), creates === true, device, now),
  "link/start": (store, { device }, now) => accounts.startLink(store, device, now),
  "link/claim": (store, { code, secret }, now) => accounts.claimLink(store, code, secret, now),
}

/** Для тех, кто уже вошёл */
const closed: Record<string, (store: Store, visitor: Visitor, body: Body, now: number, check: AppleCheck) => Promise<unknown>> = {
  me: async (_, visitor) => accounts.describe(visitor),
  sync: async (store, visitor, body, now) => ({
    ...(await sync(store, visitor.account.id, visitor.device.id, body, now)),
    ...accounts.describe(visitor),
  }),
  news: (store, visitor, { have }, now) => news(store, visitor, have, now),
  signout: (store, visitor) => accounts.removeDevice(store, visitor, visitor.device.id),
  "device/remove": (store, visitor, { id }) => accounts.removeDevice(store, visitor, String(id)),
  "device/rename": (store, visitor, { id, name }) => accounts.renameDevice(store, visitor, id, name),
  password: (store, visitor, { password, login }) => accounts.setPassword(store, visitor, password, login),
  "apple/add": async (store, visitor, { token, nonce }, now, check) => accounts.addApple(store, visitor, await check(token, nonce, now)),
  delete: (store, visitor) => accounts.deleteAccount(store, visitor),
  "link/look": (store, _, { code }, now) => accounts.lookLink(store, code, now),
  "link/confirm": (store, visitor, { code }, now) => accounts.confirmLink(store, visitor, code, now),
}

export const PREFIX = "/api/v1/"
/** Первая загрузка большой медиатеки — сотни килобайт. Больше Netlify не пропустит и сам */
const MAX_BODY = 6_000_000

/** Один на все запросы: скачанные ключи Apple он помнит */
const realApple = appleCheck()

/** Все запросы приложений — POST с JSON. Ответ — тоже JSON, отказ — `{ error, message }` */
export async function handle(request: Request, store: Store, now = Date.now(), check = realApple): Promise<Response> {
  try {
    const name = new URL(request.url).pathname.replace(PREFIX, "")
    if (request.method !== "POST" || !(Object.hasOwn(open, name) || Object.hasOwn(closed, name))) {
      throw new Refusal(404, "unknown", "Такого запроса нет. Обновите приложение")
    }
    const body = await read(request)
    if (Object.hasOwn(open, name)) return reply(request, 200, await open[name]!(store, body, now, check))
    const token = request.headers.get("authorization")?.replace(/^Bearer\s+/i, "") ?? ""
    const visitor = await accounts.recognize(store, token, now)
    return reply(request, 200, await closed[name]!(store, visitor, body, now, check))
  } catch (error) {
    if (error instanceof Refusal) return reply(request, error.status, { error: error.code, message: error.message })
    // В журнал — только сама ошибка: ни логинов, ни песен там быть не должно
    console.error(error instanceof Error ? (error.stack ?? error.message) : "неизвестная ошибка")
    return reply(request, 500, { error: "broken", message: "Сервер ответил ошибкой. Попробуйте позже" })
  }
}

async function read(request: Request): Promise<Body> {
  const text = await request.text()
  if (text.length > MAX_BODY) throw new Refusal(413, "too_big", "Медиатека слишком большая для сервера")
  try {
    const body: unknown = text ? JSON.parse(text) : {}
    if (body && typeof body === "object" && !Array.isArray(body)) return body as Body
  } catch {
    // ниже
  }
  throw new Refusal(400, "bad_request", "Сервер не понял запрос. Обновите приложение")
}

function reply(request: Request, status: number, body: unknown): Response {
  const headers = new Headers({ "content-type": "application/json; charset=utf-8", "cache-control": "no-store", vary: "accept-encoding" })
  const text = JSON.stringify(body ?? {})
  // Медиатека сжимается раз в пять: меньше трафика у телефона и меньше расход бесплатного сервера
  if (text.length < 1000 || !/\bgzip\b/.test(request.headers.get("accept-encoding") ?? "")) return new Response(text, { status, headers })
  headers.set("content-encoding", "gzip")
  return new Response(new Uint8Array(gzipSync(text)), { status, headers })
}
