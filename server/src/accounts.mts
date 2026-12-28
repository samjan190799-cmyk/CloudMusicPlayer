import { createHash, randomBytes, randomInt, scrypt, timingSafeEqual } from "node:crypto"
import { forgetDevices } from "./library.mts"
import { Refusal } from "./refusal.mts"
import { update, type Store } from "./store.mts"

export type DeviceKind = "iphone" | "ipad" | "phone" | "tablet" | "car"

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

export interface Account {
  id: string
  /** Как его написал человек */
  login: string
  password: Password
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

const MINUTE = 60_000
const LINK_LIFE = 10 * MINUTE
const MAX_DEVICES = 20
const MAX_MISSES = 8
const MISS_WINDOW = 15 * MINUTE
/** Место на бесплатном сервере не бесконечное: чужие не должны занять его целиком */
const MAX_ACCOUNTS = 1000
/** 64 МБ памяти и два прохода на каждую попытку: перебирать пароли дорого */
const COST: Password["cost"] = [2 ** 16, 8, 2]

// MARK: Вход

export async function signUp(store: Store, login: unknown, password: unknown, device: unknown, now: number): Promise<Session> {
  const name = checkLogin(login)
  const secret = checkPassword(password, name)
  if (await store.get(loginKey(name))) throw taken()
  if ((await store.keys("account/")).length >= MAX_ACCOUNTS) {
    throw new Refusal(403, "full", "Новые аккаунты сейчас не создаются. Попробуйте позже")
  }
  const account: Account = { id: randomBytes(16).toString("base64url"), login: name, password: await hash(secret), at: now, devices: [] }
  const session = addDevice(account, readDevice(device), now)
  await store.create(accountKey(account.id), account)
  if (!(await store.create(loginKey(name), { account: account.id }))) {
    // Такой же логин успели занять секунду назад
    await store.remove(accountKey(account.id))
    throw taken()
  }
  return session
}

export async function signIn(store: Store, login: unknown, password: unknown, device: unknown, now: number): Promise<Session> {
  const name = text(login, 200)
  const secret = typeof password === "string" ? password.slice(0, 1000).normalize("NFKC") : ""
  const owner = name ? await store.get<{ account: string }>(loginKey(name)) : null
  const entry = owner ? await store.get<Account>(accountKey(owner.value.account)) : null
  if (!entry) {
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

/** Что показать в списке устройств */
export function describe(visitor: Visitor) {
  return {
    login: visitor.account.login,
    devices: [...visitor.account.devices]
      .sort((a, b) => b.seen - a.seen)
      .map(({ id, name, kind, seen }) => ({ id, name, kind, seen, ...(id === visitor.device.id ? { isThis: true } : {}) })),
  }
}

// MARK: Пароль и удаление

/** Старый пароль не спрашиваем: почты у аккаунта нет, и устройство, где уже вошли, — единственный способ его вернуть */
export async function changePassword(store: Store, visitor: Visitor, password: unknown): Promise<void> {
  const next = await hash(checkPassword(password, visitor.account.login))
  await update<Account>(store, accountKey(visitor.account.id), ({ misses: _, ...account }) => ({ ...account, password: next }))
}

/** Аккаунт — последним: если связь оборвётся, удаление можно повторить с тем же ключом */
export async function deleteAccount(store: Store, visitor: Visitor): Promise<void> {
  const { id, login } = visitor.account
  for (const key of await store.keys(`backup/${id}/`)) await store.remove(key)
  await store.remove(`library/${id}`)
  await store.remove(loginKey(login))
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
  return { token: `${account.id}.${secret}`, login: account.login, device: id }
}

function readDevice(source: unknown): NewDevice {
  const { name, kind, key } = (source && typeof source === "object" ? source : {}) as Record<string, unknown>
  const kinds: DeviceKind[] = ["iphone", "ipad", "phone", "tablet", "car"]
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
const linkKey = (code: string) => `link/${code}`

const wrong = () => new Refusal(401, "wrong", "Логин или пароль не подходят")
const taken = () => new Refusal(409, "taken", "Такой логин уже занят. Если он ваш — нажмите «Войти»")
const gone = () => new Refusal(404, "gone", "Код не подошёл или устарел. Посмотрите новый на том устройстве")
