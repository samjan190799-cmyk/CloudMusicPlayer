import type { Config } from "@netlify/edge-functions"
import { handle } from "../../src/api.mts"
import { BlobStore } from "../../src/blobs.mts"

/**
 * «Есть новое?» Ответ держится до 25 секунд, поэтому функция пограничная: у обычной платится каждая секунда ожидания,
 * а у этой — только сам запрос. Ограничения частоты здесь нет: на бесплатном тарифе их два на проект, и оба заняты
 */
export default (request: Request): Promise<Response> => handle(request, new BlobStore())

export const config: Config = { path: "/api/v1/news", method: "POST" }
