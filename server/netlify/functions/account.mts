import type { Config } from "@netlify/functions"
import { handle } from "../../src/api.mts"
import { BlobStore } from "../../src/blobs.mts"

/** Всё, где можно что-то подбирать: пароль или код. Поэтому не чаще 20 раз в минуту с одного адреса */
export default (request: Request): Promise<Response> => handle(request, new BlobStore())

export const config: Config = {
  path: [
    "/api/v1/signup", "/api/v1/signin", "/api/v1/apple", "/api/v1/apple/add", "/api/v1/password", "/api/v1/delete",
    "/api/v1/link/look", "/api/v1/link/confirm",
  ],
  method: "POST",
  rateLimit: { action: "rate_limit", aggregateBy: ["ip", "domain"], windowSize: 60, windowLimit: 20 },
}
