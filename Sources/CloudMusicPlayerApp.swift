import SwiftUI
import AVFoundation
import UserNotifications

@main
struct CloudMusicPlayerApp: App {
    @Environment(\.scenePhase) private var scenePhase
    
    init() {
        setupBackgroundAudio()
        // Подписки на исполнителей: фоновая проверка релизов и нажатия на уведомления
        ArtistFollows.registerBackgroundTask()
        UNUserNotificationCenter.current().delegate = NotificationRouter.shared
        _ = YouTubeSessionManager.shared
        // История и цвет обложки следят за текущим треком с самого старта
        _ = ListeningHistory.shared
        _ = NowPlayingArtwork.shared
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                .themed()
                .onOpenURL { url in
                    TelegramShareManager.shared.handleIncomingAudioURL(url)
                }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                ArtistFollows.shared.checkIfNeeded()
                // Избранное, которое ещё не скачано, — докачиваем (через несколько секунд, чтобы не мешать запуску музыки)
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
                    PlaylistManager.shared.downloadMissingFavorites()
                }
            case .background:
                ArtistFollows.scheduleBackgroundRefresh()
            default:
                break
            }
        }
    }
    
    /// Настройка фонового воспроизведения аудио на уровне старта приложения
    private func setupBackgroundAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            print("AVAudioSession успешно настроен для фонового аудио.")
        } catch {
            print("Ошибка при начальной настройке AVAudioSession: \(error.localizedDescription)")
        }
    }
}
