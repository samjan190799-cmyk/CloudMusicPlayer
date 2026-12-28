import SwiftUI

/// Скачанная музыка: активные загрузки, занятое место и список файлов
struct DownloadsView: View {
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @Environment(\.accent) private var accent

    @State private var showDeleteAll = false

    private var totalSize: Int64 {
        downloads.localTracks.reduce(Int64(0)) { $0 + $1.size }
    }

    private var sortedTracks: [LocalTrack] {
        downloads.localTracks.sorted { $0.addedAt > $1.addedAt }
    }

    var body: some View {
        let tracks = sortedTracks
        let queue = tracks.map { $0.toPlayerTrack() }

        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                storageCard
                    .padding(.horizontal, Metrics.screenPadding)

                DownloadsProgress()

                if !tracks.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Скачанное")
                        PlayShuffleButtons {
                            AudioPlayerManager.shared.playInOrder(queue)
                        } onShuffle: {
                            AudioPlayerManager.shared.playShuffled(queue)
                        }
                        .padding(.horizontal, Metrics.screenPadding)

                        LazyVStack(spacing: 2) {
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                                row(track, playerTrack: queue[index]) {
                                    TrackActions.playOrToggle(queue[index], in: queue)
                                }
                            }
                        }
                        .padding(.horizontal, Metrics.screenPadding)
                    }
                }

                ElsewhereSongs()
                    .padding(.horizontal, Metrics.screenPadding)
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .appNavigationBar(title: "Скачанное")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !downloads.localTracks.isEmpty {
                    Menu {
                        Button(role: .destructive) {
                            showDeleteAll = true
                        } label: {
                            Label("Удалить всё скачанное", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
            }
        }
        .confirmationDialog("Удалить всю скачанную музыку?", isPresented: $showDeleteAll, titleVisibility: .visible) {
            Button("Удалить \(Formatters.tracks(downloads.localTracks.count))", role: .destructive) {
                let ids = downloads.localTracks.map { $0.id }
                ids.forEach { downloads.deleteTrack(trackId: $0) }
                AppRouter.shared.showToast("Скачанное удалено", icon: "trash.fill")
            }
        } message: {
            Text("Освободится \(Formatters.bytes(totalSize)). Плейлисты и избранное сохранятся.")
        }
    }

    // MARK: - Хранилище

    private var storageCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "internaldrive.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(accent)
                .frame(width: 48, height: 48)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.15)))
            VStack(alignment: .leading, spacing: 3) {
                Text(Formatters.bytes(totalSize))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(Palette.textPrimary)
                Text("\(Formatters.tracks(downloads.localTracks.count)) доступно офлайн")
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textSecondary)
            }
            Spacer()
        }
        .padding(14)
        .cardBackground()
    }

    // MARK: - Строки

    private func row(_ track: LocalTrack, playerTrack: PlayerTrack, onPlay: @escaping () -> Void) -> some View {
        let display = track.display
        let delete = {
            withAnimation {
                downloads.deleteTrack(trackId: track.id)
            }
        }

        return Button(action: onPlay) {
            TrackRow(
                artwork: track.artworkKey,
                title: display.title,
                subtitle: "\(display.artist) · \(Formatters.bytes(track.size))",
                isCurrent: status.isCurrent(track.id),
                isPlaying: status.isPlayingTrack(track.id),
                song: track
            ) {
                Menu {
                    TrackMenuItems(track: playerTrack, onDelete: delete)
                } label: {
                    MoreMenuLabel()
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            TrackMenuItems(track: playerTrack, onDelete: delete)
        }
    }
}

// MARK: - Ход загрузки

/// Что сейчас качается и что скачать не вышло; если не скачано вообще ничего — подсказка, как это сделать.
/// Отдельный вид, потому что проценты меняются много раз в секунду: перерисовывается он, а не вся медиатека
struct DownloadsProgress: View {
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var appleMusic = AppleSongPlayback.shared
    @Environment(\.accent) private var accent

    /// Строка списка; `progress == nil` — песня не скачалась
    private struct Item: Identifiable {
        let id: String
        let title: String
        let detail: String
        var progress: Double? = nil
        var retry: (() -> Void)? = nil
        let remove: () -> Void
    }

    /// Больше строк сразу не показываем: альбом на 30 песен увёл бы уже скачанное далеко вниз
    private static let visibleRows = 5

    var body: some View {
        let active = activeItems
        let failed = failedItems
        let batch = downloads.batch

        if !active.isEmpty {
            list(
                active,
                title: "Скачивается",
                subtitle: (batch.total > 1 ? "Скачано \(batch.done) из \(batch.total) · идёт" : "Идёт") + ", пока приложение открыто",
                actionTitle: "Отменить все",
                action: TrackActions.cancelAllDownloads
            )
        }

        if !failed.isEmpty {
            list(failed, title: "Не скачалось", subtitle: nil, actionTitle: "Повторить все") {
                failed.forEach { $0.retry?() }
            }
        }

        if active.isEmpty && failed.isEmpty && downloads.localTracks.isEmpty {
            EmptyStateView(
                icon: "arrow.down.circle",
                title: "Пока ничего не скачано",
                message: "Откройте альбом и нажмите «Скачать всё» или выберите «Скачать» в меню песни. "
                    + "Кнопка «В медиатеку» только сохраняет альбом в список — он играет через интернет.",
                actionTitle: "Найти музыку"
            ) {
                AppRouter.shared.select(.search)
            }
        }
    }

    // MARK: Данные

    private var activeItems: [Item] {
        let found = downloads.activeDownloadsList.map { download -> Item in
            let display = TrackText.display(title: download.title, artist: download.artist)
            let detail = download.progress > 0 ? display.artist : "Получаем ссылку…"
            return Item(
                id: download.id,
                title: display.title,
                detail: download.isQueued ? "В очереди" : detail,
                progress: download.progress,
                remove: { downloads.cancelDownload(trackId: download.id) }
            )
        }
        let waiting = appleMusic.waitingDownloads.map { song in
            Item(
                id: song.id,
                title: song.title,
                detail: appleMusic.pairingDownloads.contains(song.id) ? "Ищем на YouTube…" : "В очереди",
                progress: 0,
                remove: { appleMusic.cancelWaitingDownload(song.id) }
            )
        }
        return found + waiting
    }

    private var failedItems: [Item] {
        let youTube = downloads.failedDownloadsList.map { failed in
            Item(
                id: failed.song.id,
                title: TrackText.display(title: failed.song.title, artist: failed.song.uploader).title,
                detail: shortReason(failed.shownReason),
                retry: { downloads.retryDownload(trackId: failed.song.id) },
                remove: { downloads.dismissFailedDownload(trackId: failed.song.id) }
            )
        }
        let apple = appleMusic.missedDownloads.map { missed in
            Item(
                id: missed.song.id,
                title: missed.song.title,
                detail: shortReason(missed.shownReason),
                retry: { appleMusic.enqueueDownloads([missed.song]) },
                remove: { appleMusic.dismissMissedDownload(missed.song.id) }
            )
        }
        return youTube + apple
    }

    /// «YouTube не ответил. Проверьте интернет…» → «YouTube не ответил»: вместо совета рядом кнопка «Повторить»
    private func shortReason(_ reason: String) -> String {
        (reason.components(separatedBy: ". ").first ?? reason).uppercasedFirstLetter
    }

    // MARK: Вид

    private func list(
        _ items: [Item],
        title: String,
        subtitle: String?,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        // Ради одной строки «и ещё 1 трек» список не сокращаем
        let visible = items.count > Self.visibleRows + 1 ? Array(items.prefix(Self.visibleRows)) : items

        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(
                title: title,
                subtitle: subtitle,
                actionTitle: items.count > 1 ? actionTitle : nil,
                actionChevron: false,
                action: action
            )

            VStack(spacing: 8) {
                ForEach(visible) { item in
                    row(item)
                }
                if visible.count < items.count {
                    Text("и ещё \(Formatters.tracks(items.count - visible.count))")
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
        }
    }

    private func row(_ item: Item) -> some View {
        HStack(spacing: 12) {
            if let progress = item.progress {
                ring(progress)
            } else {
                Image(systemName: "exclamationmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Palette.danger)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Palette.danger.opacity(0.12)))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.appRowTitle)
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(1)
                Text(item.detail)
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(item.progress == nil ? 3 : 1)
            }

            Spacer(minLength: 0)

            if let retry = item.retry {
                iconButton("arrow.clockwise", label: "Повторить", action: retry)
            }
            iconButton("xmark", label: item.progress == nil ? "Убрать из списка" : "Отменить загрузку", action: item.remove)
        }
        .padding(10)
        .cardBackground(cornerRadius: 14)
    }

    private func ring(_ progress: Double) -> some View {
        ZStack {
            Circle()
                .stroke(Palette.stroke, lineWidth: 3)
            Circle()
                .trim(from: 0, to: CGFloat(progress))
                .stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: progress)
            if progress > 0 {
                Text("\(Int(progress * 100))")
                    .font(.system(size: 11, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(Palette.textPrimary)
            } else {
                Image(systemName: "clock")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Palette.textSecondary)
            }
        }
        .frame(width: 40, height: 40)
    }

    private func iconButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(Palette.textSecondary)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Palette.surface))
        }
        .accessibilityLabel(label)
    }
}
