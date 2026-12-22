import SwiftUI

/// «Похожие на …»: песни того же исполнителя и похожих на него (из меню песни — «Искать похожую»)
struct SimilarSongsView: View {
    let seed: SimilarSeed

    @ObservedObject private var access = AppleMusicAccess.shared
    @Environment(\.accent) private var accent
    @State private var songs: [AppleSong] = []
    @State private var isLoading = true

    private var context: String { "similar:" + seed.id }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Capsule()
                    .fill(Palette.textTertiary.opacity(0.5))
                    .frame(width: 38, height: 5)
                    .padding(.top, 10)

                header

                content
            }
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .task(id: "\(seed.id)|\(access.isAuthorized)") {
            await load()
        }
    }

    // MARK: Шапка

    private var header: some View {
        VStack(spacing: 6) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 26, weight: .semibold))
                .foregroundColor(accent)
                .padding(.bottom, 4)
            Eyebrow(text: "Похожие на")
            Text(seed.title)
                .font(.appHeroTitle)
                .foregroundColor(Palette.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
            Text(seed.artist)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .padding(.horizontal, Metrics.screenPadding)
    }

    // MARK: Содержимое

    @ViewBuilder
    private var content: some View {
        if !AppleMusicCatalog.isActive {
            accessCard
        } else if isLoading {
            VStack(spacing: 12) {
                ProgressView()
                Text("Подбираем похожие песни…")
                    .font(.appBody)
                    .foregroundColor(Palette.textSecondary)
            }
            .padding(.top, 40)
        } else if songs.isEmpty {
            Text("Не нашли похожих песен для этого исполнителя")
                .font(.appBody)
                .foregroundColor(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.top, 40)
        } else {
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    Button {
                        play(at: 0)
                    } label: {
                        Label("Слушать все", systemImage: "play.fill")
                    }
                    .buttonStyle(PrimaryCapsuleButtonStyle())

                    Button {
                        let shuffled = songs.shuffled()
                        songs = shuffled
                        play(at: 0)
                    } label: {
                        Label("Вперемешку", systemImage: "shuffle")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundColor(accent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Capsule().fill(accent.opacity(0.12)))
                    }
                    .buttonStyle(PressableButtonStyle(scale: 0.97))
                }
                .padding(.horizontal, Metrics.screenPadding)

                LazyVStack(spacing: 2) {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                        AppleSongRow(song: song) {
                            play(at: index)
                        }
                        .contextMenu {
                            AppleSongMenu(song: song)
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
            }
        }
    }

    /// Без доступа к Apple Music похожих не подобрать: исполнители и их песни — из каталога Apple
    private var accessCard: some View {
        VStack(spacing: 14) {
            Text("Похожие песни подбираются по каталогу Apple Music — нужен доступ к нему. Подписка не нужна.")
                .font(.appBody)
                .foregroundColor(Palette.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                access.requestAccess()
            } label: {
                Text("Разрешить")
            }
            .buttonStyle(PrimaryCapsuleButtonStyle())
        }
        .padding(18)
        .glass(cornerRadius: 22)
        .padding(.horizontal, Metrics.screenPadding)
        .padding(.top, 12)
    }

    // MARK: Действия

    @MainActor
    private func load() async {
        guard AppleMusicCatalog.isActive else {
            isLoading = false
            return
        }
        isLoading = true
        let found = await SimilarSongs.find(for: seed)
        guard !Task.isCancelled else { return }
        songs = found
        isLoading = false
    }

    private func play(at index: Int) {
        guard songs.indices.contains(index) else { return }
        HapticManager.shared.triggerImpact(style: .light)
        AppleSongPlayback.shared.play(songs, at: index, context: context)
    }
}
