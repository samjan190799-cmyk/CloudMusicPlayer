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
        // Убрать карточку будет уже некому. «Мимолётную» iOS убирает сама, но на заблокированном iPhone её не видно:
        // там — обычная, сразу законченная
        let isLocked = !UIApplication.shared.isProtectedDataAvailable
        guard show(Content(stage: .again), style: isLocked ? .standard : .transient) else { return false }
        if isLocked {
            end(.after(Date() + 120))
        } else {
            activity = nil
            enqueue { [weak self] in await self?.sleep() }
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
    var isAlive: Bool {
        activity?.activityState == .active || activity?.activityState == .stale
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
        // Звала открыть приложение или нажать ещё раз — его открыли; «слушает», а слушать уже некому
        clear(Self.cards.filter { [.again, .trouble, .listening].contains($0.content.state.stage) })
        return false
    }

    // MARK: Показ

    private static var cards: [Activity<ShazamActivityAttributes>] { Activity<ShazamActivityAttributes>.activities }

    /// Новая карточка; прошлые исчезают. Не вышло — всё остаётся как было
    private func show(_ new: Content, style: ActivityStyle = .standard) -> Bool {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            AppDiagnostics.shared.remember("Shazam: в фоне слушать нельзя, «Эфир активности» для приложения выключен в настройках iPhone")
            return false
        }
        let old = Self.cards
        do {
            let look = ShazamActivityAttributes(accent: AccentTheme.current.shared)
            let card: Activity<ShazamActivityAttributes>
            if #available(iOS 18.0, *) {
                card = try Activity.request(attributes: look, content: pack(new), pushType: nil, style: style)
            } else {
                card = try Activity.request(attributes: look, content: pack(new), pushType: nil)
            }
            leaving?.cancel()
            content = new
            activity = card
            watch(card)
        } catch {
            AppDiagnostics.shared.remember("Shazam: карточка не показалась (\(error.localizedDescription))")
            return false
        }
        clear(old)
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
    /// Закончить её может только работающее приложение, поэтому до этого оно не засыпает
    private func leave(after delay: Double, stayingFor seconds: Double) {
        leaving?.cancel()
        leaving = Task {
            let deadline = Date().addingTimeInterval(delay)
            while Date() < deadline, UIApplication.shared.backgroundTimeRemaining > 6 {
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
