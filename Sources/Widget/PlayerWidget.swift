import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Timeline Entry

struct PlayerEntry: TimelineEntry {
    let date: Date
    let state: SharedPlayerState
}

// MARK: - Timeline Provider

struct PlayerProvider: TimelineProvider {
    func placeholder(in context: Context) -> PlayerEntry {
        PlayerEntry(date: Date(), state: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (PlayerEntry) -> Void) {
        completion(PlayerEntry(date: Date(), state: SharedPlayerState.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PlayerEntry>) -> Void) {
        let entry = PlayerEntry(date: Date(), state: SharedPlayerState.load())
        // Обновляем каждые 30 сек как fallback; основной тригер — reloadAllTimelines() из приложения
        let next = Calendar.current.date(byAdding: .second, value: 30, to: Date())!
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

// MARK: - Helper: Cover Image

private func coverImage(from data: Data?) -> Image {
    if let d = data, let ui = UIImage(data: d) {
        return Image(uiImage: ui)
    }
    return Image(systemName: "music.note")
}

// MARK: - Кнопка «не нравится»

/// 👎 для песни, которая показана на виджете; у уже отмеченной снимает отметку. Эфир и аудиокниги отмечать нечего
@available(iOSApplicationExtension 17.0, *)
struct WidgetDislikeButton: View {
    let state: SharedPlayerState
    let size: CGFloat

    var body: some View {
        if let id = state.dislikeID {
            let isDisliked = state.isDisliked == true
            Button(intent: DislikeIntent(trackID: id, removesMark: isDisliked)) {
                Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .font(.system(size: size))
                    // Касание чуть мимо значка открыло бы приложение
                    .frame(width: 36, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isDisliked ? "Снять отметку «не нравится»" : "Не нравится")
        }
    }
}

// MARK: - Small Widget (рабочий стол, маленький)

struct PlayerWidgetSmallView: View {
    let entry: PlayerEntry

    var body: some View {
        ZStack {
            // Фон — размытая обложка
            if let d = entry.state.coverData, let ui = UIImage(data: d) {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 18)
                    .overlay(Color.black.opacity(0.55))
            } else {
                LinearGradient(
                    colors: [Color(red: 0.08, green: 0.04, blue: 0.18),
                             Color(red: 0.04, green: 0.09, blue: 0.28)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            }

            VStack(spacing: 10) {
                // Обложка
                coverThumbnail(size: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.4), radius: 6)

                // Название (одна строка)
                Text(entry.state.trackTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 6)

                // Play/Pause и 👎
                if #available(iOSApplicationExtension 17.0, *) {
                    HStack(spacing: 10) {
                        Button(intent: TogglePlayPauseIntent()) {
                            Image(systemName: entry.state.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .foregroundStyle(.white)
                                .font(.system(size: 30))
                                .shadow(color: .cyan.opacity(0.45), radius: 8)
                        }
                        .buttonStyle(.plain)

                        WidgetDislikeButton(state: entry.state, size: 17)
                            .foregroundStyle(.white)
                    }
                } else {
                    Image(systemName: entry.state.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .foregroundStyle(.white)
                        .font(.system(size: 30))
                }
            }
            .padding(10)
        }
    }

    @ViewBuilder
    private func coverThumbnail(size: CGFloat) -> some View {
        if let d = entry.state.coverData, let ui = UIImage(data: d) {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
        } else {
            LinearGradient(colors: [.purple, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: "music.note")
                        .foregroundColor(.white.opacity(0.8))
                        .font(.system(size: size * 0.38))
                )
        }
    }
}

// MARK: - Medium Widget (рабочий стол, средний)

struct PlayerWidgetMediumView: View {
    let entry: PlayerEntry

    var body: some View {
        ZStack {
            // Фон
            if let d = entry.state.coverData, let ui = UIImage(data: d) {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 22)
                    .overlay(Color.black.opacity(0.62))
            } else {
                LinearGradient(
                    colors: [Color(red: 0.08, green: 0.04, blue: 0.18),
                             Color(red: 0.04, green: 0.09, blue: 0.28)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            }

            HStack(spacing: 14) {
                // Обложка
                coverThumbnail(size: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.5), radius: 8)

                VStack(alignment: .leading, spacing: 0) {
                    // Track info
                    Text(entry.state.trackTitle)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    Text(entry.state.artistName)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.65))
                        .lineLimit(1)
                        .padding(.top, 3)

                    Spacer()

                    // Controls
                    controlButtons
                }
                .padding(.vertical, 14)
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var controlButtons: some View {
        if #available(iOSApplicationExtension 17.0, *) {
            // Промежутки сами подстраиваются под ширину: с четвёртой кнопкой постоянные не поместились бы
            HStack(spacing: 0) {
                Button(intent: SkipPreviousIntent()) {
                    Image(systemName: "backward.fill")
                        .foregroundStyle(.white)
                        .font(.system(size: 17))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                Button(intent: TogglePlayPauseIntent()) {
                    Image(systemName: entry.state.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .foregroundStyle(.white)
                        .font(.system(size: 34))
                        .shadow(color: .cyan.opacity(0.4), radius: 8)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                Button(intent: SkipNextIntent()) {
                    Image(systemName: "forward.fill")
                        .foregroundStyle(.white)
                        .font(.system(size: 17))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                WidgetDislikeButton(state: entry.state, size: 18)
                    .foregroundStyle(.white)
            }
        } else {
            // iOS 16: кнопки не интерактивны, просто отображают состояние
            HStack(spacing: 20) {
                Image(systemName: "backward.fill").foregroundColor(.white).font(.system(size: 17))
                Image(systemName: entry.state.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .foregroundColor(.white).font(.system(size: 34))
                Image(systemName: "forward.fill").foregroundColor(.white).font(.system(size: 17))
            }
        }
    }

    @ViewBuilder
    private func coverThumbnail(size: CGFloat) -> some View {
        if let d = entry.state.coverData, let ui = UIImage(data: d) {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
        } else {
            LinearGradient(colors: [.purple, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: "music.note")
                        .foregroundColor(.white.opacity(0.8))
                        .font(.system(size: size * 0.38))
                )
        }
    }
}

// MARK: - Lock Screen: Rectangular

struct PlayerWidgetLockRectView: View {
    let entry: PlayerEntry

    var body: some View {
        if #available(iOSApplicationExtension 17.0, *) {
            // Четыре кнопки рядом с названием не помещаются — они под ним, во всю ширину
            VStack(alignment: .leading, spacing: 3) {
                trackInfo

                HStack(spacing: 0) {
                    Button(intent: SkipPreviousIntent()) {
                        controlIcon("backward.fill", size: 14)
                    }
                    Button(intent: TogglePlayPauseIntent()) {
                        controlIcon(entry.state.isPlaying ? "pause.fill" : "play.fill", size: 17)
                    }
                    Button(intent: SkipNextIntent()) {
                        controlIcon("forward.fill", size: 14)
                    }
                    WidgetDislikeButton(state: entry.state, size: 15)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)
        } else {
            // iOS 16: кнопки не интерактивны, просто отображают состояние
            HStack(spacing: 6) {
                trackInfo

                Spacer(minLength: 4)

                HStack(spacing: 10) {
                    Image(systemName: "backward.fill").font(.system(size: 13))
                    Image(systemName: entry.state.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 15))
                    Image(systemName: "forward.fill").font(.system(size: 13))
                }
            }
            .padding(.horizontal, 2)
        }
    }

    /// Кнопка занимает всю свою четверть ширины: по одному значку на экране блокировки трудно попасть
    private func controlIcon(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .bold))
            .frame(maxWidth: .infinity, minHeight: 28)
            .contentShape(Rectangle())
    }

    private var trackInfo: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.state.trackTitle)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.primary)
                .lineLimit(1)
            Text(entry.state.artistName)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
    }
}

// MARK: - Lock Screen: Circular

struct PlayerWidgetLockCircularView: View {
    let entry: PlayerEntry

    var body: some View {
        if #available(iOSApplicationExtension 17.0, *) {
            Button(intent: TogglePlayPauseIntent()) {
                Image(systemName: entry.state.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
            }
            .buttonStyle(.plain)
        } else {
            Image(systemName: entry.state.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 17, weight: .bold))
        }
    }
}

// MARK: - Entry View Router

struct PlayerWidgetEntryView: View {
    @Environment(\.widgetFamily) var family
    let entry: PlayerEntry

    var body: some View {
        switch family {
        case .systemSmall:
            PlayerWidgetSmallView(entry: entry)
        case .systemMedium:
            PlayerWidgetMediumView(entry: entry)
        case .accessoryRectangular:
            PlayerWidgetLockRectView(entry: entry)
        case .accessoryCircular:
            PlayerWidgetLockCircularView(entry: entry)
        default:
            PlayerWidgetMediumView(entry: entry)
        }
    }
}

// MARK: - Widget Configuration

struct PlayerWidget: Widget {
    let kind: String = "CloudMusicPlayerWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PlayerProvider()) { entry in
            PlayerWidgetEntryView(entry: entry)
                // containerBackground требует iOS 17+; на iOS 16 виджет рисует фон сам
                .widgetBackground()
        }
        .configurationDisplayName("CloudMusicPlayer")
        .description("Управляй музыкой прямо с рабочего стола")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryRectangular,
            .accessoryCircular
        ])
    }
}


// MARK: - Compatibility Helper

extension View {
    /// Применяет containerBackground на iOS 17+, ничего не делает на iOS 16.
    @ViewBuilder
    func widgetBackground() -> some View {
        if #available(iOSApplicationExtension 17.0, *) {
            self.containerBackground(.fill.tertiary, for: .widget)
        } else {
            self
        }
    }
}

// MARK: - Widget Bundle Entry Point

@main
struct PlayerWidgetBundle: WidgetBundle {
    var body: some Widget {
        PlayerWidget()
    }
}

