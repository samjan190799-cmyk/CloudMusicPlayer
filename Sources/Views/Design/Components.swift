import SwiftUI

// MARK: - Индикатор воспроизведения (три «прыгающих» столбика)

struct PlayingBars: View {
    var isAnimating: Bool
    var color: Color = .white
    var height: CGFloat = 14

    private let speeds: [Double] = [5.3, 7.1, 6.2]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isAnimating)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    let level = isAnimating ? 0.3 + 0.7 * abs(sin(time * speeds[index] + Double(index) * 1.3)) : 0.35
                    Capsule()
                        .fill(color)
                        .frame(width: 3, height: max(3, height * level))
                }
            }
            .frame(height: height, alignment: .bottom)
        }
    }
}

// MARK: - Заголовок секции

struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    /// false — действие выполняется на месте («Повторить все»), а не открывает экран
    var actionChevron = true
    var action: (() -> Void)? = nil

    @Environment(\.accent) private var accent

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.appTitle)
                    .foregroundColor(Palette.textPrimary)
                if let subtitle = subtitle {
                    Text(subtitle)
                        .font(.appCaption)
                        .foregroundColor(Palette.textTertiary)
                }
            }
            Spacer()
            if let actionTitle = actionTitle, let action = action {
                Button(action: action) {
                    HStack(spacing: 3) {
                        Text(actionTitle)
                        if actionChevron {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                    }
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundColor(accent)
                }
            }
        }
        .padding(.horizontal, Metrics.screenPadding)
    }
}

// MARK: - Строка трека

struct TrackRow<Accessory: View>: View {
    let artwork: ArtworkKey
    let title: String
    let subtitle: String
    var isCurrent: Bool
    var isPlaying: Bool
    var number: Int?
    /// Песня строки: с 👎 получает значок (`DislikeMark`)
    var song: SongIdentity?
    let accessory: Accessory

    @Environment(\.accent) private var accent
    /// Палитра обложки: играющая песня окрашена в её цвет, а не в общий акцент
    @State private var coverPalette: ArtworkPalette? = nil

    init(
        artwork: ArtworkKey,
        title: String,
        subtitle: String,
        isCurrent: Bool = false,
        isPlaying: Bool = false,
        number: Int? = nil,
        song: SongIdentity? = nil,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.artwork = artwork
        self.title = title
        self.subtitle = subtitle
        self.isCurrent = isCurrent
        self.isPlaying = isPlaying
        self.number = number
        self.song = song
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 13) {
            if let number = number {
                Text("\(number)")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(isCurrent ? accent : Palette.textTertiary)
                    .monospacedDigit()
                    .frame(width: 22)
            }

            FramedArtwork(
                artwork: artwork,
                cornerRadius: 14,
                maxPixel: 170,
                mat: 0,
                glowRadius: 8,
                glowOpacity: 0.6,
                onPalette: { coverPalette = $0 }
            ) {
                if isCurrent {
                    ZStack {
                        (coverPalette?.accent ?? accent).opacity(0.55)
                        PlayingBars(isAnimating: isPlaying, color: .white, height: 16)
                    }
                }
            }
            .frame(width: 54, height: 54)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.appRowTitle)
                    .foregroundColor(isCurrent ? (coverPalette?.ink ?? accent) : Palette.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    DislikeMark(song: song)
                    Text(subtitle)
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            accessory
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(isCurrent ? (coverPalette?.soft.opacity(0.55) ?? Palette.highlight) : Color.clear)
        )
        .padding(.horizontal, -8)
        .contentShape(Rectangle())
        .animation(.easeInOut(duration: 0.25), value: isCurrent)
    }
}

extension TrackRow where Accessory == EmptyView {
    init(
        artwork: ArtworkKey,
        title: String,
        subtitle: String,
        isCurrent: Bool = false,
        isPlaying: Bool = false,
        number: Int? = nil,
        song: SongIdentity? = nil
    ) {
        self.init(
            artwork: artwork,
            title: title,
            subtitle: subtitle,
            isCurrent: isCurrent,
            isPlaying: isPlaying,
            number: number,
            song: song
        ) {
            EmptyView()
        }
    }
}

/// Значок у песни с 👎: видно, почему очередь идёт мимо неё
struct DislikeMark: View {
    let song: SongIdentity?

    @ObservedObject private var dislikes = Dislikes.shared

    var body: some View {
        if let song = song, dislikes.contains(song) {
            Image(systemName: "hand.thumbsdown.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Palette.textTertiary)
                .accessibilityLabel("Не нравится")
        }
    }
}

/// Пункт меню у песни с 👎: снять отметку, не включая песню
struct RemoveDislikeButton: View {
    let song: SongIdentity

    @ObservedObject private var dislikes = Dislikes.shared

