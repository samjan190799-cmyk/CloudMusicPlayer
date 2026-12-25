import SwiftUI
import AVFoundation
import UserNotifications

@main
struct CloudMusicPlayerApp: App {
    @Environment(\.scenePhase) private var scenePhase
    
    init() {
        // Отчёты iOS о сбоях и выгрузках приложения — в «Журнал воспроизведения»
        AppDiagnostics.shared.start()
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
                .task {
                    // CI в симуляторе: `-SelfTest` — прогнать самопроверку и выйти с кодом результата
                    if AppSelfTest.isLaunchRequested {
                        await AppSelfTest.shared.runFromLaunchArgument()
                    } else if ScreenshotTour.isRequested {
                        // CI: обойти экраны для скриншотов (светлая и тёмная тема) и выйти
                        await ScreenshotTour.run()
                    } else {
                        // Холодный запуск: заряженный сюрприз — после первого кадра
                        try? await Task.sleep(nanoseconds: 900_000_000)
                        SurpriseCenter.shared.checkPending()
                        // Приложение закрыли, пока ассистент собирал плейлист, — доделает
                        MusicAssistant.resumeAfterLaunch()
                    }
                }
        }
        .onChange(of: scenePhase) { phase in
            SurpriseCenter.shared.scenePhaseChanged(phase)
            switch phase {
            case .active:
                ArtistFollows.shared.checkIfNeeded()
                // Локальный прокси звука мог «уснуть» вместе с приложением
                StreamProxy.shared.wake()
                // Программа плеера YouTube — снова в памяти: на паузе в фоне её освобождают
                Task.detached(priority: .utility) { await YouTubeLinks.shared.warmUp() }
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
