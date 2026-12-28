import { createHash, randomUUID } from "node:crypto"
import { createLocalJWKSet, exportJWK, generateKeyPair, SignJWT } from "jose"
import { appleCheck, type AppleCheck } from "../src/apple.mts"

/** Своя «Apple» для проверок и `dev.mts`: подписывает ответы так же, как настоящая, только своим ключом */
export async function fakeApple() {
  const { publicKey, privateKey } = await generateKeyPair("RS256")
  const check: AppleCheck = appleCheck(createLocalJWKSet({ keys: [{ ...(await exportJWK(publicKey)), kid: "own", alg: "RS256", use: "sig" }] }))
  /** Ответ для человека `who`. `nonce` — отпечаток строки, которую придумало приложение */
  const answer = (who: string, nonce: string, now = Date.now(), wrong: { iss?: string; aud?: string; kid?: string } = {}) =>
    new SignJWT({ nonce, nonce_supported: true })
      .setProtectedHeader({ alg: "RS256", kid: wrong.kid ?? "own" })
      .setIssuer(wrong.iss ?? "https://appleid.apple.com")
      .setAudience(wrong.aud ?? "com.samvel.cloudmusicplayer.V7J345DY58")
      .setSubject(who)
      .setIssuedAt(Math.floor(now / 1000))
      .setExpirationTime(Math.floor(now / 1000) + 600)
      .sign(privateKey)
  /** Что приложение отправит серверу */
  const proof = async (who: string, now?: number, wrong?: Parameters<typeof answer>[3]) => {
    const nonce = randomUUID()
    return { token: await answer(who, createHash("sha256").update(nonce).digest("hex"), now, wrong), nonce }
  }
  return { check, answer, proof }
}
