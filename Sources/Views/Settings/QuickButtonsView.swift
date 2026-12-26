import ActivityKit
import SwiftUI
import UserNotifications

/// Настройки → «Виджет и быстрые кнопки»: какие есть и как поставить их на экран «Домой», в Пункт управления,
/// на экран блокировки и на кнопку действия. Сделать это за человека приложение не может, поэтому страница показывает по шагам
struct QuickButtonsView: View {
    @Environment(\.accent) private var accent
    @Environment(\.scenePhase) private var scenePhase
    @State private var permission: UNAuthorizationStatus? = nil
    /// Разрешено ли показывать карточку Shazam. nil — на этой версии iOS её нет
    @State private var showsCard: Bool? = nil

    private struct Place: Identifiable {
        let title: String
        let icon: String
        let steps: [String]

        var id: String { title }
    }

    private static let widget = Place(title: "Виджет", icon: "apps.iphone", steps: [
        "Подержите палец на пустом месте экрана «Домой»",
        "Нажмите «Изменить» → «Добавить виджет»",
        "Наберите в поиске CloudPlayer и выберите размер"
    ])

    private static let places = [
        Place(title: "Пункт управления", icon: "switch.2", steps: [
            "Смахните вниз из правого верхнего угла экрана",
            "Подержите палец на пустом месте между кнопками",
            "Нажмите появившуюся внизу кнопку добавления и наберите в поиске CloudPlayer"
        ]),
        Place(title: "Кнопка действия", icon: "button.horizontal.top.press", steps: [
            "Откройте Настройки iPhone → «Кнопка действия»",
            "Листайте вбок до элементов управления",
            "Нажмите кнопку выбора под картинкой и найдите CloudPlayer"
        ]),
        Place(title: "Экран блокировки", icon: "lock.iphone", steps: [
            "Подержите палец на экране блокировки → «Настроить»",
            "Нажмите «–» на фонарике или камере, потом «+»",
            "Найдите CloudPlayer",
            "Плеер с кнопками ставится там же, под часами"
        ])
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("Shazam, «Моя волна», ♥ и другие действия одним нажатием. Музыка и Shazam включаются, не открывая приложение.")
                    .font(.appBody)
                    .foregroundColor(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)

                steps(Self.widget)
                if #available(iOS 18.0, *) {
                    ForEach(Self.places) { place in
                        steps(place)
                    }
                } else {
                    oldSystem
                }

                buttons("Не открывают приложение", QuickButton.allCases.filter { $0.staysInBackground })
                buttons(
                    "Открывают сразу на нужном месте",
                    QuickButton.allCases.filter { !$0.staysInBackground },
                    footer: "Перед «Ссылкой из YouTube» iPhone спросит, можно ли её вставить. Чтобы не спрашивал каждый раз, на странице CloudPlayer в настройках iPhone разрешите вставку из других приложений: этот пункт появится там после первого вопроса."
                )
                card
                answers
            }
            .padding(Metrics.screenPadding)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .appNavigationBar(title: "Виджет и кнопки")
        // Разрешения могли поменять в настройках iPhone и вернуться сюда
        .task(id: scenePhase) {
            if #available(iOS 18.0, *) { showsCard = ActivityAuthorizationInfo().areActivitiesEnabled }
            permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
    }

    // MARK: Куда поставить

    private func steps(_ place: Place) -> some View {
        SettingsGroup(title: place.title) {
            HStack(alignment: .top, spacing: 14) {
                icon(place.icon)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(place.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(index + 1).")
                                .monospacedDigit()
                                .foregroundColor(Palette.textTertiary)
                            Text(step)
                                .foregroundColor(Palette.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.appBody)
                    }
                }
            }
        }
    }

    private var oldSystem: some View {
        SettingsGroup(title: "Где найти") {
            Text("Свои кнопки в Пункте управления и на экране блокировки появились в iOS 18. На этой версии все действия есть в приложении «Команды» в разделе CloudPlayer: оттуда их можно вынести на экран «Домой» и на кнопку действия.")
                .font(.appBody)
                .foregroundColor(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Какие есть

    private func buttons(_ title: String, _ list: [QuickButton], footer: String? = nil) -> some View {
        SettingsGroup(title: title, footer: footer) {
            ForEach(list) { button in
                if button != list.first { SettingsDivider() }
                HStack(spacing: 14) {
                    icon(button.icon)
                    SettingsLabel(title: button.title, subtitle: button.caption)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .semibold))
            .foregroundColor(accent)
            .frame(width: 40, height: 40)
            .background(Circle().fill(accent.opacity(0.14)))
    }

    // MARK: Карточка Shazam

    @ViewBuilder
    private var card: some View {
        if let showsCard = showsCard {
            SettingsGroup(
                title: "Shazam поверх других программ",
                footer: showsCard ? "Если iPhone спросит, разрешать ли CloudPlayer «Эфир активности», согласитесь: без карточки он не даёт слушать в фоне. Если на этом же iPhone играет видео, карточка может попросить нажать ещё раз." : nil
            ) {
                if showsCard {
                    HStack(spacing: 14) {
                        icon("shazam.logo.fill")
                        SettingsLabel(title: "Слушает, не открывая приложение", subtitle: "Песня появится в Dynamic Island и на экране блокировки, там же ♥ и «Слушать»")
                    }
                } else {
                    action("Пока открывает приложение", "Чтобы слушал поверх других программ, включите «Эфир активности» в настройках iPhone", icon: "shazam.logo.fill") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
            }
        }
    }

    // MARK: Ответ кнопок

    @ViewBuilder
    private var answers: some View {
        if let permission = permission {
            SettingsGroup(
                title: "Ответ кнопок",
                footer: "Приложения на экране нет, поэтому о том, что песня в избранном или музыка не включилась, скажет короткое уведомление без звука. Через несколько секунд оно исчезнет само."
            ) {
                switch permission {
                case .notDetermined:
                    action("Показывать ответ", "iPhone спросит разрешение на уведомления") {
                        Task {
                            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                            self.permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                        }
                    }
                case .denied:
                    action("Ответ не показывается", "Уведомления выключены. Включить их можно в настройках iPhone") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                default:
                    HStack(spacing: 14) {
                        icon("checkmark")
                        SettingsLabel(title: "Ответ показывается", subtitle: "Например: ♥ «Название песни» — в избранном")
                    }
                }
            }
        }
    }

    private func action(_ title: String, _ subtitle: String, icon name: String = "bell.badge", perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 14) {
                icon(name)
                SettingsLabel(title: title, subtitle: subtitle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Palette.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
