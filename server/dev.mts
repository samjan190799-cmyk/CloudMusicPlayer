import { createServer } from "node:http"
import { readFile } from "node:fs/promises"
import { limits } from "./src/accounts.mts"
import { handle, PREFIX } from "./src/api.mts"
import { MemoryStore } from "./src/store.mts"
import { fakeApple } from "./test/apple.mts"

/**
 * Сервер на своём компьютере, без Netlify: `node dev.mts 8787`. Всё хранится в памяти и пропадает при остановке.
 * С ним проверяются приложения. «Apple» здесь своя: настоящий «Вход с Apple» этот сервер не примет
 */
const store = new MemoryStore()
// Проверки приложений заводят аккаунты десятками
limits.newADay = Infinity
const apple = await fakeApple()
const pages: Record<string, [string, string]> = {
  "/": ["index.html", "text/html"],
  "/connect": ["connect/index.html", "text/html"],
  "/style.css": ["style.css", "text/css"],
}

const server = createServer(async (incoming, outgoing) => {
  const url = new URL(incoming.url ?? "/", "http://localhost")
  // Проверка: сервер потерял медиатеки, а аккаунты остались
  if (url.pathname === "/dev/lose") for (const key of await store.keys("library/")) await store.remove(key)
  // Проверка: ответ, который на телефоне даёт Apple
  if (url.pathname === "/dev/apple") {
    outgoing.end(await apple.answer(url.searchParams.get("who") ?? "", url.searchParams.get("nonce") ?? ""))
    return
  }
  if (!url.pathname.startsWith(PREFIX)) {
    const page = pages[url.pathname]
    outgoing.writeHead(page ? 200 : 404, { "content-type": `${page?.[1] ?? "text/plain"}; charset=utf-8` })
    outgoing.end(page ? await readFile(new URL(`public/${page[0]}`, import.meta.url)) : "")
    return
  }
  const chunks: Buffer[] = []
  for await (const chunk of incoming) chunks.push(chunk as Buffer)
  const headers = Object.entries(incoming.headers).flatMap(([name, value]) => (typeof value === "string" ? [[name, value] as [string, string]] : []))
  const body = incoming.method === "GET" || incoming.method === "HEAD" ? null : new Uint8Array(Buffer.concat(chunks))
  const response = await handle(new Request(url, { method: incoming.method ?? "GET", headers, body }), store, Date.now(), apple.check)
  outgoing.writeHead(response.status, Object.fromEntries(response.headers))
  outgoing.end(Buffer.from(await response.arrayBuffer()))
  if (process.env.LOG) console.log(incoming.method, url.pathname, response.status)
})

server.listen(Number(process.argv[2] ?? 8787), "127.0.0.1", () => {
  const address = server.address()
  console.log(`Сервер: http://127.0.0.1:${typeof address === "object" && address ? address.port : ""}`)
})
