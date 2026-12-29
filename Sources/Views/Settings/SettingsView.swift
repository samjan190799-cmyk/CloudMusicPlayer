import SwiftUI

/// Настройки (вкладка нижней панели): оформление, воспроизведение, ИИ и хранилище
struct SettingsView: View {
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var history = ListeningHistory.shared
    @ObservedObject private var equalizer = Equalizer.shared
    @ObservedObject private var charts = AppleMusicChartsModel.shared

    @AppStorage(AccentTheme.storageKey) private var accentRaw = AccentTheme.coral.rawValue
    @AppStorage(AppearanceMode.storageKey) private var appearanceRaw = AppearanceMode.system.rawValue
    @AppStorage("dynamicPlayerColor") private var dynamicPlayerColor = true
    @AppStorage(MotionArtwork.settingKey) private var motionArtwork = true
    @AppStorage("autoDownloadFavorites") private var autoDownloadFavorites = true
    @AppStorage(AudioPlayerManager.crossfadeKey) private var crossfadeSeconds: Double = 6
    @AppStorage(AudioPlayerManager.songGapKey) private var songGapSeconds: Double = 0
    @AppStorage(AudioLevelMeter.normalizeKey) private var normalizeVolume = true
    @AppStorage(TrackPlaqueOverlay.settingKey) private var trackPlaque = true
    @AppStorage(ArtworkStyle.framesKey) private var artworkFrames = true
    @AppStorage(ArtworkStyle.glowKey) private var artworkGlow = true
    @AppStorage(NowPlayingView.fullScreenArtworkKey) private var fullScreenArtwork = true
    @AppStorage(ContentFilter.explicitKey) private var filterExplicit = true
    @AppStorage(ContentFilter.darkKey) private var filterDark = true
    @AppStorage(CoverExtender.settingKey) private var aiCoverExtend = true
    @State private var keyReport: [GeminiKeyCheck.Item] = []
    @State private var checkingKey = false
    @AppStorage("selectedAIProvider") private var selectedAIProvider = "gemini"
    @AppStorage("geminiApiKey") private var geminiApiKey = ""
    @AppStorage("openaiApiKey") private var openaiApiKey = ""
    @AppStorage("anthropicApiKey") private var anthropicApiKey = ""

    @Environment(\.accent) private var accent
    @Environment(\.colorScheme) private var colorScheme

    @State private var showClearDownloads = false
    @State private var showClearHistory = false
    /// Тайный вход в «Сюрприз»: 5 быстрых нажатий на заголовок
    @State private var secretTaps: [Date] = []
    @State private var showSurpriseSetup = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    // Крупный заголовок слева — как у остальных вкладок (раньше настройки были листом
                    // с узкой панелью навигации: маленький заголовок по центру и белая полоса сверху)
                    Text("Настройки")
                        .font(.appLargeTitle)
                        .foregroundColor(Palette.textPrimary)
                        .padding(.bottom, -8)
                        .contentShape(Rectangle())
                        .onTapGesture { secretTap() }

                    NavigationLink {
                        AccountView()
                    } label: {
                        AccountRow()
                    }
                    .buttonStyle(.plain)

