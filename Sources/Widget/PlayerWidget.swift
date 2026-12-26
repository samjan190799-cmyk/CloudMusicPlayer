import AppIntents
import SwiftUI
import WidgetKit

/// Плеер на экране «Домой» и на экране блокировки. Что играет, приложение оставляет в общей памяти (`WidgetFeed`),
/// оттуда виджет это и берёт; нажатия тоже выполняет приложение (`QuickButtonIntents`)
struct PlayerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedPlayerState.widgetKind, provider: PlayerProvider()) { entry in
            PlayerWidgetView(entry: entry)
        }
        .configurationDisplayName("Плеер")
        .description("Что играет, кнопки плеера и Shazam")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular])
    }
}

// MARK: - Данные

struct PlayerEntry: TimelineEntry {
    let date: Date
    let state: SharedPlayerState
    let cover: UIImage?
}

struct PlayerProvider: TimelineProvider {
    func placeholder(in context: Context) -> PlayerEntry {
        PlayerEntry(date: Date(), state: SharedPlayerState(), cover: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (PlayerEntry) -> Void) {
        let now = entry()
        completion(context.isPreview && now.state.trackID == nil ? sample : now)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PlayerEntry>) -> Void) {
        let now = entry()
        // Что изменится само собой, даже если приложение к тому времени закроется: Shazam перестанет слушать, песня кончится
        var changes: [(date: Date, change: (SharedPlayerState) -> SharedPlayerState)] = []
        if let end = now.state.listensUntil { changes.append((end + 1, silent)) }
        if now.state.isPlaying { changes.append((now.state.endsAt.map { $0 + silence } ?? now.date + 3 * 3600, stopped)) }

        var entries = [now]
        for next in changes.sorted(by: { $0.date < $1.date }) {
            entries.append(PlayerEntry(date: next.date, state: next.change(entries[entries.count - 1].state), cover: now.cover))
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    /// Следующую песню приложение сообщает само. Эта кончилась, а оно всё молчит — значит, iOS его закрыла, и музыка не играет
    private let silence: TimeInterval = 15

    private func stopped(_ state: SharedPlayerState) -> SharedPlayerState {
        var state = state
        state.isPlaying = false
        state.startedAt = nil
        state.endsAt = nil
        return state
    }

    private func silent(_ state: SharedPlayerState) -> SharedPlayerState {
        var state = state
        state.listensUntil = nil
        return state
    }

    /// Для списка виджетов, пока в плеере пусто
    private var sample: PlayerEntry {
        let now = Date()
        let song = SharedPlayerState(trackID: "sample", title: "Любимая песня", artist: "Исполнитель", isPlaying: true, position: 80, duration: 200,
                                     startedAt: now - 80, endsAt: now + 120, isFavorite: true, canDislike: true, coverSeed: "sample")
        return PlayerEntry(date: now, state: song, cover: nil)
    }

    private func entry() -> PlayerEntry {
        var state = SharedPlayerState.load()
        if let end = state.endsAt, end + silence < Date() { state = stopped(state) }
        if let end = state.listensUntil, end < Date() { state = silent(state) }
        let cover = SharedStore.load(SharedCover.self, from: .playerCover)
        return PlayerEntry(date: Date(), state: state, cover: cover.flatMap { $0.id == state.trackID ? UIImage(data: $0.image) : nil })
    }
}

// MARK: - Какой размер

struct PlayerWidgetView: View {
    let entry: PlayerEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        let look = WidgetLook(scheme, accent: entry.state.accent, isTinted: mode != .fullColor)

        if #available(iOS 17.0, *) {
            Group {
                switch family {
                case .systemSmall: SmallPlayer(entry: entry, look: look)
                case .systemLarge: LargePlayer(entry: entry, look: look)
                case .accessoryRectangular: LockScreenPlayer(state: entry.state)
                case .accessoryCircular: LockScreenPlayButton(state: entry.state)
                default: MediumPlayer(entry: entry, look: look)
                }
            }
            .containerBackground(look.background, for: .widget)
            .widgetURL(AppLink.player.url)
        } else {
            PlayerWithoutButtons(entry: entry, look: look, family: family)
                .widgetURL(AppLink.player.url)
        }
    }
}

