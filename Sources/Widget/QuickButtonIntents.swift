import AppIntents

// Действия быстрых кнопок и виджета. Файл входит и в приложение, и в расширение: кнопку показывает расширение,
// а нажатие выполняет приложение — там настоящие `QuickActions`, в расширении под этим именем пустышка.
// Чтобы iOS отдала нажатие приложению, намерение должно быть одного из двух видов:
// • `AudioPlaybackIntent` — приложение работает в фоне (iOS сама запустит его, если оно закрыто);
// • `openAppWhenRun` и `supportedModes` (его замена с iOS 26) — приложение открывается на экране.
// Обычный `AppIntent` выполнился бы в расширении, а оно до плеера не дотягивается.
// Названия, описания и режимы сборка читает прямо из кода — только готовые значения, без общих протоколов и констант

// MARK: - Открывают приложение

/// Shazam: микрофон iOS даёт только приложению на экране
@available(iOS 17.0, *)
struct RecognizeSongIntent: AppIntent {
    static let title: LocalizedStringResource = "Узнать песню"
    static let description = IntentDescription("Shazam сразу слушает, что играет рядом")
    static let openAppWhenRun: Bool = true
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground }

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.run(.shazam)
        return .result()
    }
}

@available(iOS 17.0, *)
struct OpenCopiedLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Ссылка из YouTube"
    static let description = IntentDescription("Открывает ссылку, которую вы скопировали в YouTube")
    static let openAppWhenRun: Bool = true
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground }

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.run(.link)
        return .result()
    }
}

@available(iOS 17.0, *)
struct SearchMusicIntent: AppIntent {
    static let title: LocalizedStringResource = "Поиск музыки"
    static let description = IntentDescription("Открывает поиск сразу с клавиатурой")
    static let openAppWhenRun: Bool = true
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground }

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.run(.search)
        return .result()
    }
}

@available(iOS 17.0, *)
struct OpenAssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "Ассистент"
    static let description = IntentDescription("Открывает чат: попросить плейлист или совет")
    static let openAppWhenRun: Bool = true
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground }

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.run(.assistant)
        return .result()
    }
}

// MARK: - Работают в фоне

@available(iOS 17.0, *)
struct PlayMyWaveIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Моя волна"
    static let description = IntentDescription("Включает «Мою волну», а если она играет — ставит на паузу")

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.run(.wave)
        return .result()
    }
}

@available(iOS 17.0, *)
struct PlayFavoritesIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Играть избранное"
    static let description = IntentDescription("Песни с ♥ вперемешку")

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.run(.favorites)
        return .result()
    }
}

/// Музыку не включает, но `AudioPlaybackIntent` — единственный способ выполниться в приложении, не открывая его
@available(iOS 17.0, *)
struct LikeSongIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Нравится"
    static let description = IntentDescription("Добавляет играющую песню в избранное")

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.run(.like)
        return .result()
    }
}

@available(iOS 17.0, *)
struct DislikeSongIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Не нравится"
    static let description = IntentDescription("Играющая песня больше не включится, пойдёт следующая")

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.run(.dislike)
        return .result()
    }
}

@available(iOS 17.0, *)
struct TogglePlayPauseIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Играть / Пауза"
    static let description = IntentDescription("Продолжает с места, где остановились, или ставит на паузу")

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.run(.playPause)
        return .result()
    }
}

@available(iOS 17.0, *)
struct SkipNextIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Следующая песня"
    static let description = IntentDescription("Включает следующую песню")

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.run(.next)
        return .result()
    }
}

@available(iOS 17.0, *)
struct SkipPreviousIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Предыдущая песня"
    static let description = IntentDescription("Возвращает к предыдущей песне")

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.previous()
        return .result()
    }
}

/// 👎 на виджете: отмечает ту песню, которая на нём показана, — виджет мог ещё не обновиться
@available(iOS 17.0, *)
struct DislikeIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Не нравится: песня с виджета"
    static let description = IntentDescription("Больше не включать эту песню")
    /// Кнопке нужен id песни с виджета — в «Командах» такое действие бесполезно
    static let isDiscoverable: Bool = false

    @Parameter(title: "Песня")
    var trackID: String

    @Parameter(title: "Снять отметку")
    var removesMark: Bool

    init() {}

    init(trackID: String, removesMark: Bool) {
        self.trackID = trackID
        self.removesMark = removesMark
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.dislike(trackID: trackID, removesMark: removesMark)
        return .result()
    }
}