                    appearanceSection
                    coversSection
                    playbackSection
                    quickButtonsSection
                    filterSection
                    regionSection
                    AppleMusicSettingsSection()
                    aiSection
                    storageSection
                    aboutSection
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(AppBackground())
            .hiddenNavigationBar()
            .confirmationDialog("Удалить всю скачанную музыку?", isPresented: $showClearDownloads, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    let ids = downloads.localTracks.map { $0.id }
                    ids.forEach { downloads.deleteTrack(trackId: $0) }
                    AppRouter.shared.showToast("Скачанное удалено", icon: "trash.fill")
                }
            } message: {
                Text("Плейлисты и избранное сохранятся, но треки придётся скачать заново.")
            }
            .confirmationDialog("Очистить историю прослушиваний?", isPresented: $showClearHistory, titleVisibility: .visible) {
                Button("Очистить", role: .destructive) {
                    history.clear()
                }
            } message: {
                Text("Разделы «Продолжить слушать» и «Часто слушаете» начнутся заново\(Account.shared.isIn ? " на всех ваших устройствах" : "").")
            }
            .sheet(isPresented: $showSurpriseSetup) {
                SurpriseSetupView()
                    .themed()
            }
        }
    }

    /// 5 нажатий за 2,5 секунды — тайный экран «Сюрприз»
    private func secretTap() {
        let now = Date()
        secretTaps = secretTaps.filter { now.timeIntervalSince($0) < 2.5 } + [now]
        guard secretTaps.count >= 5 else { return }
        secretTaps = []
        HapticManager.shared.triggerNotification(type: .success)
        showSurpriseSetup = true
    }

    // MARK: - Оформление

    private var appearanceSection: some View {
        SettingsGroup(title: "Оформление") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Тема")
                    .font(.appRowTitle)
                    .foregroundColor(Palette.textPrimary)
                HStack(spacing: 10) {
                    ForEach(AppearanceMode.allCases) { mode in
                        let isSelected = appearanceRaw == mode.rawValue
                        Button {
                            HapticManager.shared.triggerSelection()
                            withAnimation(.easeInOut(duration: 0.25)) {
                                appearanceRaw = mode.rawValue
                            }
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: mode.icon)
                                    .font(.system(size: 20, weight: .semibold))
                                Text(mode.title)
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .foregroundColor(isSelected ? .white : Palette.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 74)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(isSelected ? colorScheme.selection(accent) : Palette.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(Palette.stroke, lineWidth: isSelected ? 0 : 0.8)
                            )
                        }
                        .buttonStyle(PressableButtonStyle(scale: 0.95))
                        .accessibilityLabel("Тема: \(mode.title)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
            .padding(.vertical, 4)

            SettingsDivider()

            VStack(alignment: .leading, spacing: 12) {
                Text("Акцентный цвет")
                    .font(.appRowTitle)
                    .foregroundColor(Palette.textPrimary)
                HStack(spacing: 0) {
                    ForEach(AccentTheme.allCases) { theme in
                        Button {
                            HapticManager.shared.triggerSelection()
                            withAnimation(.easeInOut(duration: 0.25)) {
                                accentRaw = theme.rawValue
                            }
                        } label: {
                            VStack(spacing: 6) {
                                ZStack {
                                    Circle()
                                        .fill(theme.color)
                                        .frame(width: 34, height: 34)
                                    if accentRaw == theme.rawValue {
                                        Circle()
                                            .strokeBorder(theme.color.opacity(0.45), lineWidth: 2.5)
                                            .frame(width: 44, height: 44)
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 13, weight: .heavy))
                                            .foregroundColor(.white)
                                    }
                                }
                                .frame(width: 44, height: 44)
                                Text(theme.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(accentRaw == theme.rawValue ? Palette.textPrimary : Palette.textTertiary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PressableButtonStyle(scale: 0.9))
                        .accessibilityLabel(theme.title)
                    }
                }
            }
            .padding(.vertical, 4)

            SettingsDivider()

            Toggle(isOn: $dynamicPlayerColor) {
                SettingsLabel(
                    title: "Цвет плеера из обложки",
                    subtitle: "Плеер окрашивается в цвета текущего трека"
                )
            }

            SettingsDivider()

            Toggle(isOn: $motionArtwork) {
                SettingsLabel(
                    title: "Живые обложки",
                    subtitle: "Обложка плавно движется в плеере и на экране блокировки (iOS 26). Где есть — видео-обложки из Apple Music"
                )
            }
        }
    }

    // MARK: - Обложки

    private var coversSection: some View {
        SettingsGroup(
            title: "Обложки",
            footer: "У каждой песни свой цвет: он берётся из обложки. Рамка и свечение подчёркивают, что песни — отдельные произведения."
        ) {
            Toggle(isOn: $artworkFrames) {
                SettingsLabel(
                    title: "Рамки",
                    subtitle: "Обложки в карточках — в рамке с паспарту, как картины"
                )
            }
            SettingsDivider()
            Toggle(isOn: $artworkGlow) {
                SettingsLabel(
                    title: "Цветное свечение",
                    subtitle: "Тень под обложкой — цвета самой обложки"
                )
            }
            SettingsDivider()
            Toggle(isOn: $fullScreenArtwork) {
                SettingsLabel(
                    title: "Обложка во весь экран",
                    subtitle: "В плеере — от края до края сверху. Выключите, чтобы вернуть квадрат посередине"
                )
            }
        }
    }

    // MARK: - Воспроизведение

    private var playbackSection: some View {
        SettingsGroup(title: "Воспроизведение") {
            HStack(spacing: 12) {
                SettingsLabel(
                    title: "Плавный переход",
                    subtitle: "Конец песни затихает, а следующая плавно нарастает"
                )
                Spacer(minLength: 8)
                Picker("Плавный переход", selection: $crossfadeSeconds) {
                    Text("Выкл").tag(0.0)
                    Text("3 с").tag(3.0)
                    Text("6 с").tag(6.0)
                    Text("10 с").tag(10.0)
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            .onChange(of: crossfadeSeconds) { value in
                if value > 0 { songGapSeconds = 0 }
            }
            SettingsDivider()
            HStack(spacing: 12) {
                SettingsLabel(
                    title: "Тишина между песнями",
                    subtitle: "Песня отзвучит, пара секунд тишины — и следующая. Вместо плавного перехода"
                )
                Spacer(minLength: 8)
                Picker("Тишина между песнями", selection: $songGapSeconds) {
                    Text("Выкл").tag(0.0)
                    Text("2 с").tag(2.0)
                    Text("3 с").tag(3.0)
                    Text("5 с").tag(5.0)
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            .onChange(of: songGapSeconds) { value in
                if value > 0 { crossfadeSeconds = 0 }
            }
            SettingsDivider()
            Toggle(isOn: $normalizeVolume) {
                SettingsLabel(
                    title: "Одинаковая громкость",
                    subtitle: "Тихие треки чуть громче, громкие тише — без скачков между песнями (со следующего трека)"
                )
            }
            SettingsDivider()
            Toggle(isOn: $trackPlaque) {
                SettingsLabel(
                    title: "Табличка при старте песни",
                    subtitle: "На несколько секунд показывает название, исполнителя, альбом и год — как подпись к картине"
                )
            }
            SettingsDivider()
            NavigationLink {
                EqualizerView()
            } label: {
                SettingsNavigationRow(
                    title: "Эквалайзер",
                    subtitle: equalizer.summary,
                    icon: "slider.vertical.3"
                )
            }
            .buttonStyle(.plain)
            SettingsDivider()
            Toggle(isOn: $autoDownloadFavorites) {
                SettingsLabel(
                    title: "Скачивать избранное",
                    subtitle: "Треки с ♥ автоматически сохраняются для офлайна"
                )
            }
            SettingsDivider()
            Button {
                showClearHistory = true
            } label: {
                SettingsNavigationRow(
                    title: "Очистить историю",
                    subtitle: "Записей: \(history.entries.count)",
                    icon: "clock.arrow.circlepath"
                )
            }
            .buttonStyle(.plain)
            .disabled(history.entries.isEmpty)
            SettingsDivider()
            NavigationLink {
                AppLogView()
            } label: {
                SettingsNavigationRow(
                    title: "Журнал воспроизведения",
                    subtitle: "Если песни не играют — скопируйте и пришлите",
                    icon: "list.bullet.rectangle"
                )
            }
            .buttonStyle(.plain)
            SettingsDivider()
            NavigationLink {
                SelfTestView()
            } label: {
                SettingsNavigationRow(
                    title: "Проверка приложения",
                    subtitle: "8 песен подряд, пауза, перемотка, кэш, радио — с отчётом",
                    icon: "checkmark.seal"
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Быстрые кнопки

    @ViewBuilder
    private var quickButtonsSection: some View {
        if #available(iOS 17.0, *) {
            SettingsGroup(title: "Виджет и быстрые кнопки") {
                NavigationLink {
                    QuickButtonsView()
                } label: {
                    SettingsNavigationRow(
                        title: "Как их поставить",
                        subtitle: "Экран «Домой», Пункт управления, кнопка действия",
                        icon: "switch.2"
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Регион

    /// Фильтр содержания для того, что приложение подбирает само
    private var filterSection: some View {
        SettingsGroup(
            title: "Фильтр песен",
            footer: "Действует там, где песни подбирает приложение: радио по жанру и настроению, «Моя волна», «Похожие». Поиск, чарты и ваша медиатека не фильтруются."
        ) {
            Toggle(isOn: $filterExplicit) {
                SettingsLabel(
                    title: "Без ненормативной лексики",
                    subtitle: "Пропускать песни с пометкой Explicit в Apple Music"
                )
            }

            SettingsDivider()

            Toggle(isOn: $filterDark) {
                SettingsLabel(
                    title: "Без сатанинского и оккультного",
                    subtitle: "Пропускать песни с такой тематикой в названии и такие группы; скрыть станцию «Метал»"
                )
            }
            .onChange(of: filterDark) { _ in
                RadioPlayer.shared.reloadGenres()
            }
        }
        // Переключили здесь — переключится на всех своих устройствах
        .onChange(of: [filterExplicit, filterDark]) { _ in
            Account.shared.settingChanged()
        }
    }

    private var regionSection: some View {
        SettingsGroup(
            title: "Регион",
            footer: "От региона зависят чарты, «Популярное» в радио и подборки «Моей волны». Звук берётся с YouTube и от региона не зависит."
        ) {
            NavigationLink {
                RegionSettingsView()
            } label: {
                SettingsNavigationRow(
                    title: "Мой регион",
                    subtitle: charts.isHomeRegionManual ? charts.homeRegion.title : "Автоматически · \(charts.homeRegion.title)",
                    icon: "globe"
                )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - ИИ

    private var aiSection: some View {
        SettingsGroup(
            title: "ИИ: ассистент и умные названия",
            footer: "С ключом вкладка «Ассистент» отвечает на вопросы о музыке и собирает плейлисты по любому описанию, а скачанные с YouTube треки получают чистые названия. Ключ хранится только на устройстве; в запросы ассистента уходят ваши сообщения и короткий список часто слушаемых песен — чтобы советы были по вкусу."
        ) {
            Picker("Провайдер", selection: $selectedAIProvider) {
                Text("Gemini").tag("gemini")
                Text("ChatGPT").tag("chatgpt")
                Text("Claude").tag("claude")
            }
            .pickerStyle(.segmented)

            switch selectedAIProvider {
            case "chatgpt":
                AppTextField(title: "OpenAI API Key", text: $openaiApiKey, isSecure: true)
            case "claude":
                AppTextField(title: "Anthropic API Key", text: $anthropicApiKey, isSecure: true)
            default:
                AppTextField(title: "Gemini API Key", text: $geminiApiKey, isSecure: true)

                Button {
                    checkingKey = true
                    keyReport = []
                    let key = geminiApiKey
                    Task {
                        let report = await GeminiKeyCheck.run(apiKey: key)
                        await MainActor.run {
                            keyReport = report
                            checkingKey = false
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if checkingKey {
                            ProgressView()
                        } else {
                            Image(systemName: "checkmark.shield")
                        }
                        Text(checkingKey ? "Проверяем ключ…" : "Проверить ключ")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(accent)
                }
                .disabled(checkingKey || geminiApiKey.isEmpty)

                ForEach(keyReport) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: item.state == .ok ? "checkmark.circle.fill"
                              : (item.state == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill"))
                            .foregroundColor(item.state == .ok ? .green : (item.state == .warning ? .orange : Palette.danger))
                        Text(item.text)
                            .font(.appCaption)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                SettingsDivider()

                Toggle(isOn: $aiCoverExtend) {
                    SettingsLabel(
                        title: "Дорисовывать обложки",
                        subtitle: "Обложка во весь экран: Gemini продолжает картинку вверх и вниз, сама обложка не меняется. Каждая — один раз, только песни, открытые в плеере. Платно: около 4 центов за обложку, нужен платный тариф Gemini"
                    )
                }
            }
        }
    }

    // MARK: - Хранилище

    private var storageSection: some View {
        let size = downloads.localTracks.reduce(Int64(0)) { $0 + $1.size }

        return SettingsGroup(title: "Хранилище") {
            HStack {
                SettingsLabel(
                    title: "Скачанная музыка",
                    subtitle: "\(Formatters.tracks(downloads.localTracks.count)) · \(Formatters.bytes(size))"
                )
                Spacer()
            }
            SettingsDivider()
            Button {
                showClearDownloads = true
            } label: {
                HStack {
                    Text("Удалить всё скачанное")
                        .font(.appRowTitle)
                        .foregroundColor(Palette.danger)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(downloads.localTracks.isEmpty)
            .opacity(downloads.localTracks.isEmpty ? 0.4 : 1)
        }
    }

    // MARK: - О приложении

    private var aboutSection: some View {
        VStack(spacing: 6) {
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
            Text("CloudPlayer \(appVersion)")
                .font(.appHeadline)
                .foregroundColor(Palette.textPrimary)
            Text("Ваша музыка из YouTube, Apple Music и «Файлов» — без подписок")
                .font(.appCaption)
                .foregroundColor(Palette.textTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return build.isEmpty ? version : "\(version) (\(build))"
    }
}

// MARK: - Компоненты настроек

struct SettingsGroup<Content: View>: View {
    let title: String
    var footer: String? = nil
    let content: Content

    init(title: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 12, weight: .semibold))
                .tracking(0.8)
                .foregroundColor(Palette.textTertiary)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: 12) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .cardBackground()

            if let footer = footer {
                Text(footer)
                    .font(.appCaption)
                    .foregroundColor(Palette.textTertiary)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SettingsLabel: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.appRowTitle)
                .foregroundColor(Palette.textPrimary)
            if let subtitle = subtitle {
                Text(subtitle)
                    .font(.appSubheadline)
                    .foregroundColor(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SettingsNavigationRow: View {
    let title: String
    var subtitle: String? = nil
    let icon: String
    var isConnected: Bool? = nil
    /// Значок справа: стрелка — откроется страница, «…» — меню
    var symbol: String? = "chevron.right"

    @Environment(\.accent) private var accent

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(accent)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(accent.opacity(0.15)))
            SettingsLabel(title: title, subtitle: subtitle)
            Spacer()
            if let isConnected = isConnected {
                Circle()
                    .fill(isConnected ? Palette.success : Palette.textTertiary)
                    .frame(width: 8, height: 8)
            }
            if let symbol = symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Palette.textTertiary)
            }
        }
        .contentShape(Rectangle())
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Palette.stroke)
            .frame(height: 1)
    }
}
