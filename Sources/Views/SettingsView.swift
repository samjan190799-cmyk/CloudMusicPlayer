import SwiftUI

/// Экран настроек приложения и авторизации в стиле Obsidian Glass
struct SettingsView: View {
    @ObservedObject var googleService = GoogleDriveService.shared
    @ObservedObject var yandexService = YandexDiskService.shared
    @ObservedObject var downloadManager = DownloadManager.shared

    // Переменные полей ввода
    @State private var googleClientID = ""
    @State private var googleAccessToken = ""
    @State private var yandexToken = ""

    @AppStorage("autoDownloadFavorites") private var autoDownloadFavorites = true
    @AppStorage("selectedAIProvider") private var selectedAIProvider = "gemini"
    @AppStorage("geminiApiKey") private var geminiApiKey = ""
    @AppStorage("openaiApiKey") private var openaiApiKey = ""
    @AppStorage("anthropicApiKey") private var anthropicApiKey = ""
    @AppStorage("playerInterfaceMode") private var playerInterfaceMode = "cover"

    // Статусы уведомлений
    @State private var showingAlert = false
    @State private var alertMessage = ""
    @State private var showingClearConfirmation = false

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Cloud Music Player · v\(version) (\(build))"
    }

    var body: some View {
        NavigationView {
            ZStack {
                // Глубокий обсидиановый фон
                AmbientBackgroundView()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        ScreenHeader(title: "Настройки", subtitle: "Аккаунты и плеер")

                        VStack(spacing: 16) {
                            playerCard
                            googleCard
                            yandexCard
                            downloadsCard
                            storageCard
                            aiCard
                            aboutFooter
                        }
                        .padding(.horizontal, 24)
                    }
                    .padding(.bottom, 130)
                }
            }
            .navigationBarHidden(true)
            .alert(isPresented: $showingAlert) {
                Alert(title: Text("Информация"), message: Text(alertMessage), dismissButton: .default(Text("OK")))
            }
            .confirmationDialog(
                "Очистить оффлайн-медиатеку?",
                isPresented: $showingClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("Удалить все файлы", role: .destructive) {
                    downloadManager.localTracks.forEach { track in
                        downloadManager.deleteTrack(trackId: track.id)
                    }
                    alertMessage = "Медиатека успешно очищена!"
                    showingAlert = true
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Все скачанные треки будут удалены с устройства. Это действие нельзя отменить.")
            }
            .onAppear {
                // Подгружаем существующие значения в форму
                googleClientID = googleService.getClientID() ?? ""
                googleAccessToken = googleService.getAccessToken() ?? ""
                yandexToken = yandexService.getToken() ?? ""
            }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
    }

    // MARK: - Плеер

    private var playerCard: some View {
        SettingsCard(icon: "paintpalette", title: "Экран воспроизведения") {
            Text("Стиль по умолчанию для полноэкранного плеера. Его можно переключить и прямо во время прослушивания.")
                .settingsCaption()

            Picker("Стиль плеера", selection: $playerInterfaceMode) {
                Text("Обложка").tag("cover")
                Text("Винил").tag("vinyl")
                Text("Спектр").tag("visualizer")
            }
            .pickerStyle(SegmentedPickerStyle())
        }
    }

    // MARK: - Google Диск

    private var googleCard: some View {
        SettingsCard(
            icon: "externaldrive.badge.icloud",
            title: "Google Диск",
            badge: googleService.isAuthenticated ? "Подключено" : nil
        ) {
            if googleService.isAuthenticated {
                Text("Вы вошли в Google Drive. Приложение может скачивать аудиофайлы и воспроизводить их онлайн.")
                    .settingsCaption()

                SettingsDestructiveButton(title: "Выйти из Google аккаунта") {
                    googleService.logout()
                    googleAccessToken = ""
                }
            } else {
                Text("1. Создайте проект в Google Cloud Console.\n2. Включите API Google Drive.\n3. Создайте OAuth Client ID и получите Access Token.")
                    .settingsCaption()

                SettingsTextField(title: "Google Client ID", text: $googleClientID)
                SettingsTextField(title: "OAuth Access Token", text: $googleAccessToken, isSecure: true)

                SettingsPrimaryButton(title: "Подключить Google Drive") {
                    if googleClientID.isEmpty || googleAccessToken.isEmpty {
                        alertMessage = "Пожалуйста, заполните все поля Google Drive"
                        showingAlert = true
                    } else {
                        googleService.saveCredentials(clientID: googleClientID, accessToken: googleAccessToken)
                        alertMessage = "Настройки Google Drive сохранены!"
                        showingAlert = true
                    }
                }
            }
        }
    }

    // MARK: - Яндекс Диск

    private var yandexCard: some View {
        SettingsCard(
            icon: "y.circle",
            title: "Яндекс Диск",
            badge: yandexService.isAuthenticated ? "Подключено" : nil
        ) {
            if yandexService.isAuthenticated {
                Text("Вы вошли в Яндекс.Диск. Вся музыка из папок диска доступна для прослушивания.")
                    .settingsCaption()

                SettingsDestructiveButton(title: "Выйти из Яндекс аккаунта") {
                    yandexService.logout()
                    yandexToken = ""
                }
            } else {
                Text("1. Создайте приложение на Яндекс.ID.\n2. В правах выберите «Доступ к Яндекс.Диску (все папки)».\n3. Получите отладочный токен и вставьте его ниже.")
                    .settingsCaption()

                SettingsTextField(title: "OAuth-токен Яндекса", text: $yandexToken, isSecure: true)

                SettingsPrimaryButton(title: "Подключить Яндекс Диск") {
                    if yandexToken.isEmpty {
                        alertMessage = "Пожалуйста, введите токен Яндекс Диска"
                        showingAlert = true
                    } else {
                        yandexService.saveToken(yandexToken)
                        alertMessage = "Токен Яндекс Диска успешно сохранен!"
                        showingAlert = true
                    }
                }
            }
        }
    }

    // MARK: - Загрузки

    private var downloadsCard: some View {
        SettingsCard(icon: "arrow.down.circle", title: "Загрузки") {
            Toggle(isOn: $autoDownloadFavorites) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Скачивать избранное автоматически")
                        .foregroundColor(.white)
                        .font(.system(size: 15, weight: .medium))
                    Text("Трек, добавленный в избранное, сохраняется в медиатеку для прослушивания без интернета.")
                        .settingsCaption()
                }
            }
            .tint(.white)
        }
    }

    // MARK: - Хранилище

    private var storageCard: some View {
        SettingsCard(icon: "internaldrive", title: "Хранилище") {
            Text("Скачанные треки хранятся на устройстве. При очистке они будут удалены, а список оффлайн-треков сбросится.")
                .settingsCaption()

            SettingsDestructiveButton(title: "Очистить оффлайн-медиатеку") {
                showingClearConfirmation = true
            }
        }
    }

    // MARK: - ИИ

    private var aiCard: some View {
        SettingsCard(icon: "sparkles", title: "Умное тегирование (ИИ)") {
            Text("ИИ приводит «грязные» названия YouTube-видео к чистым именам исполнителей и песен и помогает подобрать качественную обложку из клипа.")
                .settingsCaption()

            Picker("ИИ Провайдер", selection: $selectedAIProvider) {
                Text("Gemini").tag("gemini")
                Text("ChatGPT").tag("chatgpt")
                Text("Claude").tag("claude")
            }
            .pickerStyle(SegmentedPickerStyle())

            if selectedAIProvider == "gemini" {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Модель: Gemini 3.5 Flash")
                        .settingsCaption()
                    SettingsTextField(title: "Gemini API Key", text: $geminiApiKey, isSecure: true)
                }
            } else if selectedAIProvider == "chatgpt" {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Модель: GPT-5")
                        .settingsCaption()
                    SettingsTextField(title: "OpenAI API Key", text: $openaiApiKey, isSecure: true)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Модель: Claude 5 Sonnet")
                        .settingsCaption()
                    SettingsTextField(title: "Anthropic API Key", text: $anthropicApiKey, isSecure: true)
                }
            }
        }
    }

    // MARK: - О приложении

    private var aboutFooter: some View {
        VStack(spacing: 6) {
            Text(versionText)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundColor(.white.opacity(0.55))
            Text("iOS 16+ · Native Music Player\nDesign by Antigravity")
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.35))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }
}