// MARK: - Экран «Домой»

/// Маленький: обложка, ♥ и 👎, под ними — «Играть», «Дальше» и Shazam
@available(iOS 17.0, *)
private struct SmallPlayer: View {
    let entry: PlayerEntry
    let look: WidgetLook

    var body: some View {
        GeometryReader { place in
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    // Обложке — всё, что остаётся от названия и кнопок
                    PlayerCover(entry: entry, look: look, side: min(max(place.size.height - 82, 36), 62))
                    Spacer(minLength: 0)
                    DislikeToggle(state: entry.state, look: look, place: IconPlace(width: 34))
                    FavoriteToggle(state: entry.state, look: look, place: IconPlace(width: 34, alignment: .trailing))
                }
                Spacer(minLength: 0)
                SongText(state: entry.state, look: look, titleSize: 15)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    PlayToggle(state: entry.state, look: look, side: 38)
                    Spacer(minLength: 0)
                    if entry.state.trackID != nil {
                        Button(intent: SkipNextIntent()) {
                            RoundIcon(icon: "forward.fill", side: 38, color: look.text, fill: look.fill, scale: 0.38)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Следующая песня")
                        Spacer(minLength: 0)
                    }
                    ShazamButton(entry: entry, look: look, side: 38)
                }
            }
        }
    }
}

/// Средний: большая обложка, полоска песни, все кнопки плеера и Shazam
@available(iOS 17.0, *)
private struct MediumPlayer: View {
    let entry: PlayerEntry
    let look: WidgetLook

    var body: some View {
        GeometryReader { place in
            HStack(spacing: 12) {
                PlayerCover(entry: entry, look: look, side: place.size.height)
                PlayerPanel(entry: entry, look: look, hasShazam: true)
            }
        }
    }
}

/// Большой: тот же плеер, а под ним — плитки с тем, что можно включить
@available(iOS 17.0, *)
private struct LargePlayer: View {
    let entry: PlayerEntry
    let look: WidgetLook

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                PlayerCover(entry: entry, look: look, side: 126)
                PlayerPanel(entry: entry, look: look, hasShazam: false)
            }
            .frame(height: 126)

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    ShazamToggle(entry: entry) { isOn, since, until in
                        if isOn { listeningTile(since, until) } else { tile("Узнать песню", icon: "shazam.logo.fill") }
                    }
                    Button(intent: PlayMyWaveIntent()) { tile("Моя волна", icon: "water.waves") }
                }
                HStack(spacing: 10) {
                    Button(intent: PlayFavoritesIntent()) { tile("Избранное", icon: "heart.fill") }
                    Link(destination: AppLink.search.url) { tile("Поиск", icon: "magnifyingglass") }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func tile(_ title: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(look.isTinted ? look.text : look.accent)
            Spacer(minLength: 0)
            Text(title)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(look.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(look.fill))
    }

    private func listeningTile(_ since: Date, _ until: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SoundBars(count: 9, height: 24, since: since, until: until)
            Spacer(minLength: 0)
            Text("Слушаю…")
                .font(.system(size: 15, weight: .bold, design: .rounded))
        }
        .foregroundColor(look.onAccent)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(look.accent))
    }
}

