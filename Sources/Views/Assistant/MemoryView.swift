import SwiftUI

/// «Память»: что ассистент, радио и волна знают о вкусе. Всё лежит на телефоне, со входом — и в аккаунте, и любую запись можно стереть
struct MemoryView: View {
    @ObservedObject private var memory = MusicMemory.shared
    @ObservedObject private var dislikes = Dislikes.shared
    @ObservedObject private var playlists = PlaylistManager.shared
    @ObservedObject private var radio = RadioMemoryStore.shared
    @ObservedObject private var assistant = MusicAssistant.shared
    @ObservedObject private var account = Account.shared
    @Environment(\.accent) private var accent
    @Environment(\.dismiss) private var dismiss
    @State private var showsAllDislikes = false
    @State private var asksToForget = false

    var body: some View {
        NavigationStack {
            List {
                told
                likes
                if !dislikes.marks.isEmpty { disliked }
                if !stations.isEmpty { stationList }
                if !memory.facts.isEmpty || !stations.isEmpty { forgetButton }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.backgroundRaised.ignoresSafeArea())
            .navigationTitle("Память")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Palette.backgroundRaised, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                        .font(.system(size: 16, weight: .semibold))
                }
            }
        }
        .themed()
    }

    // MARK: Рассказали в чате

    private var told: some View {
        Section {
            if memory.facts.isEmpty {
                Text("Пока ничего. Напишите в чат, например: «не включай этого исполнителя», «люблю Кино», «по вечерам слушаю джаз».")
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowBackground(Palette.surfaceStrong)
            }
            ForEach(memory.facts.reversed()) { fact in
                row(fact.text, caption(of: fact), icon: "xmark", action: "Забыть") {
                    memory.forget([fact.id])
                }
            }
        } header: {
            Text("Вы рассказали")
        } footer: {
            note(assistant.hasAI
                 ? "\(place) В \(assistant.provider.displayName) она уходит вместе с вашим вопросом и когда ИИ подбирает «Мою волну». С вопросом уходят и названия ваших песен — избранного, медиатеки и плейлистов: иначе ассистент их не знает."
                 : place)
        }
    }

    /// Где лежит память
    private var place: String {
        if account.isIn { return "Память общая для ваших устройств: она хранится на них и в вашем аккаунте." }
        return assistant.hasAI ? "Память хранится на этом телефоне." : "Память хранится только на этом телефоне и никуда не отправляется."
    }

    private func caption(of fact: MusicMemory.Fact) -> String {
        let date = fact.date.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: "ru_RU")))
        switch fact.opinion {
        case .ban?: return "\(date) · нет в радио, волне и подборках"
        case .love?: return "\(date) · чаще в радио и волне"
        case nil: return date
        }
    }

    // MARK: ♥

    private var likes: some View {
        let count = playlists.playlists.first { $0.id == PlaylistManager.favoritesUUID }?.tracks.count ?? 0
        let artists = TasteMemory.favoriteArtists().prefix(6).map { $0.name }
        return Section {
            VStack(alignment: .leading, spacing: 3) {
                Text(count == 0 ? "Пока нет" : Formatters.tracks(count))
                    .font(.appRowTitle)
                    .foregroundColor(Palette.textPrimary)
                Text(artists.isEmpty ? "Ставьте ♥ в плеере — радио добавит похожего" : "Чаще всего: " + artists.joined(separator: ", "))
                    .font(.appCaption)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .listRowBackground(Palette.surfaceStrong)
        } header: {
            Text("♥ Избранное")
        }
    }

    // MARK: 👎

    private var disliked: some View {
        let marks = Array(dislikes.marks.reversed())
        // Кого просили не включать в чате, видно в записях выше
        let told = memory.artists(.ban)
        let out = TasteMemory.artistsOut().filter { !told.contains($0) }
        return Section {
            if !out.isEmpty {
                Text("Больше не включаю: " + out.joined(separator: ", "))
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowBackground(Palette.surfaceStrong)
            }
            ForEach(showsAllDislikes ? marks : Array(marks.prefix(5)), id: \.date) { mark in
                row(mark.title, mark.artist, icon: "arrow.uturn.backward", action: "Снять 👎") {
                    dislikes.remove(mark)
                }
            }
            if marks.count > 5, !showsAllDislikes {
                Button("Показать все (\(marks.count))") {
                    withAnimation { showsAllDislikes = true }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(accent)
                .listRowBackground(Palette.surfaceStrong)
            }
        } header: {
            Text("👎 Не нравится")
        }
    }

    // MARK: Радио

    private var stations: [TasteMemory.Station] {
        TasteMemory.stations()
    }

    private var stationList: some View {
        Section {
            ForEach(stations) { station in
                row(station.title, caption(of: station), icon: "xmark", action: "Забыть станцию") {
                    RadioPlayer.shared.forget(station.id)
                }
            }
        } header: {
            Text("Радио")
        } footer: {
            note("Станция не повторяет то, что звучало, и чаще ставит похожее на песни с ♥.")
        }
    }

    private func caption(of station: TasteMemory.Station) -> String {
        var parts = ["Прозвучало: \(station.songs)"]
        if station.likes > 0 { parts.append("♥ \(station.likes)") }
        if station.dislikes > 0 { parts.append("👎 \(station.dislikes)") }
        return parts.joined(separator: " · ")
    }

    // MARK: Забыть всё

    private var forgetButton: some View {
        Section {
            Button {
                asksToForget = true
            } label: {
                Text("Забыть всё")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Palette.danger)
                    .frame(maxWidth: .infinity)
            }
            .listRowBackground(Palette.surfaceStrong)
            .confirmationDialog("Забыть всё?", isPresented: $asksToForget, titleVisibility: .visible) {
                Button("Забыть", role: .destructive) {
                    memory.forget(Set(memory.facts.map { $0.id }))
                    stations.forEach { RadioPlayer.shared.forget($0.id) }
                    HapticManager.shared.triggerImpact(style: .medium)
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Сотрутся записи из чата и история радио. ♥ и 👎 останутся.")
            }
        }
    }

    // MARK: Строки

    /// Запись и кнопка справа, которая её убирает
    private func row(_ title: String, _ subtitle: String, icon: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.appRowTitle)
                    .foregroundColor(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.appCaption)
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                HapticManager.shared.triggerImpact(style: .light)
                withAnimation { perform() }
            } label: {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Palette.textSecondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(action)
        }
        .listRowBackground(Palette.surfaceStrong)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.appCaption)
            .foregroundColor(Palette.textTertiary)
    }
}
