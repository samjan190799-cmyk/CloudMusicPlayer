import UIKit

/// Приложение в фоне запускает и кнопка — действия, Пункта управления, виджета. На экран такой процесс не выходил, и звук
/// iOS даёт ему включить один раз: следующее нажатие Shazam микрофона уже не получит, сколько ни пробуй, пока процесс
/// не сменится. На iPhone 17 с iOS 27 повторные нажатия сработали 0 раз из 20, а когда закончивший процесс закрывал себя
/// сам — 12 из 12: https://github.com/chayapats/oliv/blob/main/ios/docs/TESTING.md. Поэтому, доделав всё, он закрывается:
/// человек этого не видит, а следующее нажатие запустит новый.
///
/// Процессу, который побывал на экране, звук дают каждый раз, и сам он не закрывается. Одно исключение — рядом звучит
/// другая программа: тогда микрофон из фона получает только процесс, запущенный самим нажатием
/// (https://github.com/Jakob-Grunwald-AI-ML-Engineering/legato/blob/main/spikes/ios-keyboard/FINDINGS.md)
enum HiddenLaunch {
    /// Приложение выходило на экран
    private(set) static var wasOnScreen = false
    private static var startedAt = Date()
    /// Звук в этом процессе уже включали
    static var usedSound = false
    /// Здесь играла музыка. Она ещё видна на экране блокировки, а вместе с процессом пропала бы и оттуда
    static var playedMusic = false
    /// Проверки подставляют своё, чтобы не закрыться самим
    static var quit: () -> Void = { exit(0) }

    /// Процесс запустило это самое нажатие: больше шансов на микрофон не будет ни у какого другого
    static var isFresh: Bool { !wasOnScreen && !usedSound && Date().timeIntervalSince(startedAt) < 30 }
    /// Включить звук ещё раз iOS этому процессу уже не даст
    static var isSpent: Bool { !wasOnScreen && usedSound }
    /// Для журнала: от этого зависит, даст ли iOS микрофон
    static var story: String { wasOnScreen ? "приложение открывали" : usedSound ? "звук здесь уже включали" : "процесс новый" }

    /// Вызывается при запуске приложения
    static func watch() {
        startedAt = Date()
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            wasOnScreen = true
        }
    }

    // MARK: Закрыться

    @MainActor private static var closing: Task<Void, Never>?

    /// Нажатие закончилось. Когда не останется дел — Shazam замолчит, карточка уйдёт из Dynamic Island, песня с ♥
    /// скачается, — процесс, которого никто не видел, закроется
    @MainActor
    static func closeWhenDone() {
        guard !wasOnScreen, !playedMusic, closing == nil else { return }
        close(after: 1.5)
    }

    /// Закрыться сразу после этого нажатия, чтобы следующее запустило приложение заново
    @MainActor
    static func closeForNextPress() {
        close(after: 0.5)
    }

    /// `seconds` — запас: нажатие, которое только что закончилось, iOS ещё дочитывает
    @MainActor
    private static func close(after seconds: Double) {
        closing?.cancel()
        closing = Task {
            let app = UIApplication.shared
            let work = app.beginBackgroundTask {
                closing?.cancel()
                closing = nil
            }
            defer { app.endBackgroundTask(work) }
            var idleSince: Date? = nil
            var checked = Date()
            // Приложение открыли или включили музыку — процесс нужен и дальше
            while app.applicationState == .background, !isPlaying, app.backgroundTimeRemaining > 2 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if Task.isCancelled { return }
                let now = Date()
                // Долгий перерыв — iOS успела усыпить приложение, а разбудило его, скорее всего, новое нажатие
                let wasAsleep = now.timeIntervalSince(checked) > 2
                checked = now
                idleSince = isBusy || wasAsleep ? nil : idleSince ?? now
                // Время в фоне кончается: уснувший процесс следующему нажатию только помешал бы, поэтому запас короче
                let pause = app.backgroundTimeRemaining < 8 ? min(seconds, 0.5) : seconds
                guard let since = idleSince, now.timeIntervalSince(since) >= pause else { continue }
                await save()
                guard app.applicationState == .background, !isBusy else { continue }
                print("HiddenLaunch: всё сделано, закрываемся — следующее нажатие запустит приложение заново")
                quit()
                break
            }
            closing = nil
        }
    }

    @MainActor
    private static var isBusy: Bool {
        if #available(iOS 17.0, *), ShazamCard.shared.isBusy { return true }
        return QuickActions.isBusy || ShazamService.shared.isListening || isWorking
    }

    /// Дела, которые вместе с процессом оборвались бы
    @MainActor
    static var isWorking: Bool {
        let downloads = DownloadManager.shared
        return isPlaying || downloads.batch.isActive || !downloads.activeDownloads.isEmpty
            || !AppleSongPlayback.shared.awaitingFavorite.isEmpty || ArtistFollows.shared.isChecking
            // Спросить чат можно только на экране; ради этого вопроса его в фоне не создаём
            || wasOnScreen && MusicAssistant.shared.isThinking
    }

    private static var isPlaying: Bool {
        [.playing, .loading].contains(AudioPlayerManager.shared.playbackState)
    }

    /// Записать то, что приложение обычно откладывает
    @MainActor
    private static func save() async {
        AudioPlayerManager.shared.saveSessionNow()
        AppleSongPlayback.shared.saveNow()
        await WidgetFeed.shared.flush()
        UserDefaults.standard.synchronize()
    }
}