// MARK: - Компоненты экрана настроек

private extension View {
    /// Мелкий поясняющий текст внутри карточки настроек
    func settingsCaption() -> some View {
        self
            .font(.system(size: 12.5))
            .foregroundColor(.white.opacity(0.5))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Карточка настроек: иконка, заголовок, необязательный статус и содержимое
private struct SettingsCard<Content: View>: View {
    let icon: String
    let title: String
    let badge: String?
    let content: Content

    init(icon: String, title: String, badge: String? = nil, @ViewBuilder content: () -> Content) {
        self.icon = icon
        self.title = title
        self.badge = badge
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 36, height: 36)
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white.opacity(0.92))
                }

                Text(title)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(.white)

                Spacer(minLength: 8)

                if let badge = badge {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 6, height: 6)
                        Text(badge)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white.opacity(0.9))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.10))
                    .clipShape(Capsule())
                }
            }

            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 24)
    }
}

/// Поле ввода в стиле Obsidian Glass (обычное или защищённое)
private struct SettingsTextField: View {
    let title: String
    @Binding var text: String
    var isSecure: Bool = false

    var body: some View {
        Group {
            if isSecure {
                SecureField("", text: $text, prompt: Text(title).foregroundColor(.white.opacity(0.32)))
            } else {
                TextField("", text: $text, prompt: Text(title).foregroundColor(.white.opacity(0.32)))
            }
        }
        .foregroundColor(.white)
        .font(.system(size: 15))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
        )
    }
}

/// Основная кнопка: белая заливка, чёрный текст
private struct SettingsPrimaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: {
            HapticManager.shared.triggerImpact(style: .medium)
            action()
        }) {
            Text(title)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(SpringScaleButtonStyle())
    }
}

/// Деструктивная кнопка: мягкий красный на тёмной подложке
private struct SettingsDestructiveButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: {
            HapticManager.shared.triggerImpact(style: .light)
            action()
        }) {
            Text(title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundColor(Color(red: 1.0, green: 0.42, blue: 0.42))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color(red: 1.0, green: 0.3, blue: 0.3).opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color(red: 1.0, green: 0.3, blue: 0.3).opacity(0.22), lineWidth: 0.8)
                )
        }
        .buttonStyle(SpringScaleButtonStyle())
    }
}