/// Название, полоска и кнопки — справа от обложки
@available(iOS 17.0, *)
private struct PlayerPanel: View {
    let entry: PlayerEntry
    let look: WidgetLook
    let hasShazam: Bool
    private var state: SharedPlayerState { entry.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                SongText(state: state, look: look, titleSize: 17, titleLines: 2)
                Spacer(minLength: 0)
                if hasShazam { ShazamButton(entry: entry, look: look, side: 36) }
            }
            Spacer(minLength: 0)
            if state.trackID == nil {
                Button(intent: PlayMyWaveIntent()) {
                    CapsuleLabel(title: "Моя волна", icon: "play.fill", color: look.onAccent, fill: look.accent)
                }
                .buttonStyle(.plain)
            } else {
                SongProgress(state: state, look: look)
                    .invalidatableContent()
                Spacer(minLength: 0)
                buttons
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            DislikeToggle(state: state, look: look, place: IconPlace(alignment: .leading))
            Button(intent: SkipPreviousIntent()) { arrow("backward.fill", shift: -5) }
                .accessibilityLabel("Предыдущая песня")
            PlayToggle(state: state, look: look, side: 42)
            Button(intent: SkipNextIntent()) { arrow("forward.fill", shift: 5) }
                .accessibilityLabel("Следующая песня")
            FavoriteToggle(state: state, look: look, place: IconPlace(alignment: .trailing))
        }
        .buttonStyle(.plain)
    }

    /// 👎 и ♥ стоят у самого края своих мест, поэтому стрелки сдвинуты к ним: иначе они жмутся к «Играть»
    private func arrow(_ icon: String, shift: CGFloat) -> some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .bold))
            .foregroundColor(look.text)
            .offset(x: shift)
            .modifier(IconPlace())
    }
}

// MARK: - Части

/// Обложка, а пока песня звучит — волна в углу
@available(iOS 17.0, *)
private struct PlayerCover: View {
    let entry: PlayerEntry
    let look: WidgetLook
    let side: CGFloat

    var body: some View {
        let state = entry.state

        WidgetCover(image: entry.cover, seed: state.coverSeed, title: state.title, side: side,
                    symbol: state.trackID == nil ? "water.waves" : nil, isTinted: look.isTinted)
            .id(state.trackID ?? "")
            .transition(.push(from: .trailing))
            .overlay(alignment: .bottomTrailing) {
                if state.isPlaying {
                    let height = max(side * 0.13, 11)
                    SoundBars(count: 4, height: height, since: state.startedAt ?? entry.date, until: state.endsAt ?? entry.date + 3 * 3600)
                        .foregroundColor(.white)
                        .padding(.horizontal, height * 0.45)
                        .padding(.vertical, height * 0.36)
                        .background(Capsule().fill(Color.black.opacity(0.45)))
                        .padding(side * 0.06)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: side * 0.17, style: .continuous))
    }
}

@available(iOS 17.0, *)
private struct SongText: View {
    let state: SharedPlayerState
    let look: WidgetLook
    let titleSize: CGFloat
    var titleLines = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(state.title)
                .font(.system(size: titleSize, weight: .bold, design: .rounded))
                .foregroundColor(look.text)
                .lineLimit(titleLines)
                .minimumScaleFactor(titleLines > 1 ? 1 : 0.85)
            if !state.artist.isEmpty {
                Text(state.artist)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(look.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .id(state.trackID ?? "")
        .transition(.push(from: .trailing).combined(with: .opacity))
    }
}

/// Полоска песни: пока звучит, iOS двигает её сама
@available(iOS 17.0, *)
private struct SongProgress: View {
    let state: SharedPlayerState
    let look: WidgetLook

    var body: some View {
        Group {
            if state.isLive {
                Label("Прямой эфир", systemImage: "dot.radiowaves.left.and.right")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(look.isTinted ? look.text : look.accent)
            } else if let start = state.startedAt, let end = state.endsAt, start < end {
                ProgressView(timerInterval: start...end, countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() })
            } else if state.duration > 0 {
                ProgressView(value: min(max(state.position / state.duration, 0), 1))
            }
        }
        .progressViewStyle(.linear)
        .tint(look.isTinted ? look.text : look.accent)
        .accessibilityHidden(true)
    }
}

