import SwiftUI
import UIKit

/// Вкладка «Ассистент»: чат, который отвечает на вопросы о музыке и собирает любые плейлисты
struct AssistantView: View {
    @ObservedObject private var assistant = MusicAssistant.shared
    @Environment(\.accent) private var accent
    @ObservedObject private var status = PlaybackStatus.shared
    @StateObject private var keyboard = KeyboardObserver()
    @State private var draft = ""
    @FocusState private var inputFocused: Bool
    @State private var showsMemory = false
    /// Из чата открыли плейлист: поле ввода там ни к чему
    @State private var showsPlaylist = false
    /// Меняется, когда из плейлиста надо вернуться к переписке
    @State private var chatNumber = 0
    @ObservedObject private var playlists = PlaylistManager.shared
    @ObservedObject private var dislikes = Dislikes.shared

    private var suggestions: [String] {
        let favorites = [
            "Собери плейлист из всего моего избранного",
            "Разложи моё избранное по плейлистам",
            "Найди новое, похожее на моё избранное"
        ]
        return (likes > 0 ? favorites : []) + [
            "Создай плейлист для дороги на 50 песен",
            "Собери плейлист для пробежки",
            "Что ты обо мне помнишь?",
            "Русский рок 2000-х",
            "Спокойная музыка для работы",
            "Лучшие песни Eminem",
            "Расскажи историю песни «Bohemian Rhapsody»"
        ]
    }

    private var likes: Int {
        playlists.playlists.first { $0.id == PlaylistManager.favoritesUUID }?.tracks.count ?? 0
    }

    var body: some View {
        // Поле ввода — под лентой, вне NavigationStack: внутри него в iOS 26 нижняя вставка
        // оказывалась под плавающим таб-баром, и поля не было видно
        VStack(spacing: 0) {
            NavigationStack {
                // Шапка на месте и в длинном чате: из неё открывается память
                VStack(spacing: 0) {
                    header
                        .padding(.vertical, 8)
                    messagesList
                        .overlay(alignment: .top) {
                            // Сообщения уходят под шапку плавно, а не обрезаются по линии
                            LinearGradient(colors: [Palette.background, Palette.background.opacity(0)], startPoint: .top, endPoint: .bottom)
                                .frame(height: 12)
                                .allowsHitTesting(false)
                        }
                }
                .background(AppBackground())
                .hiddenNavigationBar(floatingPanels: false)
                .onAppear { showsPlaylist = false }
                .onDisappear { showsPlaylist = true }
            }
            .id(chatNumber)

            if !showsPlaylist {
                inputBar
                    .padding(.bottom, keyboardLift)
            }
        }
        .animation(.easeOut(duration: 0.25), value: keyboard.height)
        .sheet(isPresented: $showsMemory) { MemoryView() }
        .onTypingRequest(in: .assistant) {
            if showsPlaylist {
                chatNumber += 1
                showsPlaylist = false
            }
            // Поле ввода появится следующим шагом
            DispatchQueue.main.async { inputFocused = true }
        }
    }

    /// Приложение держит таб-бар и мини-плеер на месте под клавиатурой, поэтому поле поднимаем сами
    private var keyboardLift: CGFloat {
        guard keyboard.height > 0 else { return 0 }
        let reserved = ContentView.floatingPanelsHeight(hasTrack: status.hasTrack) + KeyboardObserver.bottomSafeArea
        return max(0, keyboard.height - reserved)
    }

    private var messagesList: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if assistant.messages.isEmpty {
                            welcome
                        }

                        ForEach(assistant.messages) { message in
                            MessageBubble(message: message, showMemory: { showsMemory = true })
                                .id(message.id)
                        }

                        if assistant.isThinking {
                            ThinkingBubble(note: assistant.thinkingNote)
                                .id("thinking")
                        }

