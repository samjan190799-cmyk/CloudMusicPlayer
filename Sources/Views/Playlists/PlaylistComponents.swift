import SwiftUI

// MARK: - Карточка плейлиста

struct PlaylistCard: View {
    let playlist: Playlist
    var width: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                PlaylistArtwork(playlist: playlist, cornerRadius: 22)
                    .frame(width: width, height: width)

                LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))

                Text(playlist.name)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .shadow(color: Color.black.opacity(0.25), radius: 4, x: 0, y: 1)
                    .padding(12)
            }
            .frame(width: width, height: width)
            .shadow(color: Palette.shadow, radius: 12, x: 0, y: 6)

            Text(Formatters.tracks(playlist.tracks.count))
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Palette.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Плитка «Новый плейлист»
struct NewPlaylistCard: View {
    var width: CGFloat = 150
    @Environment(\.accent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 10) {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(accent))
                Text("Новый плейлист")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(Palette.textPrimary)
            }
            .frame(width: width, height: width)
            .glass(cornerRadius: 22)

            Text("Соберите свою историю")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Palette.textTertiary)
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Создание плейлиста

struct CreatePlaylistAlert: ViewModifier {
    @Binding var isPresented: Bool
    var onCreated: ((Playlist) -> Void)? = nil

    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert("Новый плейлист", isPresented: $isPresented) {
                TextField("Название", text: $name)
                Button("Отмена", role: .cancel) {
                    name = ""
                }
                Button("Создать") {
                    create()
                }
            } message: {
                Text("Придумайте название для плейлиста")
            }
    }

    private func create() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        name = ""
        guard !trimmed.isEmpty else { return }
        let manager = PlaylistManager.shared
        manager.createPlaylist(name: trimmed)
        HapticManager.shared.triggerNotification(type: .success)
        AppRouter.shared.showToast("Плейлист «\(trimmed)» создан", icon: "music.note.list")
        if let created = manager.playlists.last {
            onCreated?(created)
        }
    }
}

extension View {
    func createPlaylistAlert(isPresented: Binding<Bool>, onCreated: ((Playlist) -> Void)? = nil) -> some View {
        modifier(CreatePlaylistAlert(isPresented: isPresented, onCreated: onCreated))
    }
}