@available(iOS 17.0, *)
private struct PlayToggle: View {
    let state: SharedPlayerState
    let look: WidgetLook
    let side: CGFloat

    var body: some View {
        Toggle(isOn: state.isPlaying, intent: TogglePlayPauseIntent()) {
            Text(state.isPlaying ? "Пауза" : "Играть")
        }
        .toggleStyle(IconToggleStyle(on: "pause.fill", off: "play.fill", size: side * 0.42, onColor: look.onAccent, offColor: look.onAccent, disc: (side, look.accent)))
        .accessibilityLabel(state.isPlaying ? "Пауза" : "Играть")
    }
}

/// Shazam: пока слушает — волна на акценте, а нажатие отменяет
@available(iOS 17.0, *)
private struct ShazamButton: View {
    let entry: PlayerEntry
    let look: WidgetLook
    let side: CGFloat

    var body: some View {
        ShazamToggle(entry: entry) { isOn, since, until in
            if isOn {
                SoundBars(count: 4, height: side * 0.42, since: since, until: until)
                    .foregroundColor(look.onAccent)
                    .frame(width: side, height: side)
                    .background(Circle().fill(look.accent))
                    .contentShape(Circle())
            } else {
                RoundIcon(icon: "shazam.logo.fill", side: side, color: look.isTinted ? look.text : look.accent, fill: look.fill, scale: 0.58)
            }
        }
    }
}

/// Переключатель, а не кнопка: его второй вид iOS рисует заранее и показывает, как только нажали, — не дожидаясь,
/// пока приложение запустится и включит микрофон. `draw`: слушает ли и от какого до какого мгновения идёт волна
@available(iOS 17.0, *)
private struct ShazamToggle<Look: View>: View {
    let entry: PlayerEntry
    @ViewBuilder let draw: (Bool, Date, Date) -> Look

    var body: some View {
        Group {
            if entry.state.listensUntil != nil {
                Toggle(isOn: true, intent: CancelShazamIntent()) { Text("Не слушать") }
                    .accessibilityLabel("Не слушать")
            } else {
                Toggle(isOn: false, intent: RecognizeSongIntent()) { Text("Узнать песню") }
                    .accessibilityLabel("Узнать песню")
            }
        }
        .toggleStyle(Style(until: entry.state.listensUntil, date: entry.date, draw: draw))
    }

    private struct Style: ToggleStyle {
        let until: Date?
        let date: Date
        let draw: (Bool, Date, Date) -> Look

        func makeBody(configuration: Configuration) -> some View {
            // Нажали только что, и когда Shazam перестанет слушать, виджет ещё не знает: волна пока идёт сама по себе
            ZStack { draw(configuration.isOn, until.map { $0 - 20 } ?? date, until ?? date + 24 * 3600) }
                .transition(.scale(scale: 0.7).combined(with: .opacity))
        }
    }
}

/// ♥ показанной песни. В прямом эфире в избранное идёт песня, которая сейчас звучит, — её ищет приложение
@available(iOS 17.0, *)
private struct FavoriteToggle: View {
    let state: SharedPlayerState
    let look: WidgetLook
    let place: IconPlace

    var body: some View {
        if let id = state.trackID {
            Group {
                if state.isLive {
                    Toggle(isOn: false, intent: LikeSongIntent()) { Text("Нравится") }
                } else {
                    Toggle(isOn: state.isFavorite, intent: FavoriteIntent(trackID: id, removesMark: state.isFavorite)) { Text("Нравится") }
                }
            }
            .toggleStyle(IconToggleStyle(on: "heart.fill", off: "heart", onColor: look.isTinted ? look.text : look.accent, offColor: look.text, place: place))
            .accessibilityLabel(state.isFavorite ? "Убрать из избранного" : "Нравится")
        }
    }
}

