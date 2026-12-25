import Foundation

/// Песня, для которой ищем похожие («Искать похожую» в меню песни)
struct SimilarSeed: Identifiable, Equatable {
    let title: String
    let artist: String

    var id: String { WaveBuilder.songKey(artist: artist, title: title) }

    init(title: String, artist: String) {
        self.title = title
        self.artist = artist
    }

    init(_ track: PlayerTrack) {
        let display = track.display
        self.init(title: display.title, artist: display.artist)
    }

    init(_ song: AppleSong) {
        self.init(title: song.title, artist: song.artist)
    }

    /// Похожие ищутся по исполнителю: у эфира радио, аудиокниг и песен без исполнителя искать не по чему
    static func canSearch(_ track: PlayerTrack) -> Bool {
        guard !LiveRadio.isLive(track), track.sourceName != "Аудиокниги" else { return false }
        return canSearch(artist: track.display.artist)
    }

    static func canSearch(artist: String) -> Bool {
        !WaveBuilder.placeholderArtists.contains(WaveBuilder.artistKey(artist))
    }
}

/// «Искать похожую»: песни того же исполнителя и похожих на него исполнителей — из Apple Music
/// (похожие исполнители и их популярные песни, как у «Моей волны»); звук — из YouTube, как у всего каталога
enum SimilarSongs {
    /// Сколько похожих исполнителей берём (Apple отдаёт их по близости — первые самые похожие)
    private static let artistLimit = 12
    /// Сколько песен каждого исполнителя
    private static let perArtist = 4

    static func find(for seed: SimilarSeed) async -> [AppleSong] {
        guard AppleMusicCatalog.isActive, SimilarSeed.canSearch(artist: seed.artist) else { return [] }
        let catalog = WaveCatalog.shared
        let key = WaveBuilder.artistKey(seed.artist)
        let name = WaveBuilder.primaryArtist(seed.artist)
        guard let artistID = await catalog.artistID(for: WaveSeed(key: key, name: name, appleID: nil, weight: 1)),
              let view = await catalog.view(artistID: artistID) else { return [] }

        var seenArtists: Set<String> = [artistID]
        let similar = Array(view.similar.filter { seenArtists.insert($0.id).inserted }.prefix(artistLimit))

        var byIndex: [Int: [AppleSong]] = [:]
        await withTaskGroup(of: (Int, [AppleSong]).self) { group in
            for (index, artist) in similar.enumerated() {
                group.addTask {
                    let songs = await catalog.view(artistID: artist.id)?.topSongs.map { $0.song } ?? []
                    return (index, songs)
                }
            }
            for await (index, songs) in group {
                byIndex[index] = songs
            }
        }
        let columns = (0..<similar.count).compactMap { byIndex[$0] }.filter { !$0.isEmpty }
        let own = view.topSongs.map { $0.song }

        // По кругу: песня самого исполнителя, затем по одной у каждого похожего (ближайшие — первыми);
        // потом вторые песни, третьи… Сама песня и её версии (одно название) — не повторяются
        var taken: Set<String> = [seed.id]
        var result: [AppleSong] = []
        func add(_ song: AppleSong) {
            // Фильтр содержания (Настройки): без Explicit и без сатанинского; песни с 👎 не предлагаем
            guard ContentFilter.allows(song), !Dislikes.shared.contains(song) else { return }
            if taken.insert(WaveBuilder.songKey(artist: song.artist, title: song.title)).inserted {
                result.append(song)
            }
        }
        var ownLeft = own[...]
        for round in 0..<perArtist {
            while let song = ownLeft.popFirst() {
                let before = result.count
                add(song)
                if result.count > before { break }
            }
            for column in columns where round < column.count {
                add(column[round])
            }
        }
        return result
    }
}
