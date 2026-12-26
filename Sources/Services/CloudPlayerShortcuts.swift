import AppIntents

/// Готовые команды: приложение «Команды», поиск iPhone и Siri. iOS берёт их сразу после установки, не больше десяти.
/// Слова и значки — те же, что в `QuickButton`: сборка читает их из кода, поэтому сослаться туда нельзя.
/// Приложение объявлено английским (см. AGENTS.md, «Русский язык»), и русские фразы Siri может не узнать
@available(iOS 17.0, *)
struct CloudPlayerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RecognizeSongIntent(),
            phrases: ["Узнать песню в \(.applicationName)", "Recognize a song with \(.applicationName)"],
            shortTitle: "Узнать песню",
            systemImageName: "shazam.logo.fill"
        )
        AppShortcut(
            intent: PlayMyWaveIntent(),
            phrases: ["Моя волна в \(.applicationName)", "Play my wave in \(.applicationName)"],
            shortTitle: "Моя волна",
            systemImageName: "water.waves"
        )
        AppShortcut(
            intent: PlayFavoritesIntent(),
            phrases: ["Играть избранное в \(.applicationName)", "Play favorites in \(.applicationName)"],
            shortTitle: "Играть избранное",
            systemImageName: "shuffle"
        )
        AppShortcut(
            intent: LikeSongIntent(),
            phrases: ["Нравится песня в \(.applicationName)", "Like this song in \(.applicationName)"],
            shortTitle: "Нравится",
            systemImageName: "heart.fill"
        )
        AppShortcut(
            intent: DislikeSongIntent(),
            phrases: ["Не нравится песня в \(.applicationName)", "Dislike this song in \(.applicationName)"],
            shortTitle: "Не нравится",
            systemImageName: "hand.thumbsdown.fill"
        )
        AppShortcut(
            intent: TogglePlayPauseIntent(),
            phrases: ["Играть или пауза в \(.applicationName)", "Play or pause \(.applicationName)"],
            shortTitle: "Играть / Пауза",
            systemImageName: "playpause.fill"
        )
        AppShortcut(
            intent: SkipNextIntent(),
            phrases: ["Следующая песня в \(.applicationName)", "Next song in \(.applicationName)"],
            shortTitle: "Следующая песня",
            systemImageName: "forward.fill"
        )
        AppShortcut(
            intent: OpenCopiedLinkIntent(),
            phrases: ["Ссылка из YouTube в \(.applicationName)", "Open YouTube link in \(.applicationName)"],
            shortTitle: "Ссылка из YouTube",
            systemImageName: "link"
        )
        AppShortcut(
            intent: SearchMusicIntent(),
            phrases: ["Поиск музыки в \(.applicationName)", "Search music in \(.applicationName)"],
            shortTitle: "Поиск музыки",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: OpenAssistantIntent(),
            phrases: ["Ассистент в \(.applicationName)", "Open assistant in \(.applicationName)"],
            shortTitle: "Ассистент",
            systemImageName: "sparkles"
        )
    }
}