/// 👎 показанной песни; у отмеченной снимает отметку
@available(iOS 17.0, *)
private struct DislikeToggle: View {
    let state: SharedPlayerState
    let look: WidgetLook
    let place: IconPlace

    var body: some View {
        if let id = state.trackID, state.canDislike {
            Toggle(isOn: state.isDisliked, intent: DislikeIntent(trackID: id, removesMark: state.isDisliked)) { Text("Не нравится") }
                .toggleStyle(IconToggleStyle(on: "hand.thumbsdown.fill", off: "hand.thumbsdown", size: 17, onColor: look.text, offColor: look.text, place: place))
                .accessibilityLabel(state.isDisliked ? "Снять отметку «не нравится»" : "Не нравится")
        } else {
            // Остальные кнопки в ряду остаются на своих местах
            Color.clear.frame(maxWidth: place.width ?? .infinity, maxHeight: 1)
        }
    }
}

// MARK: - Экран блокировки

@available(iOS 17.0, *)
private struct LockScreenPlayer: View {
    let state: SharedPlayerState

    var body: some View {
        // Четыре кнопки рядом с названием не помещаются — они под ним, во всю ширину
        VStack(alignment: .leading, spacing: 3) {
            VStack(alignment: .leading, spacing: 1) {
                Text(state.title)
                    .font(.system(size: 13, weight: .bold))
                Text(state.artist)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .id(state.trackID ?? "")
            .transition(.push(from: .trailing))

            HStack(spacing: 0) {
                Button(intent: SkipPreviousIntent()) { icon("backward.fill") }
                    .accessibilityLabel("Предыдущая песня")
                Button(intent: TogglePlayPauseIntent()) { icon(state.isPlaying ? "pause.fill" : "play.fill", size: 17) }
                    .accessibilityLabel(state.isPlaying ? "Пауза" : "Играть")
                Button(intent: SkipNextIntent()) { icon("forward.fill") }
                    .accessibilityLabel("Следующая песня")
                if let id = state.trackID, state.canDislike {
                    Button(intent: DislikeIntent(trackID: id, removesMark: state.isDisliked)) {
                        icon(state.isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown", size: 15)
                    }
                    .accessibilityLabel(state.isDisliked ? "Снять отметку «не нравится»" : "Не нравится")
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 2)
    }

    /// Кнопка занимает всю свою четверть ширины: по одному значку на экране блокировки трудно попасть
    private func icon(_ name: String, size: CGFloat = 14) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .bold))
            .contentTransition(.symbolEffect(.replace))
            .frame(maxWidth: .infinity, minHeight: 28)
            .contentShape(Rectangle())
    }
}

@available(iOS 17.0, *)
private struct LockScreenPlayButton: View {
    let state: SharedPlayerState

    var body: some View {
        Button(intent: TogglePlayPauseIntent()) {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state.isPlaying ? "Пауза" : "Играть")
    }
}

// MARK: - iOS 16

/// До iOS 17 кнопок у виджетов нет: показываем, что играет, а нажатие открывает плеер
private struct PlayerWithoutButtons: View {
    let entry: PlayerEntry
    let look: WidgetLook
    let family: WidgetFamily

    var body: some View {
        switch family {
        case .accessoryCircular:
            Image(systemName: "music.note")
                .font(.system(size: 20, weight: .bold))
        case .accessoryRectangular:
            text(size: 13, color: .primary, secondary: .secondary)
        default:
            VStack(alignment: .leading, spacing: 10) {
                WidgetCover(image: entry.cover, seed: entry.state.coverSeed, title: entry.state.title, side: 64)
                text(size: 15, color: look.text, secondary: look.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(look.background)
        }
    }

    private func text(size: CGFloat, color: Color, secondary: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.state.title)
                .font(.system(size: size, weight: .bold))
                .foregroundColor(color)
            Text(entry.state.artist)
                .font(.system(size: size - 2))
                .foregroundColor(secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
