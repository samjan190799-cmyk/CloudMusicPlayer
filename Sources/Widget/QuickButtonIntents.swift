import AppIntents

// Действия быстрых кнопок, виджета и карточки Shazam. Файл входит и в приложение, и в расширение: кнопку показывает
// расширение, а нажатие выполняет приложение — там настоящие `QuickActions`, в расширении под этим именем пустышка.
// Чтобы iOS отдала нажатие приложению, намерение должно быть одного из этих видов:
// • `AudioPlaybackIntent` — приложение работает в фоне (iOS сама запустит его, если оно закрыто);
// • `LiveActivityIntent` — то же, и ещё приложение может показать карточку (Dynamic Island, экран блокировки);
// • `openAppWhenRun` и `supportedModes` (его замена с iOS 26) — приложение открывается на экране.
// Обычный `AppIntent` выполнился бы в расширении, а оно до плеера не дотягивается.
// Названия, описания и режимы сборка читает прямо из кода — только готовые значения, без общих протоколов и констант

// MARK: - Shazam

/// Слушает, не открывая приложение. Нужны оба вида: `LiveActivityIntent` даёт показать карточку, без которой iOS
/// обрывает запись, а `AudioRecordingIntent` — включить микрофон. До iOS 18 второго нет, и карточка зовёт в приложение
@available(iOS 17.0, *)
struct RecognizeSongIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Узнать песню"
    static let description = IntentDescription("Shazam слушает, что играет рядом, не открывая приложение")
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor
    func perform() async throws -> some IntentResult {
        let isHandled = await QuickActions.recognizeSong()
        // iOS не дала слушать в фоне. С iOS 26 приложение может выйти на экран само, раньше — нажатием на карточку
        if !isHandled, #available(iOS 26.0, *), systemContext.currentMode.canContinueInForeground {
            try? await continueInForeground(alwaysConfirm: false)
        }
        return .result()
    }
}

@available(iOS 18.0, *)
extension RecognizeSongIntent: AudioRecordingIntent {}

/// «Отмена» на карточке и второе нажатие на виджете
@available(iOS 17.0, *)
struct CancelShazamIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Не слушать"
    static let description = IntentDescription("Shazam перестаёт слушать")
    static let isDiscoverable: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.cancelShazam()
        return .result()
    }
}

/// ♥ на карточке с найденной песней
@available(iOS 17.0, *)
struct LikeFoundSongIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Нравится: песня из Shazam"
    static let description = IntentDescription("Добавляет найденную песню в избранное")
    static let isDiscoverable: Bool = false

    @Parameter(title: "Песня")
    var recordID: String

    init() {}

    init(recordID: String) {
        self.recordID = recordID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await QuickActions.likeFound(recordID)
        return .result()
    }
}

/// ▶︎ на карточке с найденной песней. Второй вид — чтобы вместо законченной карточки приложение могло показать новую
@available(iOS 17.0, *)
struct PlayFoundSongIntent: AudioPlaybackIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Слушать: песня из Shazam"
    static let description = IntentDescription("Включает найденную песню")
    static let isDiscoverable: Bool = false
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @Parameter(title: "Песня")
    var recordID: String

    init() {}

    init(recordID: String) {
        self.recordID = recordID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let isHandled = await QuickActions.playFound(recordID)
        if !isHandled, #available(iOS 26.0, *), systemContext.currentMode.canContinueInForeground {
            try? await continueInForeground(alwaysConfirm: false)
        }
        return .result()
    }
}

// MARK: - Открывают приложение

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

// Кнопкам виджета нужен id песни, которая на нём показана: виджет мог ещё не обновиться. В «Командах» они бесполезны

/// ♥ на виджете
@available(iOS 17.0, *)
struct FavoriteIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Нравится: песня с виджета"
    static let description = IntentDescription("Добавляет песню в избранное или убирает из него")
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
        await QuickActions.favorite(trackID: trackID, removesMark: removesMark)
        return .result()
    }
}

/// 👎 на виджете
@available(iOS 17.0, *)
struct DislikeIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Не нравится: песня с виджета"
    static let description = IntentDescription("Больше не включать эту песню")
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