    var body: some View {
        if dislikes.contains(song) {
            Button {
                dislikes.remove(song)
            } label: {
                Label("Снять «не нравится»", systemImage: "hand.thumbsdown")
            }
        }
    }
}

/// Кнопка «⋮» для строк треков
struct MoreMenuLabel: View {
    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 16, weight: .bold))
            .rotationEffect(.degrees(90))
            .foregroundColor(Palette.textSecondary)
            .frame(width: 34, height: 44)
            .contentShape(Rectangle())
    }
}

// MARK: - Действия с треком (меню и контекстное меню)

struct TrackMenuItems: View {
    let track: PlayerTrack
    var onDownload: (() -> Void)? = nil
    var onRemoveFromPlaylist: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    var deleteTitle: String = "Удалить с устройства"

    @ObservedObject private var playlistManager = PlaylistManager.shared

    var body: some View {
        let isFavorite = playlistManager.isTrackFavorite(trackId: track.id)

        Button {
            AudioPlayerManager.shared.playNext(track)
            AppRouter.shared.showToast("Сыграет следующим", icon: "text.insert")
        } label: {
            Label("Играть следующим", systemImage: "text.insert")
        }

        Button {
            AudioPlayerManager.shared.addToQueue(track)
            AppRouter.shared.showToast("Добавлено в очередь", icon: "text.append")
        } label: {
            Label("В конец очереди", systemImage: "text.append")
        }

        if SimilarSeed.canSearch(track) {
            Button {
                AppRouter.shared.showSimilar(SimilarSeed(track))
            } label: {
                Label("Искать похожую", systemImage: "wand.and.stars")
            }
        }

        Divider()

        Button {
            playlistManager.toggleFavorite(track: track.toPlaylistTrack())
            HapticManager.shared.triggerImpact(style: .light)
            AppRouter.shared.showToast(isFavorite ? "Убрано из избранного" : "Добавлено в избранное", icon: isFavorite ? "heart.slash" : "heart.fill")
        } label: {
            Label(isFavorite ? "Убрать из избранного" : "В избранное", systemImage: isFavorite ? "heart.slash" : "heart")
        }

        RemoveDislikeButton(song: track)

        Button {
            AppRouter.shared.addToPlaylist(track.toPlaylistTrack())
        } label: {
            Label("Добавить в плейлист", systemImage: "text.badge.plus")
        }

        Button {
            AppRouter.shared.showStory(track)
        } label: {
            Label("История трека", systemImage: "text.book.closed")
        }

        Button {
            SongSharing.share(track)
        } label: {
            Label("Поделиться", systemImage: "square.and.arrow.up")
        }

        if let onDownload = onDownload {
            Button(action: onDownload) {
                Label("Скачать", systemImage: "arrow.down.circle")
            }
        }

        if let onRemoveFromPlaylist = onRemoveFromPlaylist {
            Divider()
            Button(role: .destructive, action: onRemoveFromPlaylist) {
                Label("Убрать из плейлиста", systemImage: "minus.circle")
            }
        }

        if let onDelete = onDelete {
            Divider()
            Button(role: .destructive, action: onDelete) {
                Label(deleteTitle, systemImage: "trash")
            }
        }
    }
}

// MARK: - Статус загрузки

struct DownloadStatusButton: View {
    let status: DownloadStatus
    let onDownload: () -> Void
    let onCancel: () -> Void

    @Environment(\.accent) private var accent

    var body: some View {
        switch status {
        case .notDownloaded:
            Button(action: onDownload) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 34, height: 44)
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("Скачать")
        case .downloading(let progress):
            Button(action: onCancel) {
                ZStack {
                    Circle()
                        .stroke(Palette.stroke, lineWidth: 2.5)
                    // Песня в очереди — пустое кольцо
                    Circle()
                        .trim(from: 0, to: progress > 0 ? CGFloat(max(progress, 0.03)) : 0)
                        .stroke(accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.2), value: progress)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(accent)
                        .frame(width: 7, height: 7)
                }
                .frame(width: 22, height: 22)
                .frame(width: 34, height: 44)
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("Отменить загрузку")
        case .downloaded:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20))
                .foregroundColor(accent)
                .frame(width: 34, height: 44)
                .accessibilityLabel("Скачано")
        case .failed:
            Button(action: onDownload) {
                Image(systemName: "exclamationmark.arrow.circlepath")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(Palette.danger)
                    .frame(width: 34, height: 44)
            }
            .accessibilityLabel("Повторить загрузку")
        }
    }
}

/// Кнопка загрузки, которая сама следит за прогрессом —
/// экран целиком не перерисовывается на каждый тик загрузки
struct LiveDownloadButton: View {
    let trackID: String
    let onDownload: () -> Void

    @ObservedObject private var downloads = DownloadManager.shared

