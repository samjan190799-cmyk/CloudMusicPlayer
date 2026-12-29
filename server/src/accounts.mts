import { Buffer } from "node:buffer"
import { createHash, randomBytes, randomInt, scrypt, timingSafeEqual } from "node:crypto"
import { forgetDevices } from "./library.mts"
import { Refusal } from "./refusal.mts"
import { pause, update, type Store } from "./store.mts"

export type DeviceKind = "iphone" | "ipad" | "phone" | "tablet" | "car" | "computer"

export interface Device {
  id: string
  name: string
  kind: DeviceKind
  /** Одно и то же устройство после переустановки: прежняя запись о нём заменяется */
  key: string
  /** Хэш ключа, с которым ходит устройство: по нему самому войти нельзя */
  token: string
  at: number
  seen: number
}

interface Password {
  salt: string
  hash: string
  cost: [number, number, number]
}

/** Способов войти два, и у аккаунта есть хотя бы один: логин с паролем или «Вход с Apple» */
export interface Account {
  id: string
  /** Как его написал человек */
  login?: string
  password?: Password
  /** Отпечаток номера, под которым человека знает Apple */
  apple?: string
  at: number
  devices: Device[]
  /** Неверные пароли подряд */
  misses?: { count: number; at: number }
}

/** Кто пришёл с запросом */
export interface Visitor {
  account: Account
  device: Device
}

/** Ответ на вход. Ключ видит только само устройство: у нас лежит его хэш */
export interface Session {
  token: string
  /** Пустой — вошли через Apple, а логина нет */
  login: string
  device: string
}

interface Link {
  at: number
  secret: string
  device: NewDevice
  account?: string
}

type NewDevice = Pick<Device, "name" | "kind" | "key">

/** Запись «логин → аккаунт» и такая же для Apple */
interface Owner {
  account: string
}

const MINUTE = 60_000
const LINK_LIFE = 10 * MINUTE
const MAX_DEVICES = 20
const MAX_MISSES = 8
const MISS_WINDOW = 15 * MINUTE
/** Место на бесплатном сервере не бесконечное: чужие не должны занять его целиком */
const MAX_ACCOUNTS = 1000
/** Столько новых людей за сутки хватает с запасом. Больше — похоже, что аккаунты заводят нарочно. Сервер для проверок (dev.mts) предел снимает */
export const limits = { newADay: 20 }
/** 64 МБ памяти и два прохода на каждую попытку: перебирать пароли дорого */
const COST: Password["cost"] = [2 ** 16, 8, 2]

// MARK: Вход

export async function signUp(store: Store, login: unknown, password: unknown, device: unknown, now: number): Promise<Session> {
  const name = checkLogin(login)
  const secret = checkPassword(password, name)
  if (await store.get(loginKey(name))) throw taken()
  const guest = readDevice(device)
  await takePlace(store, now)
  const session = await open(store, loginKey(name), { login: name, password: await hash(secret) }, guest, now)
  // Такой же логин успели занять секунду назад
  if (!session) throw taken()
  return session
}

export async function signIn(store: Store, login: unknown, password: unknown, device: unknown, now: number): Promise<Session> {
  const name = text(login, 200)
  const secret = typeof password === "string" ? password.slice(0, 1000).normalize("NFKC") : ""
  const owner = name ? await store.get<Owner>(loginKey(name)) : null
  const entry = owner ? await store.get<Account>(accountKey(owner.value.account)) : null
  if (!entry?.value.password) {
    // Пароль всё равно считаем: по времени ответа не узнать, есть ли такой логин
    await hash(secret)
    throw wrong()
  }
  const { id, misses } = entry.value
  if (misses && misses.count >= MAX_MISSES && now - misses.at < MISS_WINDOW) {
    const minutes = Math.ceil((misses.at + MISS_WINDOW - now) / MINUTE)
    throw new Refusal(429, "wait", `Слишком много неверных паролей. Попробуйте через ${minutes} мин`)
  }
  if (!(await matches(secret, entry.value.password))) {
    await update<Account>(store, accountKey(id), (account) => {
      const old = account.misses && now - account.misses.at < MISS_WINDOW ? account.misses.count : 0
      return { ...account, misses: { count: old + 1, at: now } }
    })
    throw wrong()
  }
  return enter(store, id, readDevice(device), now)
}

/**
 * «Вход с Apple». `who` — номер человека, уже проверенный. Пришёл впервые — без спроса аккаунт не заводим:
 * у человека может быть логин с другого устройства, и вышло бы два аккаунта с разными песнями
 */
