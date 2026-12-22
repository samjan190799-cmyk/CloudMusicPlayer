import SwiftUI
import PhotosUI

/// Экран просмотра деталей плейлиста
struct PlaylistDetailView: View {
    let playlist: Playlist
    
    @ObservedObject var playlistManager = PlaylistManager.shared
    @ObservedObject var playerManager = AudioPlayerManager.shared
    @Environment(\.dismiss) var dismiss
    
    @State private var selectedPhotoItem: PhotosPickerItem? = nil
    
    // Получаем актуальный плейлист из менеджера
    var currentPlaylist: Playlist {
        playlistManager.playlists.first(where: { $0.id == playlist.id }) ?? playlist
    }
    
    var body: some View {
        ZStack {
            // Обсидиановый фон
            AmbientBackgroundView()
            .ignoresSafeArea()
            
            VStack(spacing: 0) {
                // Заголовок и инфо о плейлисте
                playlistHeaderView
                
                if currentPlaylist.tracks.isEmpty {
                    Spacer()
                    emptyStateCard
                    Spacer()
                } else {
                    tracksListView
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
        .onChange(of: selectedPhotoItem) { newItem in
            Task {
                if let data = try? await newItem?.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    await MainActor.run {
                        playlistManager.setCoverImage(image, for: currentPlaylist.id)
                        HapticManager.shared.triggerNotification(type: .success)
                    }
                }
            }
        }
    }

    // MARK: - Хедер Плейлиста

    private var playlistHeaderView: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                // Фоновое размытое свечение
                Circle()
                    .fill(LinearGradient(
                        colors: [Color.white.opacity(0.12), Color.white.opacity(0.02)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                    .frame(width: 150, height: 150)
                    .blur(radius: 30)
                    .opacity(0.4)
                
                // Отображение обложки плейлиста
                Group {
                    if let coverURL = currentPlaylist.coverURL,
                       let uiImage = UIImage(contentsOfFile: coverURL.path) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 130, height: 130)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(LinearGradient(
                                    colors: currentPlaylist.id == PlaylistManager.favoritesUUID
                                        ? [Color(white: 0.34), Color(white: 0.10)]
                                        : [Color(white: 0.22), Color(white: 0.06)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ))
                                .frame(width: 130, height: 130)
                            
                            Image(systemName: currentPlaylist.id == PlaylistManager.favoritesUUID ? "heart.fill" : "music.note.list")
                                .font(.system(size: 48, weight: .light))
                                .foregroundColor(.white.opacity(0.85))
                        }
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.2), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.35), radius: 12, x: 0, y: 6)

                // Кнопка выбора фото
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    ZStack {
                        Circle()
                            .fill(Color.black.opacity(0.75))
                            .frame(width: 36, height: 36)
                        
                        Image(systemName: "camera.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                    }
                    .overlay(
                        Circle().stroke(Color.white.opacity(0.2), lineWidth: 1)
                    )
                }
                .offset(x: 6, y: 6)
            }
            .padding(.top, 12)
            
            VStack(spacing: 4) {
                Text(currentPlaylist.name)
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                
                Text(TrackFormat.tracksCount(currentPlaylist.tracks.count))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(AppTheme.textMuted)
            }
            
            // Кнопка "Воспроизвести всё"
            if !currentPlaylist.tracks.isEmpty {
                Button(action: {
                    HapticManager.shared.triggerImpact(style: .medium)
                    playAll()
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 14, weight: .bold))
                        Text("Воспроизвести всё")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 32)
                    .padding(.vertical, 12)
                    .background(
                        LinearGradient(
                            colors: [Color.white, Color(white: 0.86)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .clipShape(Capsule())
                    .shadow(color: Color.white.opacity(0.35), radius: 8)
                }
                .buttonStyle(SpringScaleButtonStyle())
                .padding(.top, 4)
            }
        }
        .padding(.bottom, 16)
    }

    // MARK: - Пустое Состояние

    private var emptyStateCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "music.note")
                .font(.system(size: 44))
                .foregroundColor(AppTheme.textMuted)
            
            Text("Плейлист пуст")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundColor(.white)
            
            Text("Перейдите в Медиатеку, Облако или YouTube, чтобы добавить треки.")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(AppTheme.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
        }
        .padding(28)
        .liquidGlass(cornerRadius: 24, opacity: 0.4)
        .padding(.horizontal, 24)
    }

    // MARK: - Список Треков Плейлиста

    private var tracksListView: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 10) {
                ForEach(currentPlaylist.tracks) { playlistTrack in
                    let isCurrent = playerManager.currentTrack?.id == playlistTrack.id
                    let isPlayingThis = isCurrent && playerManager.playbackState == .playing
                    
                    TrackListRow(
                        trackId: playlistTrack.id,
                        title: playlistTrack.title,
                        subtitle: playlistTrack.artist,
                        sourceName: playlistTrack.sourceName,
                        coverURL: playlistTrack.localCoverURL,
                        duration: playlistTrack.duration,
                        isCurrent: isCurrent,
                        isPlaying: isPlayingThis,
                        onTap: {
                            HapticManager.shared.triggerSelection()
                            playTrack(playlistTrack)
                        }
                    ) {
                        Button(action: {
                            HapticManager.shared.triggerSelection()
                            playlistManager.removeTrack(trackId: playlistTrack.id, from: currentPlaylist.id)
                        }) {
                            RowIconButtonLabel(systemName: "minus")
                        }
                        .buttonStyle(SpringScaleButtonStyle())
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }
    
    /// Воспроизведение конкретного трека
    private func playTrack(_ track: PlaylistTrack) {
        let playerTrack = track.toPlayerTrack()
        let queue = currentPlaylist.tracks.map { $0.toPlayerTrack() }
        playerManager.play(track: playerTrack, in: queue)
    }
    
    /// Воспроизведение всего плейлиста сначала
    private func playAll() {
        guard let first = currentPlaylist.tracks.first else { return }
        playTrack(first)
    }
}