    var body: some View {
        DownloadStatusButton(
            status: downloads.getDownloadStatus(for: trackID),
            onDownload: onDownload,
            onCancel: {
                downloads.cancelDownload(trackId: trackID)
            }
        )
    }
}

// MARK: - Кнопки под найденной песней

/// «Слушать», «В избранное», «В медиатеку», «В плейлист» — под песней, которую узнал Shazam или открыли по ссылке
struct SongButtons: View {
    let isPlaying: Bool
    let isFavorite: Bool
    let download: DownloadStatus
    let onPlay: () -> Void
    let onFavorite: () -> Void
    let onDownload: () -> Void
    let onAddToPlaylist: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button(action: onPlay) {
                    Label(isPlaying ? "Пауза" : "Слушать", systemImage: isPlaying ? "pause.fill" : "play.fill")
                }
                .buttonStyle(PrimaryCapsuleButtonStyle())

                Button(action: onFavorite) {
                    Label(isFavorite ? "В избранном" : "В избранное", systemImage: isFavorite ? "heart.fill" : "heart")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }

            HStack(spacing: 10) {
                Button(action: onDownload) {
                    libraryLabel
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
                .disabled(!canDownload)

                Button(action: onAddToPlaylist) {
                    Label("В плейлист", systemImage: "text.badge.plus")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    /// Скачанную и ту, что уже качается, второй раз не скачать
    private var canDownload: Bool {
        switch download {
        case .notDownloaded, .failed: return true
        case .downloading, .downloaded: return false
        }
    }

    /// «В медиатеку» — скачать: скачанное сразу появляется в медиатеке и играет без интернета
    @ViewBuilder
    private var libraryLabel: some View {
        switch download {
        case .downloaded:
            Label("В медиатеке", systemImage: "checkmark")
        case .downloading(let progress):
            Label("\(Int(progress * 100))%", systemImage: "arrow.down.circle")
        case .notDownloaded, .failed:
            Label("В медиатеку", systemImage: "plus")
        }
    }
}

// MARK: - Пустое состояние

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    @Environment(\.accent) private var accent

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .semibold))
                .foregroundColor(accent)
                .frame(width: 72, height: 72)
                .background(Circle().fill(accent.opacity(0.13)))
            Text(title)
                .font(.appHeadline)
                .foregroundColor(Palette.textPrimary)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.appSubheadline)
                .foregroundColor(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle = actionTitle, let action = action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryCapsuleButtonStyle())
                    .frame(maxWidth: 240)
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity)
        .glass()
        .padding(.horizontal, Metrics.screenPadding)
    }
}

// MARK: - Поле поиска

/// Стрелка в строке поиска: днём — белый кружок (яркой на экране остаётся главная кнопка), ночью — акцент
struct SearchArrow: View {
    @Environment(\.accent) private var accent
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 14, weight: .bold))
            .foregroundColor(colorScheme == .dark ? .white : Palette.textPrimary)
            .frame(width: 34, height: 34)
            .background(Circle().fill(colorScheme == .dark ? accent : Color.white))
    }
}

struct SearchField: View {
    @Binding var text: String
    var placeholder: String = "Поиск"
    /// Чтобы экран мог сам показать клавиатуру
    var focus: FocusState<Bool>.Binding? = nil
    var onSubmit: (() -> Void)? = nil

    @FocusState private var ownFocus: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Palette.textTertiary)
                .padding(.leading, 4)
            TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Palette.textTertiary))
                .font(.appBody)
                .foregroundColor(Palette.textPrimary)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused(focus ?? $ownFocus)
                .onSubmit { onSubmit?() }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(Palette.textTertiary)
                }
                .accessibilityLabel("Очистить")
            }
            Button {
                onSubmit?()
            } label: {
                SearchArrow()
            }
            .buttonStyle(PressableButtonStyle(scale: 0.9))
            .accessibilityLabel("Найти")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 48)
        .controlBackground(cornerRadius: 24)
    }
}

// MARK: - Чипы-фильтры

struct ChipButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accent) private var accent
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: {
            HapticManager.shared.triggerSelection()
            action()
        }) {
            Text(title)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundColor(isSelected ? .white : Palette.textPrimary)
                .padding(.horizontal, 15)
                .frame(height: 36)
                .background(
                    Capsule()
                        .fill(isSelected ? colorScheme.selection(accent) : Palette.highlight)
                )
                .overlay(Capsule().strokeBorder(Palette.glassEdge.opacity(isSelected ? 0 : 1), lineWidth: 0.8))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Круглая кнопка-иконка

struct CircleIconButton: View {
    let systemName: String
    var size: CGFloat = 38
    var iconSize: CGFloat = 16
    var background: Color = Palette.surfaceStrong
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundColor(Palette.textPrimary)
                .frame(width: size, height: size)
                .background(
                    Circle()
                        .fill(background)
                )
                .overlay(Circle().strokeBorder(Palette.glassEdge, lineWidth: 0.8))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.9))
    }
}

