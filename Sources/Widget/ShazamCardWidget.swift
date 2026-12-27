import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Карточка Shazam: Dynamic Island и экран блокировки. Что на ней, решает приложение (`ShazamCard`)
@available(iOS 17.0, *)
struct ShazamCardWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShazamActivityAttributes.self) { context in
            ShazamLockScreenCard(card: ShazamCardModel(context))
        } dynamicIsland: { context in
            let card = ShazamCardModel(context)
            // Dynamic Island чёрный в любой теме
            let look = WidgetLook(.dark, accent: card.accent)

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ShazamBadge(card: card, look: look, side: 50)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    ShazamCardText(card: card, look: look)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ShazamCornerButton(card: card, look: look)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ShazamCardBottom(card: card, look: look)
                        .padding(.top, 6)
                }
            } compactLeading: {
                ShazamBadge(card: card, look: look, side: 24)
            } compactTrailing: {
                switch card.stage {
                case .listening:
                    SoundBars(count: 5, height: 18, since: card.state.startedAt, until: card.state.endsAt)
                        .foregroundColor(look.accent)
                case .found:
                    Image(systemName: card.state.isFavorite ? "heart.fill" : "checkmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(look.accent)
                case .notFound:
                    Image(systemName: "questionmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(look.secondary)
                case .again, .trouble:
                    Image(systemName: card.stage == .again ? "arrow.clockwise" : "hand.tap.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(look.accent)
                }
            } minimal: {
                ShazamBadge(card: card, look: look, side: 24)
            }
            .keylineTint(look.accent)
            .widgetURL(card.link)
        }
    }
}

@available(iOS 17.0, *)
struct ShazamCardModel {
    let state: ShazamActivityAttributes.ContentState
    let accent: SharedAccent
    let stage: ShazamActivityAttributes.ContentState.Stage

    init(_ context: ActivityViewContext<ShazamActivityAttributes>) {
        state = context.state
        accent = context.attributes.accent
        // Приложение закрылось посреди записи — сказать об этом уже некому
        stage = context.isStale && context.state.stage == .listening ? .notFound : context.state.stage
    }

    /// Мелкая строка над песней
    var status: String? {
        guard stage == .found else { return nil }
        return state.isStarting ? "Включаю…" : state.note ?? "Найдено Shazam"
    }

    var title: String {
        switch stage {
        case .listening: return "Слушаю…"
        case .found: return state.title
        case .notFound: return "Не удалось узнать"
        case .again: return "Нажмите ещё раз"
        case .trouble: return "Откройте CloudPlayer"
        }
    }

    var subtitle: String {
        switch stage {
        case .listening: return state.note ?? "Поднесите iPhone к музыке"
        case .found: return state.artist
        case .notFound: return state.note ?? "Поднесите iPhone ближе к музыке"
        case .again: return "iPhone не сразу дал микрофон"
        case .trouble: return state.note ?? "Там Shazam начнёт слушать"
        }
    }

    var link: URL {
        (stage == .trouble ? AppLink.listen : .shazam).url
    }

    /// Не крупнее, чем нужно: картинку больше места, отведённого карточке, iOS может не показать вовсе
    func cover(side: CGFloat) -> UIImage? {
        guard state.hasCover else { return nil }
        let shared = SharedStore.load(SharedCover.self, from: .shazamCover)
        let data = shared.flatMap { $0.id == state.recordID ? $0.image : nil } ?? state.cover
        return data.flatMap { UIImage(data: $0) }?.preparingThumbnail(of: CGSize(width: side * 3, height: side * 3))
    }
}

// MARK: - Экран блокировки

@available(iOS 17.0, *)
private struct ShazamLockScreenCard: View {
    let card: ShazamCardModel

    var body: some View {
        // Тёмная в любой теме, как и Dynamic Island: iOS иногда кладёт под текст тёмной темы фон светлой, и белых букв
        // на нём не видно (https://developer.apple.com/forums/thread/849205)
        let look = WidgetLook(.dark, accent: card.accent)

        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ShazamBadge(card: card, look: look, side: 56)
                ShazamCardText(card: card, look: look)
                Spacer(minLength: 0)
                ShazamCornerButton(card: card, look: look)
            }
            ShazamCardBottom(card: card, look: look)
        }
        .padding(14)
        .environment(\.colorScheme, .dark)
        .activityBackgroundTint(look.background)
        .activitySystemActionForegroundColor(look.text)
        .widgetURL(card.link)
    }
}

// MARK: - Части

