import SwiftUI
import MusicKit

/// Куда ведёт имя исполнителя: страница Apple Music или (без Apple Music) страница YouTube Music
enum ArtistDestination: Identifiable {
    case apple(AppleArtistItem)
    case youTube(MusicItem)

    var id: String {
        switch self {
        case .apple(let artist): return "am:" + artist.id
        case .youTube(let item): return "yt:" + item.id
        }
    }
}

/// Поиск страницы исполнителя по имени из плеера
enum ArtistResolver {
    /// «Justice & Tame Impala», «Miyagi feat. Andy Panda», «A, B x C» → отдельные имена
    static func names(in artist: String) -> [String] {
        var parts = [artist]
        for separator in [" feat. ", " feat ", " ft. ", " ft ", " featuring ", ", ", " & ", " x ", " X ", " и ", " vs. ", " vs ", " with "] {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        var seen = Set<String>()
        return parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " - Topic", with: "") }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Страница исполнителя. `appleSongID` — песня Apple Music, если известна: её исполнители берутся точно, без поиска
    static func resolve(name: String, appleSongID: String?) async -> ArtistDestination? {
        if AppleCatalog.isAvailable {
            let wanted = AppleMusicCatalog.normalized(name)
            if let songID = appleSongID,
               let song = try? await MusicCatalogResourceRequest<Song>(matching: \.id, equalTo: MusicItemID(songID)).response().items.first,
               let detailed = try? await song.with([.artists]),
               let artists = detailed.artists,
               let match = artists.first(where: { AppleMusicCatalog.normalized($0.name) == wanted })
                ?? (artists.count == 1 ? artists.first : nil) {
                return .apple(AppleArtistItem(match))
            }
            if let results = try? await AppleCatalog.search(name, limit: 10),
               let match = results.artists.first(where: { AppleMusicCatalog.normalized($0.name) == wanted }) ?? results.artists.first {
                return .apple(match)
            }
        }
        // Без Apple Music (или исполнителя там нет) — страница исполнителя YouTube Music
        if let result = await YouTubeMusicAPI.search(query: name, scope: .artists),
           let item = result.items.first(where: { $0.kind == .artist }) {
            return .youTube(item)
        }
        return nil
    }
}

/// Страница исполнителя в отдельном окне поверх плеера: внутри можно идти дальше — в альбомы и песни
struct ArtistSheet: View {
    let destination: ArtistDestination
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch destination {
                case .apple(let artist):
                    AppleArtistView(seed: artist)
                case .youTube(let item):
                    MusicArtistView(seed: item)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .accessibilityLabel("Закрыть")
                }
            }
        }
        .overlay { ToastOverlay() }
    }
}