                        Color.clear.frame(height: 8).id("bottom")
                    }
                    .padding(.top, 12)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: assistant.messages.count) { _ in
                    withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: assistant.isThinking) { _ in
                    withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onAppear {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
                .onChange(of: keyboard.height) { height in
                    if height > 0 {
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
            }
    }

    // MARK: Шапка

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ассистент")
                    .font(.appLargeTitle)
                    .foregroundColor(Palette.textPrimary)
                Text(caption)
                    .font(.appCaption)
                    .foregroundColor(Palette.textTertiary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                showsMemory = true
            } label: {
                Image(systemName: "brain.head.profile")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Palette.textPrimary)
                    .frame(width: 44, height: 44)
                    .controlBackground(cornerRadius: 22)
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("Память")
            Menu {
                Button {
                    AppRouter.shared.select(.settings)
                } label: {
                    Label("Настройки ИИ", systemImage: "gearshape")
                }
                if !assistant.messages.isEmpty {
                    Button(role: .destructive) {
                        assistant.clear()
                    } label: {
                        Label("Очистить чат", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(Palette.textPrimary)
                    .frame(width: 44, height: 44)
                    .controlBackground(cornerRadius: 22)
            }
        }
        .padding(.horizontal, Metrics.screenPadding)
    }

    /// «Помнит 34 ♥ и 5 👎 · Gemini»
    private var caption: String {
        let counts = [likes > 0 ? "\(likes) ♥" : nil, dislikes.marks.isEmpty ? nil : "\(dislikes.marks.count) 👎"].compactMap { $0 }
        let memory = counts.isEmpty ? nil : "Помнит " + counts.joined(separator: " и ")
        return [memory, assistant.hasAI ? assistant.provider.displayName : "Без ИИ"].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Приветствие

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(LinearGradient(colors: [accent, accent.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    )
                Text("Спросите что угодно о музыке или попросите собрать плейлист — под настроение, занятие, жанр или «как вот эта песня».")
                    .font(.appBody)
                    .foregroundColor(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Знаю все ваши ♥, загрузки и плейлисты: «собери все медленные из избранного», «добавь это в мой плейлист». Скажете «создай» — сразу сохраню в медиатеку, а чего не найду, перечислю.")
                    .font(.appCaption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Помню ♥, 👎 и всё, что расскажете: «не включай этого исполнителя», «по вечерам слушаю джаз». Радио и «Моя волна» это учитывают.")
                    .font(.appCaption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Вставьте ссылку на плейлист или «Мне нравится» из Яндекс Музыки — перенесу песни в медиатеку.")
                    .font(.appCaption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !assistant.hasAI {
                    Text("Для умных ответов добавьте ключ ИИ (Gemini, ChatGPT или Claude) в Настройках → ИИ. Без ключа ассистент только ищет по Apple Music.")
                        .font(.appCaption)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(cornerRadius: 22)
            .padding(.horizontal, Metrics.screenPadding)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(suggestions, id: \.self) { suggestion in
                        Button {
                            assistant.send(suggestion)
                        } label: {
                            Text(suggestion)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Palette.textPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .controlBackground(cornerRadius: 18)
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
        }
    }

    // MARK: Ввод

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Спросите, попросите плейлист или вставьте ссылку…", text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .font(.appBody)
                .foregroundColor(Palette.textPrimary)
                .focused($inputFocused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .controlBackground(cornerRadius: 22)

            Button(action: send) {
                Image(systemName: assistant.isThinking ? "hourglass" : "arrow.up")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(canSend ? accent : Palette.disabled))
            }
            .disabled(!canSend)
            .accessibilityLabel("Отправить")
        }
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.vertical, 8)
    }

    private var canSend: Bool {
        !assistant.isThinking && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend else { return }
        let text = draft
        draft = ""
        assistant.send(text)
    }
}

// MARK: - Клавиатура

/// Высота клавиатуры на экране (0 — скрыта)
final class KeyboardObserver: ObservableObject {
    @Published private(set) var height: CGFloat = 0
    private var tokens: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let screenHeight = KeyboardObserver.screenHeight
            self?.height = frame.minY >= screenHeight ? 0 : max(0, screenHeight - frame.minY)
        })
        tokens.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
            self?.height = 0
        })
    }

    deinit {
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }

    static var screenHeight: CGFloat {
        keyWindow?.bounds.height ?? 0
    }

    /// Нижняя безопасная зона (полоска «домой»)
    static var bottomSafeArea: CGFloat {
        keyWindow?.safeAreaInsets.bottom ?? 0
    }
}

// MARK: - Сообщения

private struct MessageBubble: View {
    let message: ChatMessage
    let showMemory: () -> Void
    @Environment(\.accent) private var accent
    @ObservedObject private var assistant = MusicAssistant.shared

    var body: some View {
        VStack(alignment: message.role == .user ? .trailing : .leading, spacing: 10) {
            if !message.text.isEmpty {
                Text(message.text)
                    .font(.appBody)
                    .foregroundColor(message.role == .user ? .white : (message.isError ? Palette.danger : Palette.textPrimary))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(bubbleBackground)
                    .frame(maxWidth: 320, alignment: message.role == .user ? .trailing : .leading)
            }
            // «Запомнил: …» — нажатие открывает память, там запись можно стереть
            if let note = message.memoryNote {
                Button(action: showMemory) {
                    Label(note, systemImage: "brain.head.profile")
                        .font(.appCaption)
                        .foregroundColor(Palette.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
            }
            if message.playlist != nil {
                AssistantPlaylistCard(message: message)
            }
            // Ошибка в последнем ответе — повторить тот же вопрос
            if message.isError, message.id == assistant.messages.last?.id, !assistant.isThinking {
                Button {
                    assistant.retryLast()
                } label: {
                    Label("Повторить", systemImage: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .controlBackground(cornerRadius: 18)
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
        .padding(.horizontal, Metrics.screenPadding)
    }

    @ViewBuilder
    private var bubbleBackground: some View {
        if message.role == .user {
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(accent)
        } else {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.glassFill))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.glassEdge, lineWidth: 1))
        }
    }
}

private struct ThinkingBubble: View {
    /// Чем занят, если отвечает дольше обычного
    let note: String?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate * 3
            HStack(spacing: 6) {
                ForEach(0..<3) { index in
                    Circle()
                        .fill(Palette.textSecondary)
                        .frame(width: 8, height: 8)
                        .opacity(0.35 + 0.65 * max(0, sin(phase - Double(index) * 0.8)))
                }
                if let note = note {
                    Text(note)
                        .font(.appCaption)
                        .foregroundColor(Palette.textSecondary)
                        .padding(.leading, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .glass(cornerRadius: 20, shadow: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metrics.screenPadding)
    }
}

// MARK: - Карточка плейлиста

private struct AssistantPlaylistCard: View {
    let message: ChatMessage

    @ObservedObject private var assistant = MusicAssistant.shared
    /// Сохранённый плейлист могли удалить в медиатеке — тогда его снова можно сохранить
    @ObservedObject private var playlists = PlaylistManager.shared
    @Environment(\.accent) private var accent
    @State private var expanded = false

    /// Список длиннее открывается отдельной страницей: сотню строк внутри карточки не пролистать
    private static let rowLimit = 30

    var body: some View {
        if let playlist = message.playlist {
            let step = assistant.progress[message.id]
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    mosaic(playlist.songs)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(playlist.name)
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundColor(Palette.textPrimary)
                            .lineLimit(2)
                        if !playlist.description.isEmpty {
                            Text(playlist.description)
                                .font(.appCaption)
                                .foregroundColor(Palette.textSecondary)
                                .lineLimit(2)
                        }
                        Text(step?.line ?? (playlist.isResolved ? playlist.size : "Ищу песни…"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Palette.textTertiary)
                    }
                    Spacer(minLength: 0)
                }

                if let step = step, step.total > 0 {
                    ProgressView(value: Double(min(step.done, step.total)), total: Double(step.total))
                        .tint(accent)
                }

                if !playlist.songs.isEmpty {
                    HStack(spacing: 8) {
                        actionButton("Слушать", icon: "play.fill", filled: true) {
                            assistant.play(message)
                        }
                        actionButton("", icon: "shuffle", filled: false) {
                            assistant.play(message, shuffle: true)
                        }
                        saveButton(playlist)
                    }

                    if playlist.songs.count > Self.rowLimit {
                        NavigationLink {
                            AssistantPlaylistView(messageID: message.id)
                        } label: {
                            rowsLabel("Показать все песни", icon: "chevron.right")
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) { expanded.toggle() }
                        } label: {
                            rowsLabel(expanded ? "Скрыть песни" : "Показать песни", icon: expanded ? "chevron.up" : "chevron.down")
                        }
                        .buttonStyle(.plain)

                        if expanded {
                            VStack(spacing: 2) {
                                ForEach(Array(playlist.songs.enumerated()), id: \.element.id) { index, song in
                                    AppleSongRow(song: song, number: index + 1) {
                                        AudioPlayerManager.shared.isShuffleEnabled = false
                                        AppleSongPlayback.shared.play(playlist.songs, at: index)
                                    }
                                }
                            }
                        }
                    }
                } else if playlist.isResolved, playlist.gaps.isEmpty {
                    Text("Песни не нашлись — попробуйте сказать иначе.")
                        .font(.appCaption)
                        .foregroundColor(Palette.textSecondary)
                }

                AssistantPlaylistGaps(message: message, playlist: playlist)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(cornerRadius: 22)
            // Чат открыли заново: свои песни узнаём по медиатеке, чтобы в строках были их загрузка и ♥
            .onAppear { AppleSongPlayback.shared.adoptOwn(playlist.songs) }
        }
    }

    private func rowsLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundColor(accent)
        .contentShape(Rectangle())
    }

    private func mosaic(_ songs: [AppleSong]) -> some View {
        let covers = Array(songs.prefix(4))
        return Group {
            if covers.count >= 4 {
                VStack(spacing: 2) {
                    HStack(spacing: 2) {
                        cover(covers[0])
                        cover(covers[1])
                    }
                    HStack(spacing: 2) {
                        cover(covers[2])
                        cover(covers[3])
                    }
                }
            } else if let first = covers.first {
                ArtworkView(artwork: first.artworkKey, cornerRadius: 0, maxPixel: 300)
            } else {
                ZStack {
                    LinearGradient(colors: [accent, accent.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "sparkles")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(.white)
                }
            }
        }
        .frame(width: 76, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func cover(_ song: AppleSong) -> some View {
        ArtworkView(artwork: song.artworkKey, cornerRadius: 0, maxPixel: 160)
            .frame(width: 37, height: 37)
    }

    private func actionButton(_ title: String, icon: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            actionLabel(title, icon: icon, filled: filled)
        }
        .buttonStyle(PressableButtonStyle())
    }

    private func actionLabel(_ title: String, icon: String, filled: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            if !title.isEmpty {
                Text(title)
                    .lineLimit(1)
            }
        }
        .font(.system(size: 14, weight: .bold))
        .foregroundColor(filled ? .white : Palette.textPrimary)
        .padding(.horizontal, title.isEmpty ? 12 : 16)
        .frame(height: 38)
        .background(Capsule().fill(filled ? accent : Palette.surface))
    }

    @ViewBuilder
    private func saveButton(_ playlist: AssistantPlaylist) -> some View {
        if assistant.isSaved(playlist), let id = playlist.savedPlaylistID {
            // Нажатие открывает сам плейлист
            NavigationLink {
                PlaylistDetailView(playlistID: id)
            } label: {
                actionLabel("В медиатеке", icon: "checkmark", filled: false)
            }
            .buttonStyle(PressableButtonStyle())
        } else if assistant.stalledSaves.contains(message.id) {
            actionButton("Досохранить", icon: "arrow.clockwise", filled: false) {
                assistant.saveToLibrary(message)
            }
        } else if !(playlist.unsaved ?? []).isEmpty {
            ProgressView()
                .scaleEffect(0.8)
                .frame(width: 44, height: 38)
        } else if playlist.isResolved {
            actionButton(playlist.target == nil ? "Сохранить" : "Добавить", icon: "plus", filled: false) {
                assistant.saveToLibrary(message)
            }
        }
    }
}

/// Чего в плейлисте нет и почему: не нашлось, не искалось из-за связи, нет на YouTube
private struct AssistantPlaylistGaps: View {
    let message: ChatMessage
    let playlist: AssistantPlaylist
    /// Перечислить все песни, а не первые несколько
    var showsAll = false

    @ObservedObject private var assistant = MusicAssistant.shared
    @Environment(\.accent) private var accent

    var body: some View {
        let gaps = playlist.gaps
        if !gaps.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(gaps, id: \.title) { gap in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(gap.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Palette.textPrimary)
                        if !gap.songs.isEmpty {
                            Text(list(gap.songs))
                                .font(.appCaption)
                                .foregroundColor(Palette.textSecondary)
                                .textSelection(.enabled)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    assistant.searchAgain(message)
                } label: {
                    Label("Искать ещё раз", systemImage: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(accent)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface))
        }
    }

    private func list(_ songs: [String]) -> String {
        guard !showsAll, songs.count > 6 else { return songs.joined(separator: "\n") }
        return songs.prefix(5).joined(separator: "\n") + "\nи ещё \(songs.count - 5)"
    }
}

/// Плейлист из чата целиком
private struct AssistantPlaylistView: View {
    let messageID: UUID

    @ObservedObject private var assistant = MusicAssistant.shared

    var body: some View {
        let message = assistant.messages.first { $0.id == messageID }
        ScrollView {
            if let message = message, let playlist = message.playlist {
                VStack(spacing: 16) {
                    Text(assistant.progress[messageID]?.line ?? playlist.size)
                        .font(.appCaption)
                        .foregroundColor(Palette.textSecondary)
                    PlayShuffleButtons {
                        assistant.play(message)
                    } onShuffle: {
                        assistant.play(message, shuffle: true)
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                    AssistantPlaylistGaps(message: message, playlist: playlist, showsAll: true)
                        .padding(.horizontal, Metrics.screenPadding)
                    AppleSongList(songs: playlist.songs, numbered: true)
                }
                .padding(.vertical, 12)
            } else {
                EmptyStateView(icon: "text.bubble", title: "Чат очищен", message: "Плейлиста в нём больше нет.")
            }
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .appNavigationBar(title: message?.playlist?.name ?? "")
    }
}

private extension AssistantPlaylist {
    /// «30 треков · 1 ч 52 мин»
    var size: String {
        let seconds = songs.reduce(0) { $0 + $1.durationSeconds }
        return [Formatters.tracks(songs.count), seconds > 0 ? Formatters.longDuration(Double(seconds)) : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
