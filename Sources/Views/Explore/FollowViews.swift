import SwiftUI

/// «Подписаться» на исполнителя Apple Music (уведомления о новых релизах)
struct FollowArtistButton: View {
    let artist: AppleArtistItem

    @ObservedObject private var follows = ArtistFollows.shared
    @Environment(\.accent) private var accent

    var body: some View {
        let following = follows.isFollowing(artist.id)
        Button {
            follows.toggle(artist)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: following ? "bell.fill" : "bell")
                Text(following ? "Вы подписаны" : "Подписаться")
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(following ? Palette.textPrimary : .white)
            .padding(.horizontal, 18)
            .frame(height: 40)
            .background(Capsule().fill(following ? Palette.highlight : accent))
        }
        .buttonStyle(PressableButtonStyle())
        .animation(.easeInOut(duration: 0.2), value: following)
        .accessibilityLabel(following ? "Отписаться от \(artist.name)" : "Подписаться на \(artist.name)")
    }
}

/// Подписка со страницы исполнителя YouTube Music: исполнитель ищется в Apple Music по имени
struct FollowByNameButton: View {
    let name: String

    @ObservedObject private var follows = ArtistFollows.shared
    @Environment(\.accent) private var accent

    private var followed: FollowedArtist? {
        let wanted = AppleMusicCatalog.normalized(name)
        return follows.artists.first { AppleMusicCatalog.normalized($0.name) == wanted }
    }

    var body: some View {
        let current = followed
        Button {
            if let current = current {
                follows.unfollow(current.id)
            } else {
                follows.followByName(name)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: current != nil ? "bell.fill" : "bell")
                Text(current != nil ? "Вы подписаны" : "Подписаться")
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(current != nil ? Palette.textPrimary : .white)
            .padding(.horizontal, 18)
            .frame(height: 40)
            .background(Capsule().fill(current != nil ? Palette.highlight : accent))
        }
        .buttonStyle(PressableButtonStyle())
    }
}

/// Экран «Подписки»: исполнители, их последние релизы, уведомления
struct FollowedArtistsView: View {
    @ObservedObject private var follows = ArtistFollows.shared
    @AppStorage(ArtistFollows.notificationsKey) private var notificationsOn = true
    @Environment(\.accent) private var accent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsGroup(
                    title: "Уведомления",
                    footer: "Приложение проверяет новые релизы при открытии и в фоне — как часто, решает iOS (обычно несколько раз в день). Своего сервера у приложения нет, поэтому уведомление может прийти с задержкой."
                ) {
                    Toggle(isOn: $notificationsOn) {
                        SettingsLabel(title: "О новых релизах", subtitle: "Альбомы и синглы исполнителей из подписок")
                    }
                    SettingsDivider()
                    Button {
                        Task { await check() }
                    } label: {
                        HStack {
                            SettingsLabel(title: "Проверить сейчас", subtitle: lastCheckText)
                            Spacer()
                            if follows.isChecking {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .foregroundColor(accent)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(follows.isChecking || follows.artists.isEmpty)
                }
                .padding(.horizontal, Metrics.screenPadding)

                if follows.artists.isEmpty {
                    EmptyStateView(
                        icon: "bell",
                        title: "Подписок пока нет",
                        message: "Откройте страницу исполнителя (через поиск) и нажмите «Подписаться» — мы сообщим о его новых песнях."
                    )
                } else {
                    VStack(spacing: 2) {
                        ForEach(follows.artists.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }) { artist in
                            row(artist)
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                }
            }
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .appNavigationBar(title: "Подписки")
    }

    private func row(_ artist: FollowedArtist) -> some View {
        HStack(spacing: 12) {
            NavigationLink {
                AppleArtistView(seed: artist.item)
            } label: {
                HStack(spacing: 12) {
                    ArtworkView(artwork: artist.item.artworkKey, cornerRadius: 26, maxPixel: 200, symbol: "music.mic")
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(artist.name)
                            .font(.appRowTitle)
                            .foregroundColor(Palette.textPrimary)
                            .lineLimit(1)
                        Text(releaseLine(artist.latestRelease))
                            .font(.appCaption)
                            .foregroundColor(Palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)

            Button {
                follows.unfollow(artist.id)
            } label: {
                Image(systemName: "bell.slash")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 40, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Отписаться от \(artist.name)")
        }
        .padding(.vertical, 6)
    }

    private func releaseLine(_ release: KnownRelease?) -> String {
        guard let release = release else { return "Последний релиз ещё не загружен" }
        var parts = ["«\(release.title)»"]
        if let date = release.releaseDate {
            parts.append(Self.dateFormatter.string(from: date))
        }
        return parts.joined(separator: " · ")
    }

    private var lastCheckText: String {
        guard let date = follows.lastCheck else { return "Ещё не проверяли" }
        return "Последняя проверка: " + Self.timeFormatter.localizedString(for: date, relativeTo: Date())
    }

    private func check() async {
        let found = await follows.checkNow(notify: true)
        await MainActor.run {
            AppRouter.shared.showToast(found > 0 ? "Новых релизов: \(found)" : "Новых релизов нет", icon: found > 0 ? "bell.badge.fill" : "checkmark.circle.fill")
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM yyyy"
        return formatter
    }()

    private static let timeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        return formatter
    }()
}

/// На главной: свежие релизы исполнителей из подписок
struct FollowedReleasesSection: View {
    @ObservedObject private var follows = ArtistFollows.shared

    var body: some View {
        if !follows.artists.isEmpty {
            let releases = follows.recentReleases
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionHeader(title: "Новое у ваших исполнителей")
                    NavigationLink {
                        FollowedArtistsView()
                    } label: {
                        HStack(spacing: 3) {
                            Text("Подписки")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundColor(Palette.textSecondary)
                        .padding(.trailing, Metrics.screenPadding)
                    }
                    .buttonStyle(.plain)
                }

                if releases.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(follows.artists) { artist in
                                AppleArtistCircle(artist: artist.item, size: 84)
                            }
                        }
                        .padding(.horizontal, Metrics.screenPadding)
                    }
                    Text("За последние три месяца новых релизов не было — мы сообщим, когда появятся.")
                        .font(.appCaption)
                        .foregroundColor(Palette.textTertiary)
                        .padding(.horizontal, Metrics.screenPadding)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(releases) { release in
                                AppleAlbumCard(album: release.album, width: 140)
                            }
                        }
                        .padding(.horizontal, Metrics.screenPadding)
                    }
                }
            }
        }
    }
}
