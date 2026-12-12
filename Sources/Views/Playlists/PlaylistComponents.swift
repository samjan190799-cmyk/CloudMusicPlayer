import SwiftUI

// MARK: - Карточка плейлиста

struct PlaylistCard: View {
    let playlist: Playlist
    var width: CGFloat = 148

    private var palette: ArtworkPalette {
        if playlist.id == PlaylistManager.favoritesUUID {
            return ArtworkPalette.from(UIColor(red: 0.95, green: 0.42, blue: 0.52, alpha: 1))
        }
        return ArtworkPalette.fallback(seed: playlist.id.uuidString)
    }

    var body: some View {
        let inset: CGFloat = 7

        VStack(alignment: .leading, spacing: 9) {
            PlaylistArtwork(playlist: playlist, cornerRadius: 11)
                .frame(width: width - inset * 2, height: width - inset * 2)

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(1)
                Text(Formatters.tracks(playlist.tracks.count))
                    .font(.system(size: 12.5))
                    .foregroundColor(palette.ink.opacity(0.66))
                    .lineLimit(1)
            }
            .padding(.horizontal, 3)
            .padding(.bottom, 3)
        }
        .padding(inset)
        .frame(width: width, alignment: .leading)
        .sleeveBackground(palette, cornerRadius: 17)
        .contentShape(Rectangle())
    }
}

/// Плитка «Новый плейлист»
struct NewPlaylistCard: View {
    var width: CGFloat = 148
    @Environment(\.accent) private var accent

    var body: some View {
        let inset: CGFloat = 7

        VStack(alignment: .leading, spacing: 9) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .foregroundColor(Palette.textTertiary)
                .frame(width: width - inset * 2, height: width - inset * 2)
                .overlay(
                    Image(systemName: "plus")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundColor(accent)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text("Новый плейлист")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Palette.textPrimary)
                Text("Соберите свою историю")
                    .font(.system(size: 12.5))
                    .foregroundColor(Palette.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 3)
            .padding(.bottom, 3)
        }
        .padding(inset)
        .frame(width: width, alignment: .leading)
        .sleeveBackground(nil, cornerRadius: 17)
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