export async function enterWithApple(store: Store, who: string, creates: boolean, device: unknown, now: number): Promise<Session | { isNew: true }> {
  const guest = readDevice(device)
  const owner = await store.get<Owner>(appleKey(digest(who)))
  if (owner) return enter(store, owner.value.account, guest, now)
  if (!creates) return { isNew: true }
  await takePlace(store, now)
  const session = await open(store, appleKey(digest(who)), { apple: digest(who) }, guest, now)
  // Аккаунт секунду назад создали с другого своего устройства — входим в него
  return session ?? enterWithApple(store, who, false, device, now)
}

/** Место для нового аккаунта: их не больше тысячи всего и двадцати за сутки (по Гринвичу) */
async function takePlace(store: Store, now: number): Promise<void> {
  if ((await store.keys("account/")).length >= MAX_ACCOUNTS) {
    throw new Refusal(403, "full", "Новые аккаунты сейчас не создаются. Попробуйте позже")
  }
  // Считаем до создания: одновременные запросы не проскочат
  const key = `newcomers/${new Date(now).toISOString().slice(0, 10)}`
  for (let attempt = 0; attempt < 8; attempt++) {
    const entry = await store.get<{ count: number }>(key)
    const count = entry?.value.count ?? 0
    if (count >= limits.newADay) throw new Refusal(403, "full", "Сегодня новые аккаунты уже не создаются. Попробуйте завтра")
    if (entry ? await store.replace(key, { count: count + 1 }, entry.etag) : await store.create(key, { count: 1 })) return
    await pause(attempt)
  }
  throw new Refusal(503, "busy", "Сервер занят. Попробуйте ещё раз")
}

/** Новый аккаунт. `key` — запись, по которой его найдут при следующем входе. null — её успел занять кто-то другой */
async function open(store: Store, key: string, way: Partial<Account>, device: NewDevice, now: number): Promise<Session | null> {
  const account: Account = { id: randomBytes(16).toString("base64url"), ...way, at: now, devices: [] }
  const session = addDevice(account, device, now)
  await store.create(accountKey(account.id), account)
  if (await store.create(key, { account: account.id })) return session
  await store.remove(accountKey(account.id))
  return null
}

/** Кто пришёл. Ключ устройства: «номер аккаунта.секрет» */
export async function recognize(store: Store, token: string, now: number): Promise<Visitor> {
  const [id, secret] = token.split(".")
  const entry = id && secret && /^[\w-]{22}$/.test(id) ? await store.get<Account>(accountKey(id)) : null
  const device = entry?.value.devices.find((device) => isSame(device.token, digest(secret!)))
  if (!entry || !device) throw new Refusal(401, "signed_out", "Это устройство отключено от аккаунта. Войдите снова")
  // «Был в сети» — с точностью до четверти часа: незачем записывать каждый запрос
  if (now - device.seen > 15 * MINUTE) {
    device.seen = now
    await store.replace(accountKey(id!), entry.value, entry.etag)
  }
  return { account: entry.value, device }
}

// MARK: Устройства

export async function removeDevice(store: Store, visitor: Visitor, id: string): Promise<void> {
  await update<Account>(store, accountKey(visitor.account.id), (account) => {
    const devices = account.devices.filter((device) => device.id !== id)
    return devices.length === account.devices.length ? null : { ...account, devices }
  })
  await forgetDevices(store, visitor.account.id, [id])
}

export async function renameDevice(store: Store, visitor: Visitor, id: unknown, name: unknown): Promise<void> {
  const next = text(name, 60)
  if (!next) throw new Refusal(400, "bad_name", "Напишите название устройства")
  await update<Account>(store, accountKey(visitor.account.id), (account) => ({
    ...account,
    devices: account.devices.map((device) => (device.id === id ? { ...device, name: next } : device)),
  }))
}

/** Чей аккаунт, как в него входят и что показать в списке устройств */
export function describe(visitor: Visitor) {
  return {
    login: visitor.account.login ?? "",
    hasApple: visitor.account.apple !== undefined,
    devices: [...visitor.account.devices]
      .sort((a, b) => b.seen - a.seen)
      .map(({ id, name, kind, seen }) => ({ id, name, kind, seen, ...(id === visitor.device.id ? { isThis: true } : {}) })),
  }
}

// MARK: Чем входить

/**
 * Старый пароль не спрашиваем: почты у аккаунта нет, и устройство, где уже вошли, — единственный способ его вернуть.
 * У вошедших через Apple нет и логина: его задают вместе с паролем, чтобы войти там, где iPhone нет под рукой
 */
export async function setPassword(store: Store, visitor: Visitor, password: unknown, login: unknown): Promise<void> {
  const { id, login: known } = visitor.account
  const name = known ?? checkLogin(login)
  const next = await hash(checkPassword(password, name))
  if (known === undefined) await claim(store, loginKey(name), id, "Такой логин уже занят. Придумайте другой")
  const saved = await update<Account>(store, accountKey(id), ({ misses: _, ...account }) =>
    account.login === undefined || account.login === name ? { ...account, login: name, password: next } : null,
  )
  if (saved?.login === name) return
  await store.remove(loginKey(name))
  throw new Refusal(409, "taken", "Логин только что задали на другом вашем устройстве")
}