// MARK: - Кнопки «Слушать» / «Перемешать»

struct PlayShuffleButtons: View {
    let onPlay: () -> Void
    let onShuffle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                Label("Слушать", systemImage: "play.fill")
            }
            .buttonStyle(PrimaryCapsuleButtonStyle())

            Button(action: onShuffle) {
                Label("Перемешать", systemImage: "shuffle")
            }
            .buttonStyle(SecondaryCapsuleButtonStyle())
        }
    }
}

// MARK: - Карточка трека для каруселей

/// Обложка-карточка: название прямо на обложке, круглая белая кнопка ▶ в углу,
/// исполнитель — под карточкой
struct MediaCard: View {
    let artwork: ArtworkKey
    let title: String
    let subtitle: String
    var width: CGFloat = 150
    var isCurrent: Bool = false
    var isPlaying: Bool = false

    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FramedArtwork(artwork: artwork, cornerRadius: 22, maxPixel: width * 2.5) {
              ZStack(alignment: .bottom) {
                LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.5)], startPoint: .center, endPoint: .bottom)

                HStack(alignment: .bottom, spacing: 6) {
                    Text(title)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    ZStack {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 30, height: 30)
                        if isCurrent {
                            PlayingBars(isAnimating: isPlaying, color: accent, height: 12)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Color.black.opacity(0.85))
                                .offset(x: 1)
                        }
                    }
                }
                .padding(10)
              }
            }
            .frame(width: width, height: width)

            Text(subtitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(isCurrent ? accent : Palette.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Обложка плейлиста (своё фото, мозаика или градиент)

struct PlaylistArtwork: View {
    let playlist: Playlist
    var cornerRadius: CGFloat = 12

    private var isFavorites: Bool { playlist.id == PlaylistManager.favoritesUUID }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            content(side: side)
                .frame(width: side, height: side)
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    @ViewBuilder
    private func content(side: CGFloat) -> some View {
        if let coverURL = playlist.coverURL, FileManager.default.fileExists(atPath: coverURL.path) {
            ArtworkView(
                artwork: ArtworkKey(id: playlist.id.uuidString, title: playlist.name, localCoverURL: coverURL, youTubeID: nil),
                cornerRadius: 0,
                maxPixel: side * 3
            )
        } else if isFavorites {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.98, green: 0.62, blue: 0.72), Color(red: 0.62, green: 0.50, blue: 0.92)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "heart.fill")
                    .font(.system(size: side * 0.32, weight: .semibold))
                    .foregroundColor(.white)
            }
        } else if playlist.tracks.count >= 4 {
            let tiles = Array(playlist.tracks.prefix(4))
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    tile(tiles[0], side: side / 2)
                    tile(tiles[1], side: side / 2)
                }
                HStack(spacing: 0) {
                    tile(tiles[2], side: side / 2)
                    tile(tiles[3], side: side / 2)
                }
            }
        } else if let first = playlist.tracks.first {
            ArtworkView(artwork: first.artworkKey, cornerRadius: 0, maxPixel: side * 3)
        } else {
            GeneratedCover(seed: playlist.id.uuidString, title: playlist.name, symbol: "music.note.list")
        }
    }

    private func tile(_ track: PlaylistTrack, side: CGFloat) -> some View {
        ArtworkView(artwork: track.artworkKey, cornerRadius: 0, maxPixel: side * 3)
            .frame(width: side, height: side)
    }
}

// MARK: - Всплывающее уведомление

/// Сообщение вверху экрана. Кроме корня приложения нужно и листам с песнями: сообщения корня лист закрывает собой
struct ToastOverlay: View {
    @ObservedObject private var router = AppRouter.shared

    var body: some View {
        ZStack {
            if let toast = router.toast {
                VStack {
                    ToastView(toast: toast)
                        // Сообщение с кнопкой закрывает собой верх экрана — касание мимо кнопки его убирает
                        .onTapGesture { router.hideToast() }
                        .padding(.top, 8)
                        .padding(.horizontal, 12)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(toast.action != nil)
            }
        }
    }
}

struct ToastView: View {
    let toast: AppRouter.Toast

    @Environment(\.accent) private var accent

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(accent)
            Text(toast.message)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundColor(Palette.textPrimary)
                .lineLimit(toast.action == nil ? 2 : 3)
            if let action = toast.action {
                Button {
                    AppRouter.shared.runToastAction(action)
                } label: {
                    Text(action.title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(Palette.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(Capsule().fill(Palette.surfaceStrong))
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .fixedSize()
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, toast.action == nil ? 18 : 8)
        .padding(.vertical, toast.action == nil ? 12 : 4)
        .glass(cornerRadius: 24, shadow: true)
    }
}
