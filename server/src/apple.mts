import { createHash } from "node:crypto"
import { createRemoteJWKSet, errors, jwtVerify, type JWTVerifyGetKey } from "jose"
import { Refusal } from "./refusal.mts"

/**
 * «Вход с Apple»: iPhone приносит подписанный Apple ответ, а мы узнаём из него только одно — чей он.
 * Номер у человека постоянный, но для каждого разработчика свой. Ни имени, ни почты приложение не просит
 */
export type AppleCheck = (token: unknown, nonce: unknown, now: number) => Promise<string>

const ISSUER = "https://appleid.apple.com"
/** Ответ, выданный другому приложению, не подходит */
const APP = "com.samvel.cloudmusicplayer.V7J345DY58"

/** Ключи Apple время от времени меняет, поэтому берём их у неё самой. Проверкам — свои */
export function appleCheck(keys: JWTVerifyGetKey = createRemoteJWKSet(new URL(`${ISSUER}/auth/keys`))): AppleCheck {
  return async (token, nonce, now) => {
    if (typeof token !== "string" || typeof nonce !== "string" || nonce.length < 16) throw denied()
    const payload = await read(token.slice(0, 5000), keys, now)
    // Приложение отдало Apple отпечаток случайной строки, а нам — её саму: с перехваченным ответом не войти
    if (!payload.sub || payload.nonce !== createHash("sha256").update(nonce).digest("hex")) throw denied()
    return payload.sub
  }
}

async function read(token: string, keys: JWTVerifyGetKey, now: number) {
  try {
    const { payload } = await jwtVerify(token, keys, {
      issuer: ISSUER,
      audience: APP,
      algorithms: ["RS256", "ES256"],
      requiredClaims: ["exp", "sub", "nonce"],
      currentDate: new Date(now),
      clockTolerance: 60,
    })
    return payload
  } catch (error) {
    // Ключи не скачались — человек ни при чём, и повторить имеет смысл. Всё остальное — ответ не подходит
    const isOffline = !(error instanceof errors.JOSEError) || error instanceof errors.JWKSTimeout || error.code === errors.JOSEError.code
    if (!isOffline) throw denied()
    console.error("Ключи Apple не скачались:", error instanceof Error ? error.message : "")
    throw new Refusal(503, "busy", "Apple сейчас не отвечает. Попробуйте ещё раз")
  }
}

const denied = () => new Refusal(401, "wrong_apple", "Apple не подтвердила вход. Попробуйте ещё раз")