/** Вошли по логину — в следующий раз хватит «Входа с Apple» */
export async function addApple(store: Store, visitor: Visitor, who: string): Promise<void> {
  const { id } = visitor.account
  const apple = digest(who)
  await claim(store, appleKey(apple), id, "Этот аккаунт Apple уже открывает другой аккаунт CloudPlayer. "
    + "Выйдите отсюда, войдите через Apple и удалите тот аккаунт: песни останутся на iPhone. Потом вернитесь сюда и подключите Apple ещё раз")
  let old: string | undefined
  await update<Account>(store, accountKey(id), (account) => {
    old = account.apple
    return { ...account, apple }
  })
  if (old !== undefined && old !== apple) await store.remove(appleKey(old))
}

/** Записать, что этот логин или человек у Apple — наш. Уже записано за нами — тоже хорошо: ответ мог не дойти */
async function claim(store: Store, key: string, account: string, problem: string): Promise<void> {
  if (await store.create(key, { account })) return
  if ((await store.get<Owner>(key))?.value.account !== account) throw new Refusal(409, "taken", problem)
}

/** Аккаунт — последним: если связь оборвётся, удаление можно повторить с тем же ключом */
export async function deleteAccount(store: Store, visitor: Visitor): Promise<void> {
  const { id, login, apple } = visitor.account
  for (const key of await store.keys(`backup/${id}/`)) await store.remove(key)
  await store.remove(`library/${id}`)
  if (login !== undefined) await store.remove(loginKey(login))
  if (apple !== undefined) await store.remove(appleKey(apple))
  await store.remove(accountKey(id))
}

// MARK: Подключение по коду

/** Новое устройство (машина) просит код. Секрет остаётся у него: без него по коду войти нельзя */
export async function startLink(store: Store, device: unknown, now: number) {
  await removeOldLinks(store, now)
  const secret = randomBytes(32).toString("base64url")
  const link: Link = { at: now, secret: digest(secret), device: readDevice(device) }
  for (let attempt = 0; attempt < 10; attempt++) {
    const code = String(randomInt(100_000_000)).padStart(8, "0")
    if (await store.create(linkKey(code), link)) return { code, secret, seconds: LINK_LIFE / 1000 }
  }
  throw new Refusal(503, "busy", "Не получилось выдать код. Попробуйте ещё раз")
}

/** Что подключаем: телефон показывает название устройства, прежде чем пустить его к песням */
export async function lookLink(store: Store, code: unknown, now: number) {
  const { value } = await findLink(store, code, now)
  return { device: { name: value.device.name, kind: value.device.kind } }
}

export async function confirmLink(store: Store, visitor: Visitor, code: unknown, now: number): Promise<void> {
  const { key, value, etag } = await findLink(store, code, now)
  if (value.account === visitor.account.id) return
  if (value.account || !(await store.replace(key, { ...value, account: visitor.account.id }, etag))) throw gone()
}

/**
 * Новое устройство спрашивает, пустили ли его. Код после входа не удаляем: в машине связь рвётся,
 * и если ответ не дошёл, устройство спросит ещё раз — а код всё равно живёт десять минут
 */
export async function claimLink(store: Store, code: unknown, secret: unknown, now: number) {
  const { value } = await findLink(store, code, now)
  if (typeof secret !== "string" || !isSame(value.secret, digest(secret))) throw gone()
  if (!value.account) return { isReady: false }
  return { isReady: true, ...(await enter(store, value.account, value.device, now)) }
}

async function findLink(store: Store, code: unknown, now: number) {
  const digits = typeof code === "string" ? code.replace(/\D/g, "") : ""
  const key = linkKey(digits)
  const entry = digits.length === 8 ? await store.get<Link>(key) : null
  if (!entry || now - entry.value.at > LINK_LIFE) throw gone()
  return { key, ...entry }
}

/** Просроченные коды убирает тот, кто просит новый */
async function removeOldLinks(store: Store, now: number): Promise<void> {
  for (const key of (await store.keys("link/")).slice(0, 10)) {
    const entry = await store.get<Link>(key)
    if (entry && now - entry.value.at > LINK_LIFE) await store.remove(key)
  }
}

// MARK: Мелочи

async function enter(store: Store, id: string, device: NewDevice, now: number): Promise<Session> {
  let session: Session | undefined
  let replaced: string[] = []
  const account = await update<Account>(store, accountKey(id), ({ misses: _, ...account }) => {
    const before = account.devices
    const next = { ...account, devices: [...before] }
    session = addDevice(next, device, now)
    replaced = before.filter((old) => !next.devices.some(({ id }) => id === old.id)).map(({ id }) => id)
    return next
  })
  if (!account || !session) throw wrong()
  await forgetDevices(store, id, replaced)
  return session
}

