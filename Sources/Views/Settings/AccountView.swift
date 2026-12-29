import CoreImage.CIFilterBuiltins
import SwiftUI

/// Настройки → «Вход», а после входа — «Аккаунт»: свои песни на всех устройствах. Не вошли — Apple, логин с паролем или код,
/// вошли — устройства и выход
struct AccountView: View {
    /// Что сказать на странице входа
    var notice: String? = nil
    var showsCode = false

    @ObservedObject private var account = Account.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if account.isIn {
                    MyAccount()
                } else {
                    SignIn(notice: account.problem ?? notice, showsCode: showsCode)
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
        .appNavigationBar(title: account.isIn ? "Аккаунт" : "Вход")
    }
}

/// «Вход» листом: по ссылке с экрана нового устройства (тогда с кодом) или из пустой медиатеки
struct AccountSheet: View {
    struct Request: Identifiable {
        let id = UUID()
        /// Код нового устройства, которое нужно подключить
        var code: String? = nil
        /// Сразу показать код для входа здесь
        var showsCode = false
    }

    let request: Request

    @ObservedObject private var account = Account.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let code = request.code, account.isIn {
                    ConnectDeviceView(digits: code)
                } else {
                    AccountView(notice: request.code == nil ? nil : "Войдите — и сразу подключим новое устройство", showsCode: request.showsCode)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                        .font(.system(size: 16, weight: .semibold))
                }
            }
        }
    }
}

// MARK: - Первая строка настроек и подсказка

/// Вошли ли и всё ли сохранено
struct AccountRow: View {
    @ObservedObject private var account = Account.shared

    var body: some View {
        // Время в «5 минут назад» идёт само
        TimelineView(.periodic(from: Date(), by: 30)) { timeline in
            SettingsNavigationRow(
                title: account.login.map { "Аккаунт · \($0.isEmpty ? "Apple" : $0)" } ?? "Вход",
                subtitle: account.isIn ? account.status(now: timeline.date).text : "Свои песни на всех устройствах",
                icon: "person.fill"
            )
        }
        .padding(16)
        .cardBackground()
    }
}

/// Здесь пусто, а песни, может быть, уже есть на другом устройстве
struct SignInHint: View {
    @ObservedObject private var account = Account.shared

    var body: some View {
        if !account.isIn {
            Button {
                AppRouter.shared.accountToOpen = .init()
            } label: {
                SettingsNavigationRow(title: "Песни уже есть на другом устройстве?", subtitle: "Войдите — и они появятся здесь", icon: "laptopcomputer.and.iphone")
                    .padding(16)
                    .cardBackground()
            }
            .buttonStyle(PressableButtonStyle(scale: 0.98))
            .padding(.horizontal, Metrics.screenPadding)
        }
    }
}

extension Account {
    /// Чей это аккаунт. У вошедших через Apple логина может и не быть
    var title: String { login.map { $0.isEmpty ? "Вход с Apple" : $0 } ?? "" }

    /// Что с общей медиатекой — значком и словами
    func status(now: Date) -> (icon: String, text: String) {
        if isBusy { return ("arrow.triangle.2.circlepath", "Синхронизирую…") }
        if !isOnline { return ("wifi.slash", "Нет интернета: новое отправится, когда он появится") }
        if let problem = problem { return ("exclamationmark.triangle.fill", problem) }
        guard let date = syncedAt else { return ("arrow.triangle.2.circlepath", "Ещё не синхронизировано") }
        return ("checkmark.icloud.fill", "Всё сохранено · \(Formatters.ago(date, now: now))")
    }

    fileprivate static func welcome() {
        HapticManager.shared.triggerNotification(type: .success)
        AppRouter.shared.showToast("Вы вошли. Песни становятся общими", icon: "checkmark.icloud.fill")
    }
}

extension SharedDevice {
    var icon: String {
        switch kind {
        case "iphone": return "iphone"
        case "ipad": return "ipad"
        case "tablet": return "ipad.landscape"
        case "car": return "car.fill"
        case "computer": return "desktopcomputer"
        default: return "iphone.homebutton"
        }
    }
}

/// Круглый значок в начале карточки
struct AccountIcon: View {
    let name: String
    @Environment(\.accent) private var accent

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 21, weight: .semibold))
            .foregroundColor(accent)
            .frame(width: 52, height: 52)
            .background(Circle().fill(accent.opacity(0.14)))
            .accessibilityHidden(true)
    }
}

