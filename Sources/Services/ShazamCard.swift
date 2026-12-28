import ActivityKit
import AVFoundation
import Combine
import UIKit

/// Shazam поверх других программ. Приложения на экране нет: его в фоне запустила кнопка действия, Пункт управления
/// или виджет, а всё, что происходит, показывает карточка в Dynamic Island и на экране блокировки. Без карточки iOS
/// обрывает запись — https://developer.apple.com/documentation/appintents/audiorecordingintent
@available(iOS 17.0, *)
@MainActor
final class ShazamCard {
    static let shared = ShazamCard()

    typealias Content = ShazamActivityAttributes.ContentState

    private var activity: Activity<ShazamActivityAttributes>?
    private(set) var content = Content(stage: .listening)
    private var watching: AnyCancellable?
    private var hint: Task<Void, Never>?
    private var leaving: Task<Void, Never>?
    private var swiped: Task<Void, Never>?
    /// Обновления уходят по одному: порядка одновременных iOS не обещает
    private var sending: Task<Void, Never>?
    private var work = UIBackgroundTaskIdentifier.invalid

    private init() {}

    // MARK: Слушать

    /// Слушает и показывает, что нашлось. false — iOS не дала, остаётся открыть приложение
    func recognize() async -> Bool {
        if ShazamService.shared.isListening, content.stage == .listening, activity?.activityState == .active { return true }
        let pressed = Date(), isFresh = HiddenLaunch.isFresh, story = HiddenLaunch.story
        stayAwake()
        // Карточка — раньше микрофона: иначе iOS его не даст
        guard show(Content(stage: .listening, startedAt: pressed, endsAt: pressed + ShazamService.listenSeconds)) else {
            remove()
            return false
        }
        guard await openMicrophone() else {
            if !isFresh, askAgain() { return true }
            content.stage = .trouble
            content.note = ShazamService.shared.permission == .granted ? "Нажмите, и Shazam начнёт слушать" : "Нажмите, чтобы разрешить микрофон"
            send(isNews: true)
            leave(after: 20, stayingFor: 60)
            return false
        }
        print("Shazam: слушает в фоне, микрофон включился через \(String(format: "%.1f", Date().timeIntervalSince(pressed))) с после нажатия, \(story)")
        // Пока включался микрофон, нажали «Отмена»
        guard ShazamService.shared.state != .idle else {
            remove()
            return true
        }
        // Кольцо — от настоящего начала; заодно Dynamic Island раскрывается: видно, что нажатие сработало
        content.startedAt = Date()
        content.endsAt = ShazamService.shared.listensUntil
        send(isNews: true)

        hint?.cancel()
        hint = Task {
            await Self.pause(7)
            guard !Task.isCancelled, ShazamService.shared.isListening else { return }
            update { $0.note = "Пока не узнаю. Поднесите ближе" }
        }
        watching = ShazamService.shared.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.follow($0) }
        return true
    }

    private func openMicrophone() async -> Bool {
        // Раньше iOS 18 микрофон из фона не даётся никому
        guard #available(iOS 18.0, *) else { return false }
        return await ShazamService.shared.startInBackground()
    }

    /// Этому процессу iOS микрофона не дала, а новому, скорее всего, даст (`HiddenLaunch`). Открывать приложение незачем:
    /// ролик в соседней программе замолчал бы, и узнавать стало бы нечего. Поэтому карточка просит нажать ещё раз,
    /// а приложение тем временем закрывается. false — закрыться сейчас нельзя
    private func askAgain() -> Bool {
        guard #available(iOS 18.0, *), ShazamService.shared.permission == .granted, !HiddenLaunch.isWorking else { return false }
        content = Content(stage: .again)
        send(isNews: true)
        if UIApplication.shared.isProtectedDataAvailable {
            // Законченная карточка ушла бы из Dynamic Island сразу, и просьбу никто не прочёл бы. Эта останется и без
            // приложения, пока не нажмут снова; иначе её уберёт следующий его запуск (`clearLeft`). «Мимолётную»,
            // которая исчезает сама, приложению в фоне iOS показать не даёт
            activity = nil
            enqueue { [weak self] in await self?.sleep() }
        } else {
            // На заблокированном iPhone Dynamic Island нет, а с экрана блокировки законченная карточка уйдёт сама
            end(.after(Date() + 120))
        }
        HiddenLaunch.closeForNextPress()
        return true
    }

    private func follow(_ state: ShazamService.State) {
        guard state != .listening else { return }
        watching = nil
        hint?.cancel()
        switch state {
        case .listening, .idle:
            // Отменили — здесь или на экране приложения
            remove()
        case .result(let record):
            content.stage = .found
            content.recordID = record.id
            content.title = record.title
            content.artist = record.artist
            content.isFavorite = AppleSongPlayback.shared.isFavorite(record.song)
            content.note = nil
            send(isNews: true)
            addCover(of: record)
            leave(after: 20, stayingFor: 900)
        case .notFound, .failed:
            content.stage = .notFound
            content.note = state == .notFound ? nil : "Shazam не отвечает. Проверьте интернет"
            send(isNews: true)
            // Скорее всего, нажмут снова, а новому процессу iOS даст микрофон вернее, чем этому
            leave(after: HiddenLaunch.isSpent ? 6 : 15, stayingFor: 120)
        }
    }

    /// Обложка приходит из интернета, а о самой песне лучше сказать сразу — поэтому картинка догоняет
    private func addCover(of record: ShazamRecord) {
        Task {
            guard let image = await ArtworkLoader.image(for: record.artworkKey, maxPixel: 300), content.recordID == record.id else { return }
            let isShared = image.coverData(side: 200).map { SharedStore.save(SharedCover(id: record.id, image: $0), to: .shazamCover) } ?? false
            update {
                $0.hasCover = true
                $0.cover = isShared ? nil : image.coverData(side: 64, limit: 2_200)
            }
        }
    }

    // MARK: Кнопки

    /// «Отмена». Слушать могло быть уже некому: приложение закрылось, а карточка осталась
    func cancel() {
        if ShazamService.shared.isListening {
            ShazamService.shared.cancel()
        } else {
            clear(Self.cards)
        }
    }

    /// Нажали кнопку на карточке: песня та, что на ней показана. Карточка могла пережить и конец показа, и само приложение
    func pick(_ recordID: String) -> ShazamRecord? {
        if activity == nil || content.recordID != recordID {
            guard let left = Self.cards.last(where: { $0.content.state.recordID == recordID }) else { return nil }
            activity = left
            content = left.content.state
        }
        stayAwake()
        leaving?.cancel()
        // Прошлое сообщение к этому нажатию не относится; карточку обновит сама кнопка
        content.note = nil
        // Законченную карточку не обновить, хоть она ещё и видна: вместо неё — такая же новая
        if activity?.activityState == .ended { _ = show(content) }
        // Из истории песню могли уже убрать
        return ShazamService.shared.history.first { $0.id == recordID }
            ?? ShazamRecord(id: recordID, title: content.title, artist: content.artist, artworkURLString: nil, appleMusicURLString: nil, foundAt: Date())
    }

    /// Карточку ещё можно обновить
    var isAlive: Bool { activity.map(Self.isAlive) ?? false }

    private nonisolated static func isAlive(_ card: Activity<ShazamActivityAttributes>) -> Bool {
        card.activityState == .active || card.activityState == .stale
    }

    /// Карточка на экране, или последнее её обновление ещё не ушло
    var isBusy: Bool { isAlive || work != .invalid }

    func update(_ change: (inout Content) -> Void) {
        var changed = content
        change(&changed)
        guard changed != content else { return }
        content = changed
        send()
    }

    /// Кнопка своё сделала: карточка побудет ещё немного
    func linger() {
        leave(after: 12, stayingFor: 900)
    }

    /// Дальше её дело продолжает плеер или само приложение
    func remove() {
        leaving?.cancel()
        end(.immediate)
    }

    /// Приложение вышло на экран. true — слушает карточка, а поверх приложения её не видно
    func appOpened() -> Bool {
        guard !ShazamService.shared.isListening else { return activity != nil && content.stage == .listening }
        ShazamService.shared.releaseSound()
        // Звала открыть приложение — его открыли
        if isAlive, Self.isOver(content) { remove() }
        clearLeft()
        return false
    }

    /// Убрать карточки, пережившие своё приложение: его закрыли посреди записи, или оно закрылось само, попросив нажать
    /// ещё раз. Кроме нового его запуска, сделать это некому. Список спрашиваем не в главном потоке: изредка iOS отвечает
    /// нескоро, и приложение на экране замерло бы (https://developer.apple.com/forums/thread/807187)
    func clearLeft() {
        Task.detached(priority: .userInitiated) {
            let cards = Self.cards
            await self.clearOver(cards)
        }
    }

    private func clearOver(_ cards: [Activity<ShazamActivityAttributes>]) {
        clear(cards.filter { $0.id != activity?.id && Self.isOver($0.content.state) })
    }

    /// Зовёт в приложение или просит нажать ещё раз, а сделали другое; «слушает», а слушать уже некому
    private nonisolated static func isOver(_ content: Content) -> Bool {
        [.again, .trouble, .listening].contains(content.stage)
    }

    // MARK: Показ

    private nonisolated static var cards: [Activity<ShazamActivityAttributes>] { Activity<ShazamActivityAttributes>.activities }

    /// Новая карточка; прошлые исчезают. Не вышло — всё остаётся как было
    private func show(_ new: Content) -> Bool {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            AppDiagnostics.shared.remember("Shazam: в фоне слушать нельзя, «Эфир активности» для приложения выключен в настройках iPhone")
            return false
        }
        let old = Self.cards
        let card: Activity<ShazamActivityAttributes>
        do {
            card = try Activity.request(attributes: ShazamActivityAttributes(accent: AccentTheme.current.shared), content: pack(new), pushType: nil)
        } catch {
            AppDiagnostics.shared.remember("Shazam: карточка не показалась (\(error.localizedDescription))")
            // Пока на экране прошлая, новую приложению в фоне iOS даёт не всегда (https://developer.apple.com/forums/thread/738603),
            // зато прошлую можно обновить
            guard let left = old.last(where: Self.isAlive) else { return false }
            card = left
        }
        leaving?.cancel()
        content = new
        activity = card
        watch(card)
        if old.contains(where: { $0.id == card.id }) { send() }
        clear(old.filter { $0.id != card.id })
        return true
    }

    /// Карточку смахнули, пока Shazam слушает, — значит, больше не надо. Да и без неё iOS оборвёт запись
    private func watch(_ card: Activity<ShazamActivityAttributes>) {
        swiped?.cancel()
        swiped = Task { [weak self] in
            for await state in card.activityStateUpdates where state == .dismissed {
                guard self?.activity?.id == card.id, UIApplication.shared.applicationState == .background else { return }
                ShazamService.shared.cancel()
            }
        }
    }

    private func clear(_ cards: [Activity<ShazamActivityAttributes>]) {
        for card in cards {
            enqueue { await card.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Если приложение закроют посреди записи, iOS сама отметит карточку устаревшей, и она не «слушает» вечно
    private func pack(_ content: Content) -> ActivityContent<Content> {
        ActivityContent(state: content, staleDate: content.stage == .listening ? content.endsAt + 10 : nil)
    }

    /// isNews — Dynamic Island раскрывается, а заблокированный экран загорается. Без звука: он помешал бы слушать
    private func send(isNews: Bool = false) {
        // Карточка закончена или её смахнули: возвращать её никто не просил
        guard let activity = activity, isAlive else { return }
        if isNews { print("Shazam: на карточке «\(summary)»") }
        let next = pack(content)
        let news = isNews ? AlertConfiguration(title: "Shazam", body: "\(summary)", sound: .named("Silence.wav")) : nil
        enqueue { await activity.update(next, alertConfiguration: news) }
    }

    private var summary: String {
        switch content.stage {
        case .listening: return "Слушаю…"
        case .found: return content.artist.isEmpty ? content.title : "\(content.title) — \(content.artist)"
        case .notFound: return content.note ?? "Не удалось узнать песню"
        case .again: return "Нажмите ещё раз"
        case .trouble: return content.note ?? "Откройте CloudPlayer"
        }
    }

    /// Из Dynamic Island карточка уходит, как только её закончить, а на экране блокировки остаётся ещё на `seconds`.
    /// Закончить её может только работающее приложение, поэтому до этого оно не засыпает. Десять секунд до конца его
    /// времени в фоне — на то, чтобы занятая iOS карточку убрала, а скрытый процесс успел закрыться (`HiddenLaunch`)
    private func leave(after delay: Double, stayingFor seconds: Double) {
        leaving?.cancel()
        leaving = Task {
            let deadline = Date().addingTimeInterval(delay)
            while Date() < deadline, UIApplication.shared.backgroundTimeRemaining > 10 {
                await Self.pause(0.5)
                if Task.isCancelled { return }
            }
            end(.after(Date() + seconds))
        }
    }

    private func end(_ policy: ActivityUIDismissalPolicy) {
        watching = nil
        hint?.cancel()
        // «Ещё раз» с карточки больше не попросят
        ShazamService.shared.releaseSound()
        if let activity = activity {
            let last = pack(content)
            enqueue { await activity.end(last, dismissalPolicy: policy) }
        }
        enqueue { [weak self] in await self?.sleep() }
    }

    private func enqueue(_ step: @escaping () async -> Void) {
        let previous = sending
        sending = Task {
            await previous?.value
            await Self.wait(atMost: 4, for: step)
        }
    }

    /// Занятая iOS отвечает на обновление нескоро. Дольше ждать её незачем: просьба уже у неё, а «Нашёл» стояло бы в очереди
    private static func wait(atMost seconds: Double, for step: @escaping () async -> Void) async {
        let asked = Date(), isDone = CompletionFlag()
        await withCheckedContinuation { continuation in
            Task {
                await step()
                if isDone.mark() { continuation.resume() }
            }
            Task {
                await pause(seconds)
                if isDone.mark() { continuation.resume() }
            }
        }
        let waited = Date().timeIntervalSince(asked)
        if waited > 1 { print("Shazam: ответа iOS об этой карточке ждали \(String(format: "%.1f", waited)) с") }
    }

    // MARK: Не заснуть раньше времени

    private func stayAwake() {
        guard work == .invalid else { return }
        work = UIApplication.shared.beginBackgroundTask { [weak self] in
            guard let self = self else { return }
            // Время вышло: последнее, что успеваем, — убрать карточку из Dynamic Island. Не закончить и после этого нельзя:
            // iOS закрыла бы приложение сама
            let expired = self.work
            self.end(.after(Date() + 600))
            Task {
                await Self.pause(2)
                if self.work == expired { self.sleep() }
            }
        }
    }

    private func sleep() {
        guard work != .invalid else { return }
        UIApplication.shared.endBackgroundTask(work)
        work = .invalid
    }

    private static func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}
