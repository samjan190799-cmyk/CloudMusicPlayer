import SwiftUI
import MusicKit
import UIKit

/// Состояние доступа к каталогу Apple Music (только метаданные, без воспроизведения)
@MainActor
final class AppleMusicAccess: ObservableObject {
    static let shared = AppleMusicAccess()

    @Published private(set) var status: MusicAuthorization.Status = MusicAuthorization.currentStatus

    var isAuthorized: Bool { status == .authorized }

    private init() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        let current = MusicAuthorization.currentStatus
        if current != status {
            status = current
            Task { await AppleMusicCatalog.shared.resetMisses() }
        }
    }

    /// Системный запрос доступа; если доступ уже запрещён — открываем настройки iOS
    func requestAccess() {
        switch status {
        case .denied, .restricted:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        default:
            Task {
                let result = await MusicAuthorization.request()
                status = result
                await AppleMusicCatalog.shared.resetMisses()
            }
        }
    }
}

/// Раздел «Apple Music» в настройках
struct AppleMusicSettingsSection: View {
    @ObservedObject private var access = AppleMusicAccess.shared
    @AppStorage(AppleMusicCatalog.settingKey) private var enabled = true
    @Environment(\.accent) private var accent

    var body: some View {
        SettingsGroup(
            title: "Apple Music",
            footer: "Только данные каталога: официальные обложки, альбом, год, жанр и описание. Музыка по-прежнему играет из ваших источников — подписка не нужна."
        ) {
            Toggle(isOn: $enabled) {
                SettingsLabel(
                    title: "Обложки и данные",
                    subtitle: "Официальные обложки для треков с YouTube и раздел «Об альбоме»"
                )
            }

            SettingsDivider()
            NavigationLink {
                FollowedArtistsView()
            } label: {
                SettingsNavigationRow(
                    title: "Подписки на исполнителей",
                    subtitle: "Уведомления о новых песнях и альбомах",
                    icon: "bell.fill"
                )
            }
            .buttonStyle(.plain)

            if enabled {
                SettingsDivider()
                if access.status == .authorized {
                    HStack(spacing: 12) {
                        statusIcon("checkmark.seal.fill", color: Palette.success)
                        SettingsLabel(title: "Доступ разрешён", subtitle: "Данные подтягиваются автоматически")
                        Spacer()
                    }
                } else {
                    Button {
                        access.requestAccess()
                    } label: {
                        SettingsNavigationRow(
                            title: isDenied ? "Доступ запрещён" : "Разрешить доступ",
                            subtitle: isDenied ? "Откройте настройки iOS → Медиа и Apple Music" : "Системный запрос к каталогу Apple Music",
                            icon: "music.note"
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onChange(of: enabled) { _ in
            Task { await AppleMusicCatalog.shared.resetMisses() }
        }
        .onAppear { access.refresh() }
    }

    private var isDenied: Bool {
        access.status == .denied || access.status == .restricted
    }

    private func statusIcon(_ name: String, color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .semibold))
            .foregroundColor(color)
            .frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.opacity(0.15)))
    }
}

/// Одноразовая карточка на главной: предложить официальные обложки из Apple Music
struct AppleMusicPromptCard: View {
    @ObservedObject private var access = AppleMusicAccess.shared
    @AppStorage(AppleMusicCatalog.settingKey) private var enabled = true
    @AppStorage("appleMusicPromptDismissed") private var dismissed = false
    @Environment(\.accent) private var accent

    var body: some View {
        if enabled && !dismissed && access.status == .notDetermined {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "music.note")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(LinearGradient(colors: [accent, accent.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text("Официальные обложки")
                        .font(.appRowTitle)
                        .foregroundColor(Palette.textPrimary)
                    Text("Подтянем обложки, год, жанр и описание альбома из каталога Apple Music. Подписка не нужна.")
                        .font(.appSubheadline)
                        .foregroundColor(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        Button("Разрешить") {
                            access.requestAccess()
                        }
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(accent))

                        Button("Не сейчас") {
                            withAnimation { dismissed = true }
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .glass(cornerRadius: Metrics.cardRadius)
            .padding(.horizontal, Metrics.screenPadding)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
}