/// Мелкий текст под полями и кнопками
struct AccountHint: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.appCaption)
            .foregroundColor(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Ещё не вошли

private struct SignIn: View {
    let notice: String?
    let showsCode: Bool

    @Environment(\.accent) private var accent

    var body: some View {
        HStack(spacing: 14) {
            AccountIcon(name: "laptopcomputer.and.iphone")
            VStack(alignment: .leading, spacing: 3) {
                Text("Свои песни на всех устройствах")
                    .font(.appHeadline)
                    .foregroundColor(Palette.textPrimary)
                Text("♥, плейлисты, радиостанции и история — одни и те же на iPhone, на Android, на компьютере и в машине. То, что уже есть здесь, добавится к ним")
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        if let notice = notice {
            HStack(spacing: 12) {
                Image(systemName: "info.circle.fill")
                    .foregroundColor(accent)
                Text(notice)
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .cardBackground()
        }
        ByApple()
        ByPassword()
        ByCode(isOn: showsCode)
    }
}

/// Быстрее всего: ни логина, ни пароля придумывать не нужно
private struct ByApple: View {
    @ObservedObject private var account = Account.shared
    @State private var isBusy = false
    @State private var problem: String? = nil
    /// Через Apple сюда ещё не входили — спрашиваем, создавать ли аккаунт
    @State private var stranger: AppleProof? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppleButton(title: "Вход с Apple", isBusy: isBusy) { ask() }
            if let problem = problem {
                Text(problem)
                    .font(.appSubheadline)
                    .foregroundColor(Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AccountHint("Логин и пароль придумывать не нужно. Машину, компьютер и Android подключите потом кодом, прямо с этого iPhone")
        }
        .padding(16)
        .cardBackground()
        .alert("Создать аккаунт?", isPresented: Binding(get: { stranger != nil }, set: { if !$0 { stranger = nil } }), presenting: stranger) { apple in
            Button("Создать") { enter(apple, creates: true) }
            Button("У меня уже есть логин") { account.waitingApple = apple }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Через Apple вы здесь впервые. Если на другом устройстве уже есть логин, войдите с ним: "
                + "Apple подключится к тому же аккаунту, и песни останутся вместе.")
        }
    }

    private func ask() {
        (isBusy, problem) = (true, nil)
        Task { @MainActor in
            switch await AppleSignIn.ask() {
            case .done(let apple):
                enter(apple, creates: false)
            case .cancelled:
                isBusy = false
            case .failed(let trouble):
                (isBusy, problem) = (false, trouble)
            }
        }
    }

    private func enter(_ apple: AppleProof, creates: Bool) {
        (isBusy, problem) = (true, nil)
        Task { @MainActor in
            let entry = await account.enter(with: apple, creates: creates)
            isBusy = false
            switch entry {
            case .done: Account.welcome()
            case .isNew: stranger = apple
            case .failed(let trouble): problem = trouble
            }
        }
    }
}

/// Чёрная днём и белая ночью, с яблоком и крупной надписью — так Apple просит рисовать эту кнопку
struct AppleButton: View {
    let title: String
    let isBusy: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            ZStack {
                if isBusy {
                    ProgressView()
                        .tint(scheme == .dark ? .black : .white)
                } else {
                    Label(title, systemImage: "applelogo")
                        .labelStyle(.titleAndIcon)
                }
            }
            .font(.system(size: 20, weight: .medium))
            .foregroundColor(scheme == .dark ? .black : .white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Capsule().fill(scheme == .dark ? Color.white : Color.black))
            .contentShape(Capsule())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
        .disabled(isBusy)
    }
}

private struct ByPassword: View {
    private enum Way: String, CaseIterable, Identifiable {
        case existing = "Войти"
        case new = "Создать аккаунт"

        var id: Self { self }
    }

    private enum Field { case login, password }

    @ObservedObject private var account = Account.shared
    @State private var way = Way.existing
    @State private var login = ""
    @State private var password = ""
    @State private var showsPassword = false
    @State private var problem: String? = nil
    @State private var isBusy = false
    @FocusState private var focus: Field?

    private var isReady: Bool { !login.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty && !isBusy }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(Way.allCases) { choice in
                    ChipButton(title: choice.rawValue, isSelected: way == choice) {
                        (way, problem) = (choice, nil)
                    }
                }
            }

            if account.waitingApple != nil {
                Text("Войдите со своим логином — Apple подключится к нему сама")
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            AppTextField(title: "Логин", text: $login)
                .textContentType(.username)
                .keyboardType(.emailAddress)
                .submitLabel(.next)
                .focused($focus, equals: .login)
                .onSubmit { focus = .password }

            AppTextField(title: way == .new ? "Пароль, от 8 символов" : "Пароль", text: $password, isSecure: !showsPassword)
                .textContentType(way == .new ? .newPassword : .password)
                .submitLabel(.go)
                .focused($focus, equals: .password)
                .onSubmit(enter)
                .overlay(alignment: .trailing) { eye }

            if let problem = problem {
                Text(problem)
                    .font(.appSubheadline)
                    .foregroundColor(Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(action: enter) {
                if isBusy {
                    ProgressView().tint(.white)
                } else {
                    Text(way.rawValue)
                }
            }
            .buttonStyle(PrimaryCapsuleButtonStyle())
            .disabled(!isReady)
            .opacity(isReady || isBusy ? 1 : 0.5)

            AccountHint(way == .new
                ? "Логин — любое имя, почта или телефон. Запомните пароль: прислать новый некуда, сменить его можно на устройстве, где вы уже вошли"
                : "Забыли пароль? Его можно сменить на любом устройстве, где вы уже вошли")
        }
        .padding(16)
        .cardBackground()
        .onChange(of: account.waitingApple) { apple in
            guard apple != nil else { return }
            way = .existing
            // Вопрос про Apple ещё закрывается, а при нём клавиатура не откроется
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focus = .login }
        }
    }

    /// Пароль потом негде узнать — пусть будет видно, что набрано
    private var eye: some View {
        Button {
            let wasTyping = focus == .password
            showsPassword.toggle()
            // Поле заменяется другим, и клавиатура ушла бы вместе с ним
            if wasTyping { DispatchQueue.main.async { focus = .password } }
        } label: {
            Image(systemName: showsPassword ? "eye.slash" : "eye")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(Palette.textTertiary)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsPassword ? "Скрыть пароль" : "Показать пароль")
    }

    private func enter() {
        guard isReady else { return }
        focus = nil
        (isBusy, problem) = (true, nil)
        Task { @MainActor in
            let trouble = way == .new
                ? await account.signUp(login: login, password: password)
                : await account.signIn(login: login, password: password)
            (isBusy, problem) = (false, trouble)
            if trouble == nil { Account.welcome() }
        }
    }
}

/// Без пароля: здесь — код, а разрешают вход там, где уже вошли
private struct ByCode: View {
    @State var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isOn {
                CodeView()
            } else {
                SettingsLabel(title: "Уже вошли на другом устройстве?",
                              subtitle: "Тогда пароль здесь не нужен: появится код, а разрешите вход на том устройстве")
                Button {
                    isOn = true
                } label: {
                    Label("Войти по коду", systemImage: "qrcode")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cardBackground()
    }
}

private struct CodeView: View {
    @State private var code: Account.Code? = nil
    @State private var problem: String? = nil
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 10) {
            Text("Войти с другого устройства")
                .font(.appRowTitle)
                .foregroundColor(Palette.textPrimary)
            if let code = code {
                QRCodeView(text: code.address)
                    .frame(width: 184, height: 184)
                Text(code.code.prefix(4) + "\u{00A0}" + code.code.suffix(4))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(Palette.textPrimary)
                    .textSelection(.enabled)
                AccountHint("Наведите на QR-код камеру телефона или наберите код там, где вы уже вошли: Настройки → Аккаунт → Подключить устройство")
                    .multilineTextAlignment(.center)
            } else if let problem = problem {
                Text(problem)
                    .font(.appSubheadline)
                    .foregroundColor(Palette.danger)
                    .multilineTextAlignment(.center)
                Button {
                    attempt += 1
                } label: {
                    Label("Показать новый код", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryCapsuleButtonStyle())
            } else {
                ProgressView()
                    .frame(width: 184, height: 184)
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: attempt) { await showCodes() }
    }

    /// Код живёт десять минут, потом появляется новый. Про экран забыли — через полчаса перестаём спрашивать
    @MainActor
    private func showCodes() async {
        for _ in 0..<3 {
            (code, problem) = (nil, nil)
            let reply = await Account.shared.askCode()
            guard !Task.isCancelled else { return }
            guard case .ok(let new) = reply else {
                problem = reply.problem
                return
            }
            code = new
            let end = Date().addingTimeInterval(Double(new.seconds))
            waiting: while Date() < end {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                guard UIApplication.shared.applicationState != .background else { continue }
                switch await Account.shared.claim(new) {
                case .waiting:
                    continue
                case .done:
                    Account.welcome()
                    return
                case .gone:
                    break waiting
                }
            }
        }
        (code, problem) = (nil, "Код устарел")
    }
}

/// Всегда чёрный на белом, даже в тёмной теме: светлый на тёмном читает не каждая камера
private struct QRCodeView: View {
    let text: String

    var body: some View {
        Group {
            if let image = Self.image(text) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
            } else {
                Color.white
            }
        }
        // Без белого поля вокруг код не находят
        .padding(14)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("QR-код для входа с другого устройства")
    }

    private static func image(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}

// MARK: - Подключить устройство

/// Впустить в аккаунт устройство, которое показывает код
struct ConnectDeviceView: View {
    @State var digits = ""

    @State private var guest: Account.Guest.Device? = nil
    @State private var problem: String? = nil
    @State private var isBusy = false
    @State private var isDone = false
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if isDone {
                    // Отступы по краям у этой карточки свои
                    EmptyStateView(
                        icon: "checkmark", title: "Готово",
                        message: "Новое устройство войдёт само через несколько секунд, и на нём появятся ваши песни", actionTitle: "Хорошо"
                    ) { dismiss() }
                    .padding(.horizontal, -Metrics.screenPadding)
                } else {
                    codeCard
                    if let guest = guest {
                        question(guest)
                    } else {
                        AccountHint("Где взять код: на новом устройстве откройте CloudPlayer → Настройки → Вход → «Войти по коду». "
                            + "Можно и не набирать: наведите на QR-код камеру этого iPhone")
                            .padding(.horizontal, 4)
                    }
                }
            }
            .padding(.horizontal, Metrics.screenPadding)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
        .appNavigationBar(title: "Подключить устройство")
        .task(id: digits) { await look() }
    }

    private var codeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Код с экрана нового устройства")
                .font(.appRowTitle)
                .foregroundColor(Palette.textPrimary)
            AppTextField(title: "8 цифр", text: $digits)
                .keyboardType(.numberPad)
                .focused($isTyping)
                .onChange(of: digits) { typed in
                    let clean = String(typed.filter { ("0"..."9").contains($0) }.prefix(8))
                    if clean != typed { digits = clean }
                }
            if isBusy && guest == nil { ProgressView() }
            if let problem = problem {
                Text(problem)
                    .font(.appSubheadline)
                    .foregroundColor(Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .cardBackground()
    }

    private func question(_ guest: Account.Guest.Device) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                AccountIcon(name: SharedDevice(id: "", name: guest.name, kind: guest.kind).icon)
                Text("Подключить «\(guest.name)»?")
                    .font(.appHeadline)
                    .foregroundColor(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Устройство увидит все ваши песни и сможет их менять. Подключайте только своё: если код прислал кто-то другой, нажмите «Отмена»")
                .font(.appSubheadline)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Отмена") { dismiss() }
                    .buttonStyle(SecondaryCapsuleButtonStyle())
                Button(action: connect) {
                    if isBusy {
                        ProgressView().tint(.white)
                    } else {
                        Text("Подключить")
                    }
                }
                .buttonStyle(PrimaryCapsuleButtonStyle())
                .disabled(isBusy)
            }
        }
        .padding(16)
        .cardBackground()
    }

    /// Набраны все цифры — показываем, кто просится
    @MainActor
    private func look() async {
        guard !isDone else { return }
        (guest, problem, isBusy) = (nil, nil, false)
        guard AccountServer.isCode(digits) else { return }
        isTyping = false
        isBusy = true
        let reply = await Account.shared.look(digits)
        // Пока ждали ответа, код поправили
        guard !Task.isCancelled else { return }
        isBusy = false
        if case .ok(let found) = reply { guest = found.device } else { problem = reply.problem }
    }

    private func connect() {
        isBusy = true
        Task { @MainActor in
            problem = await Account.shared.confirm(digits)
            isBusy = false
            guard problem == nil else {
                guest = nil
                return
            }
            isDone = true
            HapticManager.shared.triggerNotification(type: .success)
            // К этому времени новое устройство уже войдёт и появится в списке
            Account.shared.syncSoon(after: 8)
        }
    }
}