function addDevice(account: Account, device: NewDevice, now: number): Session {
  const secret = randomBytes(32).toString("base64url")
  const id = randomBytes(9).toString("base64url")
  account.devices = account.devices
    .filter(({ key }) => key !== device.key)
    .sort((a, b) => b.seen - a.seen)
    .slice(0, MAX_DEVICES - 1)
  account.devices.push({ id, ...device, token: digest(secret), at: now, seen: now })
  return { token: `${account.id}.${secret}`, login: account.login ?? "", device: id }
}

function readDevice(source: unknown): NewDevice {
  const { name, kind, key } = (source && typeof source === "object" ? source : {}) as Record<string, unknown>
  const kinds: DeviceKind[] = ["iphone", "ipad", "phone", "tablet", "car", "computer"]
  return {
    name: text(name, 60) || "Устройство",
    kind: kinds.find((known) => known === kind) ?? "phone",
    key: digest(text(key, 200) || randomBytes(16).toString("hex")),
  }
}

function checkLogin(source: unknown): string {
  const login = text(source, 200)
  if (login.length < 3) throw new Refusal(400, "bad_login", "Логин — не короче 3 символов: почта, телефон или любое имя")
  if (login.length > 100) throw new Refusal(400, "bad_login", "Логин слишком длинный")
  return login
}

/** Правила простые: длина и ни одного пароля из тех, что подбирают первыми */
function checkPassword(source: unknown, login: string): string {
  const password = typeof source === "string" ? source.normalize("NFKC") : ""
  if (password.length < 8) throw new Refusal(400, "bad_password", "Пароль — не короче 8 символов")
  if (password.length > 200) throw new Refusal(400, "bad_password", "Пароль слишком длинный")
  const plain = password.toLowerCase()
  const isRow = [...plain].every((char, index) => index === 0 || Math.abs(char.codePointAt(0)! - plain.codePointAt(index - 1)!) <= 1)
  if (isRow || EASY.has(plain) || simple(plain) === simple(login)) {
    throw new Refusal(400, "bad_password", "Такой пароль подберут первым. Придумайте другой")
  }
  return password
}

const EASY = new Set([
  "password", "passw0rd", "password1", "qwerty12", "qwerty123", "qwertyui", "qwertyuiop", "1q2w3e4r", "1qaz2wsx",
  "йцукенгш", "пароль123", "парольпароль", "11223344", "12341234", "00000000", "iloveyou", "87654321", "123456789",
])

/** Почта и телефон пишутся по-разному: «+374 91 12-34-56» и «37491123456» — один и тот же логин */
function simple(login: string): string {
  const plain = login.normalize("NFKC").toLowerCase().replace(/\s+/g, " ").trim()
  const digits = plain.replace(/\D/g, "")
  return digits.length >= 7 && /^[+\d\s()-]+$/.test(plain) ? digits : plain
}

function text(source: unknown, limit: number): string {
  return typeof source === "string" ? source.slice(0, limit).replace(/\p{C}/gu, "").trim() : ""
}

async function hash(password: string): Promise<Password> {
  const salt = randomBytes(16)
  return { salt: salt.toString("base64url"), hash: (await stretch(password, salt, COST)).toString("base64url"), cost: COST }
}

async function matches(password: string, known: Password): Promise<boolean> {
  const next = await stretch(password, Buffer.from(known.salt, "base64url"), known.cost)
  return timingSafeEqual(next, Buffer.from(known.hash, "base64url"))
}

function stretch(password: string, salt: Buffer, [N, r, p]: Password["cost"]): Promise<Buffer> {
  return new Promise((done, fail) =>
    scrypt(password, salt, 32, { N, r, p, maxmem: 256 * N * r }, (error, key) => (error ? fail(error) : done(key))),
  )
}

function digest(value: string): string {
  return createHash("sha256").update(value).digest("base64url")
}

function isSame(first: string, second: string): boolean {
  const [a, b] = [Buffer.from(first), Buffer.from(second)]
  return a.length === b.length && timingSafeEqual(a, b)
}

const accountKey = (id: string) => `account/${id}`
const loginKey = (login: string) => `login/${digest(simple(login))}`
/** Сам номер человека у Apple не храним: чтобы узнать его в следующий раз, хватает отпечатка */
const appleKey = (apple: string) => `apple/${apple}`
const linkKey = (code: string) => `link/${code}`

const wrong = () => new Refusal(401, "wrong", "Логин или пароль не подходят")
const taken = () => new Refusal(409, "taken", "Такой логин уже занят. Если он ваш — нажмите «Войти»")
const gone = () => new Refusal(404, "gone", "Код не подошёл или устарел. Посмотрите новый на том устройстве")