/// Знак Shazam, вокруг которого убывает время, или обложка найденной песни
@available(iOS 17.0, *)
private struct ShazamBadge: View {
    let card: ShazamCardModel
    let look: WidgetLook
    let side: CGFloat

    var body: some View {
        ZStack {
            switch card.stage {
            case .listening:
                let start = card.state.startedAt
                ProgressView(timerInterval: start...max(start, card.state.endsAt), countsDown: true, label: { EmptyView() }, currentValueLabel: { EmptyView() })
                    .progressViewStyle(.circular)
                    .tint(look.accent)
                logo(look.accent, scale: 0.62)
                    .symbolEffect(.pulse, options: .repeating)
            case .found:
                WidgetCover(image: card.cover(side: side), seed: "shazam:" + (card.state.recordID ?? ""), title: card.state.title, side: side)
                    .transition(.blurReplace)
            case .notFound, .again, .trouble:
                logo(card.stage == .notFound ? look.secondary : look.accent, scale: 0.8)
                    .transition(.blurReplace)
            }
        }
        .frame(width: side, height: side)
    }

    private func logo(_ color: Color, scale: CGFloat) -> some View {
        Image(systemName: "shazam.logo.fill")
            .font(.system(size: side * scale))
            .foregroundStyle(color)
    }
}

@available(iOS 17.0, *)
private struct ShazamCardText: View {
    let card: ShazamCardModel
    let look: WidgetLook

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let status = card.status {
                Text(status)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(look.accent)
                    .contentTransition(.opacity)
            }
            Text(card.title)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(look.text)
                .minimumScaleFactor(0.8)
            if !card.subtitle.isEmpty {
                Text(card.subtitle)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(look.secondary)
                    .minimumScaleFactor(0.85)
                    .contentTransition(.opacity)
            }
        }
        .lineLimit(1)
        .id(card.stage)
        .transition(.push(from: .bottom).combined(with: .opacity))
    }
}

/// Правый верхний угол: пока слушает — «Отмена», у найденной песни — ♥
@available(iOS 17.0, *)
private struct ShazamCornerButton: View {
    let card: ShazamCardModel
    let look: WidgetLook

    var body: some View {
        switch card.stage {
        case .listening:
            Button(intent: CancelShazamIntent()) {
                RoundIcon(icon: "xmark", side: 38, color: look.text, fill: look.fill, scale: 0.38)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Отмена")
        case .found:
            Toggle(isOn: card.state.isFavorite, intent: LikeFoundSongIntent(recordID: card.state.recordID ?? "")) {
                Text("Нравится")
            }
            .toggleStyle(IconToggleStyle(on: "heart.fill", off: "heart", size: 19, onColor: look.accent, offColor: look.text, disc: (42, look.fill)))
            .accessibilityLabel(card.state.isFavorite ? "Убрать из избранного" : "Нравится")
        case .notFound, .again, .trouble:
            EmptyView()
        }
    }
}

/// Низ карточки: волна, а когда слушать закончили — кнопки
@available(iOS 17.0, *)
private struct ShazamCardBottom: View {
    let card: ShazamCardModel
    let look: WidgetLook

    var body: some View {
        switch card.stage {
        case .listening:
            SoundBars(count: 21, height: 36, since: card.state.startedAt, until: card.state.endsAt)
                .foregroundColor(look.accent)
                .frame(maxWidth: .infinity, minHeight: 40)
                .transition(.opacity)
        case .found:
            HStack(spacing: 10) {
                Button(intent: PlayFoundSongIntent(recordID: card.state.recordID ?? "")) {
                    CapsuleLabel(title: card.state.isStarting ? "Включаю…" : "Слушать", icon: "play.fill", color: look.onAccent, fill: look.accent)
                }
                again(color: look.text, fill: look.fill)
            }
            .buttonStyle(.plain)
            .transition(.push(from: .bottom))
        case .notFound, .again:
            again(color: look.onAccent, fill: look.accent)
                .buttonStyle(.plain)
                .transition(.push(from: .bottom))
        case .trouble:
            Link(destination: AppLink.listen.url) {
                CapsuleLabel(title: "Открыть", icon: "arrow.up.forward.app.fill", color: look.onAccent, fill: look.accent)
            }
            .transition(.push(from: .bottom))
        }
    }

    private func again(color: Color, fill: Color) -> some View {
        Button(intent: RecognizeSongIntent()) {
            CapsuleLabel(title: "Ещё раз", icon: "arrow.clockwise", color: color, fill: fill)
        }
    }
}
