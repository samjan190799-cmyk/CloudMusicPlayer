import SwiftUI

/// Страница «Аккаунт», когда уже вошли: всё ли сохранено, устройства, выход
struct MyAccount: View {
    @ObservedObject private var account = Account.shared
    @Environment(\.accent) private var accent

    /// Устройство, с которым что-то делают
    @State private var chosen: SharedDevice? = nil
    @State private var text = ""
    @State private var isRenaming = false
    @State private var isRemoving = false
    @State private var isChangingPassword = false
    /// У вошедших через Apple логина нет: его задают вместе с паролем
    @State private var isSettingLogin = false
    @State private var login = ""
    /// Почему Apple не подключилась
    @State private var trouble: String? = nil
    @State private var isAskingToLeave = false
    @State private var isDeleting = false
    /// Уже выходим: связь бывает медленной, и кнопку нажали бы ещё раз
    @State private var isLeaving = false

    var body: some View {
        summary
            .task { account.syncSoon() }
        devices
        ElsewhereSongs()
        actions
    }

    // MARK: Всё ли сохранено

    /// «♥ 87 песен, 3 плейлиста, 5 радиостанций». Число не отрывается от слова при переносе строки
    private var counts: String {
        let (favorites, playlists, stations) = (account.counts.favorites, account.counts.playlists, account.counts.stations ?? 0)
        var parts = [
            "♥ \(favorites) \(Formatters.plural(favorites, one: "песня", few: "песни", many: "песен"))",
            "\(playlists) \(Formatters.plural(playlists, one: "плейлист", few: "плейлиста", many: "плейлистов"))"
        ]
        if stations > 0 { parts.append("\(stations) \(Formatters.plural(stations, one: "радиостанция", few: "радиостанции", many: "радиостанций"))") }
        return parts.map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }.joined(separator: ", ")
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                AccountIcon(name: "person.fill")
                VStack(alignment: .leading, spacing: 3) {
                    Text(account.title)
                        .font(.appHeadline)
                        .foregroundColor(Palette.textPrimary)
                        .lineLimit(1)
                    TimelineView(.periodic(from: Date(), by: 30)) { timeline in
                        let status = account.status(now: timeline.date)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: status.icon)
                                .foregroundColor(account.problem == nil || account.isBusy ? Palette.textSecondary : Palette.danger)
                            Text(status.text)
                                .foregroundColor(Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.appSubheadline)
                    }
                }
                Spacer(minLength: 0)
            }

            Text("На всех устройствах: \(counts)")
                .font(.appSubheadline)
                .foregroundColor(Palette.textSecondary)

            if let search = account.search {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(search.done), total: Double(max(search.total, 1)))
                        .tint(accent)
                    AccountHint("Ищем на YouTube песни с других устройств: \(search.done) из \(search.total). Найденные появляются в списках сами")
                }
            } else if !account.missing.isEmpty {
                NavigationLink {
                    SharedSongsView(title: "Не нашлись на YouTube", songs: account.missing,
                                    about: "Эти песни есть на других ваших устройствах, а на YouTube их найти не удалось. "
                                        + "Через неделю поищем ещё раз, а нажать и попробовать можно и сейчас")
                } label: {
                    SettingsNavigationRow(title: "Не нашлись на YouTube", subtitle: Formatters.tracks(account.missing.count), icon: "questionmark.circle")
                }
                .buttonStyle(.plain)
            }

            Button {
                HapticManager.shared.triggerImpact(style: .light)
                account.syncSoon()
            } label: {
                Label("Синхронизировать сейчас", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(SecondaryCapsuleButtonStyle())
            .disabled(account.isBusy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cardBackground()
    }

    // MARK: Устройства

    private var devices: some View {
        SettingsGroup(title: "Устройства") {
            ForEach(account.devices) { device in
                Menu {
                    Button {
                        (chosen, text, isRenaming) = (device, device.name, true)
                    } label: {
                        Label("Переименовать", systemImage: "pencil")
                    }
                    if device.isThis != true {
                        Button(role: .destructive) {
                            (chosen, isRemoving) = (device, true)
                        } label: {
                            Label("Отключить от аккаунта", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    }
                } label: {
                    SettingsNavigationRow(
                        title: device.name,
                        subtitle: device.isThis == true ? "Это устройство" : "Заходило: \(Formatters.ago(Date(milliseconds: device.seen)))",
                        icon: device.icon, symbol: "ellipsis"
                    )
                }
                .buttonStyle(.plain)
            }
            NavigationLink {
                ConnectDeviceView()
            } label: {
                Label("Подключить устройство", systemImage: "plus")
            }
            .buttonStyle(PrimaryCapsuleButtonStyle())
        }
        .alert("Название устройства", isPresented: $isRenaming, presenting: chosen) { device in
            TextField("Например, «Машина»", text: $text)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") {
                ask(nil) { [text] in await account.rename(device, to: text) }
            }
        }
        .alert("Отключить «\(chosen?.name ?? "")»?", isPresented: $isRemoving, presenting: chosen) { device in
            Button("Отмена", role: .cancel) {}
            Button("Отключить", role: .destructive) {
                ask("«\(device.name)» отключено") { await account.remove(device) }
            }
        } message: { _ in
            Text("Общие песни перестанут туда приходить. То, что там уже есть, останется.")
        }
    }

    // MARK: Аккаунт

    private var actions: some View {
        SettingsGroup(
            title: "Пароль и выход",
            footer: "Общие ♥, плейлисты, радиостанции, «Не нравится», подписки, альбомы, история, память ассистента, фильтры песен, "
                + "порядок жанров и заметки к песням. Ключи ИИ и сами файлы остаются на своём устройстве."
        ) {
            if account.hasApple == false {
                Button(action: addApple) {
                    SettingsNavigationRow(title: "Подключить вход с Apple", subtitle: "В следующий раз пароль не понадобится", icon: "applelogo", symbol: nil)
                }
                .buttonStyle(.plain)
            }

            if account.login?.isEmpty == true {
                Button {
                    (login, text, isSettingLogin) = ("", "", true)
                } label: {
                    SettingsNavigationRow(title: "Задать логин и пароль", subtitle: "Чтобы войти и там, где iPhone нет под рукой", icon: "key.fill", symbol: nil)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    (text, isChangingPassword) = ("", true)
                } label: {
                    SettingsNavigationRow(title: "Сменить пароль", icon: "key.fill", symbol: nil)
                }
                .buttonStyle(.plain)
            }

            Button {
                isAskingToLeave = true
            } label: {
                SettingsNavigationRow(title: isLeaving ? "Выходим…" : "Выйти", icon: "rectangle.portrait.and.arrow.right", symbol: nil)
            }
            .buttonStyle(.plain)
            .disabled(isLeaving)

            SettingsDivider()

            Button {
                isDeleting = true
            } label: {
                Text("Удалить аккаунт")
                    .font(.appRowTitle)
                    .foregroundColor(Palette.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isLeaving)
        }
        .alert("Новый пароль", isPresented: $isChangingPassword) {
            SecureField("От 8 символов", text: $text)
            Button("Отмена", role: .cancel) {}
            Button("Сменить") {
                ask("Пароль изменён") { [text] in await account.changePassword(text) }
            }
        } message: {
            Text("На других устройствах входить заново не нужно.")
        }
        .alert("Логин и пароль", isPresented: $isSettingLogin) {
            TextField("Логин: любое имя или почта", text: $login)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Пароль, от 8 символов", text: $text)
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") {
                ask("Теперь можно входить и с логином") { [login, text] in await account.setLogin(login, password: text) }
            }
        } message: {
            Text("Вход с Apple останется. Запомните пароль: прислать новый некуда.")
        }
        .alert("Apple не подключилась", isPresented: Binding(get: { trouble != nil }, set: { if !$0 { trouble = nil } }), presenting: trouble) { _ in
            Button("Понятно", role: .cancel) {}
        } message: { trouble in
            Text(trouble)
        }
        .confirmationDialog("Выйти из аккаунта?", isPresented: $isAskingToLeave, titleVisibility: .visible) {
            Button("Выйти, а песни оставить здесь") { leave(keepsSongs: true) }
            Button("Выйти и убрать песни с этого iPhone", role: .destructive) { leave(keepsSongs: false) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("На других устройствах всё останется. Файлы, которые вы добавили сами, с iPhone не удаляются.")
        }
        .alert("Удалить аккаунт?", isPresented: $isDeleting) {
            Button("Отмена", role: .cancel) {}
            Button("Удалить", role: .destructive) {
                isLeaving = true
                ask("Аккаунт удалён") { await account.delete() }
            }
        } message: {
            Text("Аккаунт и общая медиатека исчезнут с сервера, вернуть их нельзя. На самих устройствах песни останутся.")
        }
    }

    /// Отказ здесь бывает длинным — объяснение, что сделать: в короткую подсказку внизу он не поместится
    private func addApple() {
        Task { @MainActor in
            switch await AppleSignIn.ask() {
            case .done(let apple):
                trouble = await account.add(apple)
                if trouble == nil { AppRouter.shared.showToast("Вход с Apple подключён") }
            case .cancelled:
                break
            case .failed(let problem):
                trouble = problem
            }
        }
    }

    private func leave(keepsSongs: Bool) {
        isLeaving = true
        ask(keepsSongs ? "Вы вышли" : "Вы вышли, песен здесь больше нет") { await account.signOut(keepsSongs: keepsSongs) }
    }

    /// Просьба к серверу. Не вышло — говорим почему
    private func ask(_ done: String?, _ work: @escaping @MainActor () async -> String?) {
        Task { @MainActor in
            let problem = await work()
            isLeaving = false
            if let problem = problem {
                AppRouter.shared.showToast(problem, icon: "exclamationmark.triangle.fill")
            } else if let done = done {
                AppRouter.shared.showToast(done)
            }
        }
    }
}

// MARK: - Песни других устройств

/// Скачанное на других устройствах. Сами файлы не передаются — здесь эти песни играют из интернета
struct ElsewhereSongs: View {
    @ObservedObject private var account = Account.shared

    var body: some View {
        if !account.elsewhere.isEmpty {
            SettingsGroup(title: "Скачано на других устройствах") {
                ForEach(account.elsewhere) { other in
                    NavigationLink {
                        SharedSongsView(title: other.device.name, songs: other.songs,
                                        about: "Эти песни скачаны на «\(other.device.name)». Здесь они играют из интернета — скачайте, чтобы слушать без него")
                    } label: {
                        SettingsNavigationRow(title: other.device.name, subtitle: Formatters.tracks(other.songs.count), icon: other.device.icon)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct SharedSongsView: View {
    let title: String
    let songs: [SharedSong]
    let about: String

    @State private var shown: [AppleSong] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                AccountHint(about)
                    .padding(.horizontal, Metrics.screenPadding + 4)
                if shown.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else {
                    PlayShuffleButtons {
                        AppleSongPlayback.shared.playFromStart(shown)
                    } onShuffle: {
                        AppleSongPlayback.shared.shuffle(shown)
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                    Button {
                        AppleSongPlayback.shared.downloadAll(shown)
                    } label: {
                        Label("Скачать всё", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(SecondaryCapsuleButtonStyle())
                    .padding(.horizontal, Metrics.screenPadding)
                    AppleSongList(songs: shown)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .appNavigationBar(title: title)
        .task { await show() }
    }

    /// Звук этих песен уже нашли на другом устройстве — здесь его искать не нужно
    @MainActor
    private func show() async {
        guard shown.isEmpty else { return }
        let songs = self.songs
        let (list, pairs) = await Task.detached(priority: .userInitiated) { () -> ([AppleSong], [String: YouTubeTrack]) in
            var known = Set<String>()
            var pairs: [String: YouTubeTrack] = [:]
            let list = songs.map { song -> AppleSong in
                let shown = song.appleSong
                pairs[shown.id] = song.track
                return shown
            }
            return (list.filter { known.insert($0.id).inserted }, pairs)
        }.value
        AppleSongPlayback.shared.preset(pairs)
        shown = list
    }
}
