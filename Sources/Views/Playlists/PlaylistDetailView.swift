import SwiftUI
import PhotosUI

/// Страница плейлиста: обложка, «Слушать / Перемешать», треки и управление
struct PlaylistDetailView: View {
    let playlistID: UUID

    @ObservedObject private var manager = PlaylistManager.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @Environment(\.dismiss) private var dismiss

    @AppStorage(ArtworkStyle.framesKey) private var artworkFrames = true
    @State private var selectedPhoto: PhotosPickerItem? = nil
    @State private var showPhotoPicker = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showDeleteConfirm = false

    private var playlist: Playlist? {
        manager.playlists.first(where: { $0.id == playlistID })
    }

    private var isFavorites: Bool {
        playlistID == PlaylistManager.favoritesUUID
    }

    var body: some View {
        Group {
            if let playlist = playlist {
                content(playlist)
            } else {
                EmptyStateView(icon: "music.note.list", title: "Плейлист удалён", message: "Этого плейлиста больше нет.")
            }
        }
        .artworkAccent(pagePalette)
        .background(AppBackground(palette: pagePalette))
        .appNavigationBar(title: playlist?.name ?? "")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    if let playlist = playlist, !playlist.tracks.isEmpty {
                        Button {
                            TrackActions.downloadAll(playlist.tracks.map { $0.toPlayerTrack() })
                        } label: {
                            Label("Скачать всё", systemImage: "arrow.down.circle")
                        }
                    }
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label("Выбрать обложку", systemImage: "photo")
                    }
                    if !isFavorites {
                        Button {
                            renameText = playlist?.name ?? ""
                            showRename = true
                        } label: {
                            Label("Переименовать", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Label("Удалить плейлист", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 17, weight: .semibold))
                }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhoto, matching: .images)
        .onChange(of: selectedPhoto) { item in
            guard let item = item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    await MainActor.run {
                        manager.setCoverImage(image, for: playlistID)
                        HapticManager.shared.triggerNotification(type: .success)
                    }
                }
                await MainActor.run {
                    selectedPhoto = nil
                }
            }
        }
        .alert("Переименовать плейлист", isPresented: $showRename) {
            TextField("Название", text: $renameText)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") {
                manager.renamePlaylist(id: playlistID, to: renameText)
            }
        }
        .confirmationDialog("Удалить плейлист?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                manager.deletePlaylist(id: playlistID)
                dismiss()
            }
        } message: {
            Text("Треки останутся в медиатеке.")
        }
    }

    /// Свой цвет у каждого плейлиста; «Избранное» — тёплый розовый
    private var pagePalette: ArtworkPalette {
        if isFavorites {
            return ArtworkPalette.from(UIColor(red: 0.95, green: 0.42, blue: 0.52, alpha: 1))
        }
        return ArtworkPalette.fallback(seed: playlistID.uuidString)
    }

    // MARK: - Контент

    private func content(_ playlist: Playlist) -> some View {
        let queue = playlist.tracks.map { $0.toPlayerTrack() }
        let totalDuration = playlist.tracks.compactMap { $0.duration }.reduce(0, +)

        return List {
            VStack(spacing: 22) {
                VStack(spacing: 14) {
                    // Обложка в рамке с паспарту в тон плейлиста (Настройки → Обложки)
                    PlaylistArtwork(playlist: playlist, cornerRadius: artworkFrames ? 11 : 16)
                        .padding(artworkFrames ? 9 : 0)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(artworkFrames ? pagePalette.soft : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(pagePalette.accent.opacity(artworkFrames ? 0.5 : 0), lineWidth: 1)
                        )
                        .frame(width: 230, height: 230)
                        .shadow(color: pagePalette.accent.opacity(0.22), radius: 18, x: 0, y: 10)

                    VStack(spacing: 4) {
                        Eyebrow(text: isFavorites ? "Ваше избранное" : "Ваш плейлист", color: pagePalette.ink.opacity(0.8))
                        Text(playlist.name)
                            .font(.appHeroTitle)
                            .foregroundColor(Palette.textPrimary)
                            .multilineTextAlignment(.center)
                        Text(subtitle(count: playlist.tracks.count, duration: totalDuration))
                            .font(.appSubheadline)
                            .foregroundColor(Palette.textSecondary)
                    }
                }
                .padding(.top, 8)
                .padding(.horizontal, Metrics.screenPadding)

                if playlist.tracks.isEmpty {
                    EmptyStateView(
                        icon: isFavorites ? "heart" : "music.note",
                        title: isFavorites ? "Здесь будут любимые треки" : "Плейлист пуст",
                        message: isFavorites
                            ? "Нажмите ♥ в плеере или дважды коснитесь обложки, чтобы добавить трек."
                            : "Откройте меню «…» у любого трека и выберите «Добавить в плейлист».",
                        actionTitle: "Найти музыку"
                    ) {
                        AppRouter.shared.select(.search)
                    }
                } else {
                    PlayShuffleButtons {
                        AudioPlayerManager.shared.playInOrder(queue)
                    } onShuffle: {
                        AudioPlayerManager.shared.playShuffled(queue)
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, playlist.tracks.isEmpty ? 24 : 20)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if !playlist.tracks.isEmpty {
                // Зажать песню и тянуть — поменять порядок; смахнуть влево — убрать из плейлиста
                ForEach(Array(playlist.tracks.enumerated()), id: \.element.id) { index, track in
                    row(track: track, playerTrack: queue[index]) {
                        TrackActions.playOrToggle(queue[index], in: queue)
                    }
                    .listRowInsets(EdgeInsets(top: 1, leading: Metrics.screenPadding, bottom: 1, trailing: Metrics.screenPadding))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                .onMove { source, destination in
                    HapticManager.shared.triggerSelection()
                    manager.moveTracks(in: playlistID, from: source, to: destination)
                }
                .onDelete { offsets in
                    let ids = offsets.compactMap { playlist.tracks.indices.contains($0) ? playlist.tracks[$0].id : nil }
                    ids.forEach { manager.removeTrack(trackId: $0, from: playlistID) }
                }

                Color.clear
                    .frame(height: 24)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
    }

    private func subtitle(count: Int, duration: Double) -> String {
        guard duration > 0 else { return Formatters.tracks(count) }
        return "\(Formatters.tracks(count)) · \(Formatters.longDuration(duration))"
    }

    private func row(track: PlaylistTrack, playerTrack: PlayerTrack, onPlay: @escaping () -> Void) -> some View {
        let display = track.display
        let remove = {
            withAnimation {
                manager.removeTrack(trackId: track.id, from: playlistID)
            }
        }

        return Button(action: onPlay) {
            TrackRow(
                artwork: track.artworkKey,
                title: display.title,
                subtitle: display.artist,
                isCurrent: status.isCurrent(track.id),
                isPlaying: status.isPlayingTrack(track.id),
                song: track
            ) {
                Menu {
                    TrackMenuItems(
                        track: playerTrack,
                        onDownload: TrackActions.canDownload(playerTrack) ? { _ = TrackActions.download(playerTrack) } : nil,
                        onRemoveFromPlaylist: remove
                    )
                } label: {
                    MoreMenuLabel()
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            TrackMenuItems(
                track: playerTrack,
                onDownload: TrackActions.canDownload(playerTrack) ? { _ = TrackActions.download(playerTrack) } : nil,
                onRemoveFromPlaylist: remove
            )
        }
    }
}
