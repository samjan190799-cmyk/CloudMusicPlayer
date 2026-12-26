import WidgetKit
import SwiftUI
import AppIntents

// Кнопки приложения в Пункте управления. Они же — на экране блокировки (вместо фонарика и камеры) и на кнопке действия:
// iOS берёт их оттуда сама. Порядок в списке кнопок — как в `PlayerControlsBundle`

@available(iOS 18.0, *)
struct ShazamControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.shazam, RecognizeSongIntent()) }
}

@available(iOS 18.0, *)
struct WaveControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.wave, PlayMyWaveIntent()) }
}

@available(iOS 18.0, *)
struct FavoritesControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.favorites, PlayFavoritesIntent()) }
}

@available(iOS 18.0, *)
struct LikeControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.like, LikeSongIntent()) }
}

@available(iOS 18.0, *)
struct DislikeControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.dislike, DislikeSongIntent()) }
}

@available(iOS 18.0, *)
struct PlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.playPause, TogglePlayPauseIntent()) }
}

@available(iOS 18.0, *)
struct NextControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.next, SkipNextIntent()) }
}

@available(iOS 18.0, *)
struct LinkControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.link, OpenCopiedLinkIntent()) }
}

@available(iOS 18.0, *)
struct SearchControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.search, SearchMusicIntent()) }
}

@available(iOS 18.0, *)
struct AssistantControl: ControlWidget {
    var body: some ControlWidgetConfiguration { control(.assistant, OpenAssistantIntent()) }
}

@available(iOS 18.0, *)
extension ControlWidget {
    /// Состояния у кнопок нет: на экране блокировки и кнопке действия его всё равно не видно
    func control<Action: AppIntent>(_ button: QuickButton, _ action: Action) -> some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: button.kind) {
            ControlWidgetButton(action: action) {
                Label(button.title, systemImage: button.icon)
            } actionLabel: { isRunning in
                Label(isRunning ? button.progress : button.title, systemImage: button.icon)
            }
        }
        .displayName(LocalizedStringResource(stringLiteral: button.title))
        .description(LocalizedStringResource(stringLiteral: button.caption))
    }
}

// MARK: - Что есть в расширении

/// Кнопки Пункта управления появились в iOS 18, карточка Shazam — у нас с iOS 17, а виджет работает и на iOS 16
@main
struct PlayerWidgetExtension {
    @MainActor
    static func main() {
        if #available(iOS 18.0, *) {
            PlayerControlsBundle.main()
        } else if #available(iOS 17.0, *) {
            PlayerCardBundle.main()
        } else {
            PlayerWidgetBundle.main()
        }
    }
}

struct PlayerWidgetBundle: WidgetBundle {
    var body: some Widget {
        PlayerWidget()
    }
}

@available(iOS 17.0, *)
struct PlayerCardBundle: WidgetBundle {
    var body: some Widget {
        PlayerWidget()
        ShazamCardWidget()
    }
}

@available(iOS 18.0, *)
struct PlayerControlsBundle: WidgetBundle {
    var body: some Widget {
        PlayerWidget()
        ShazamCardWidget()
        ShazamControl()
        WaveControl()
        FavoritesControl()
        LikeControl()
        DislikeControl()
        OtherControlsBundle().body
    }
}

/// В одном наборе помещается не больше десяти
@available(iOS 18.0, *)
struct OtherControlsBundle: WidgetBundle {
    var body: some Widget {
        PlayPauseControl()
        NextControl()
        LinkControl()
        SearchControl()
        AssistantControl()
    }
}
