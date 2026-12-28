/** Отказ, который увидит человек: `code` читает приложение, `message` показывает как есть */
export class Refusal extends Error {
  readonly status: number
  readonly code: string

  constructor(status: number, code: string, message: string) {
    super(message)
    this.status = status
    this.code = code
  }
}
