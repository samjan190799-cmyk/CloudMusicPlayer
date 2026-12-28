import type { Config } from "@netlify/functions"
import { handle } from "../../src/api.mts"
import { BlobStore } from "../../src/blobs.mts"

/** Синхронизация и ожидание кода в машине: устройство спрашивает раз в три секунды, а телефон и машина часто за одним адресом */
export default (request: Request): Promise<Response> => handle(request, new BlobStore())

export const config: Config = {
  path: [
    "/api/v1/sync", "/api/v1/me", "/api/v1/signout", "/api/v1/device/remove", "/api/v1/device/rename",
    "/api/v1/link/start", "/api/v1/link/claim",
  ],
  method: "POST",
  rateLimit: { action: "rate_limit", aggregateBy: ["ip", "domain"], windowSize: 60, windowLimit: 120 },
}
