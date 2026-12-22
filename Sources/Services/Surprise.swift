import Foundation
import SwiftUI

/// Анимация сюрприза
enum SurpriseEffect: String, Codable, CaseIterable, Identifiable {
    case hearts
    case confetti
    case fireworks
    case stars

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hearts: return "Сердечки"
        case .confetti: return "Конфетти"
        case .fireworks: return "Салют"
        case .stars: return "Звёзды"
        }
    }

    var emoji: String {
        switch self {
        case .hearts: return "❤️"
        case .confetti: return "🎉"
        case .fireworks: return "🎆"
        case .stars: return "✨"
        }
    }
}

/// Послание-сюрприз. Хранится только на этом телефоне (UserDefaults), в код и в сеть не попадает
struct SurpriseNote: Codable, Equatable {
    var title: String
    var message: String
    var signature: String
    var effect: SurpriseEffect
    /// Песня, которая включится, когда подарок откроют
    var song: PlaylistTrack?
    /// Надписи у подарка и на кнопке — на языке послания (пусто — по-русски)
    var giftTitle: String? = nil
    var giftHint: String? = nil
    var closeTitle: String? = nil
}

/// Тайный сюрприз: «заряжается» скрытым входом в Настройках (5 нажатий на заголовок) и показывается
/// один раз — при следующем открытии приложения (после того как его свернули или закрыли)
@MainActor
final class SurpriseCenter: ObservableObject {
    static let shared = SurpriseCenter()

    private struct Stored: Codable {
        var note: SurpriseNote
        var armedAt: Date?
        /// Приложение уже уходило в фон после «зарядки» — следующее открытие и есть «то самое»
        var ready = false
    }

    private static let storageKey = "surprise.v1"
    /// Чтобы сюрприз не выскочил у того, кто только что его зарядил и сразу вернулся проверить
    private static let minimumDelay: TimeInterval = 20

    /// Послание на экране (зарядка — по-настоящему, или «Посмотреть, как будет»)
    @Published private(set) var presenting: SurpriseNote? = nil
    private var presentingIsReal = false
    @Published private(set) var draft: SurpriseNote
    @Published private(set) var isArmed = false

    private var stored: Stored?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let saved = try? JSONDecoder().decode(Stored.self, from: data) {
            stored = saved
            draft = saved.note
            isArmed = saved.armedAt != nil
        } else {
            draft = SurpriseNote(title: "", message: "", signature: "", effect: .hearts, song: nil)
        }
    }

    // MARK: Зарядка

    func arm(_ note: SurpriseNote) {
        stored = Stored(note: note, armedAt: Date(), ready: false)
        draft = note
        isArmed = true
        save()
    }

    func disarm() {
        guard var current = stored else { return }
        current.armedAt = nil
        current.ready = false
        stored = current
        isArmed = false
        save()
    }

    /// Посмотреть, как будет выглядеть (сюрприз остаётся заряженным)
    func preview(_ note: SurpriseNote) {
        presentingIsReal = false
        presenting = note
    }

    // MARK: Встроенный сюрприз

    /// Встроенное послание: JSON `SurpriseNote` в base64 — чтобы текст не читался в коде с первого взгляда
    /// и не находился поиском (репозиторий открытый). Пусто — встроенного сюрприза нет
    private static let builtInEncoded = "eyJ0aXRsZSI6ICLVjdWr1oDVpdWs1asg1oTWgNW41bvVvSIsICJtZXNzYWdlIjogItWH1bbVuNaA1bDVodWv1aHVrCDVpdW0INSx1b3Vv9Wu1bjWgtW2LCDVuNaAINaE1aXVpiDVuNaC1bbVpdW0IiwgInNpZ25hdHVyZSI6ICLVlNW4INS11bLVotW41oDVq9aBIiwgImVmZmVjdCI6ICJoZWFydHMiLCAiZ2lmdFRpdGxlIjogItWU1aXVpiDVsNWh1bTVodaAINWh1bbVodWv1bbVr9Wh1awiLCAiZ2lmdEhpbnQiOiAi1Y3VpdWy1bTVq9aAINW21b7VpdaA1asg1b7WgNWhIiwgImNsb3NlVGl0bGUiOiAi4p2k77iPINWH1bbVuNaA1bDVodWv1aHVrNW41oLVqdW11bjWgtW2In0="

    static var builtIn: SurpriseNote? {
        guard !builtInEncoded.isEmpty,
              let data = Data(base64Encoded: builtInEncoded),
              let note = try? JSONDecoder().decode(SurpriseNote.self, from: data) else { return nil }
        return note
    }

    /// Тайное место — долгое нажатие на приветствие на главной («Добрый день» и т. п.).
    /// Показывается каждый раз, сколько ни открывай
    @discardableResult
    func openBuiltIn() -> Bool {
        guard presenting == nil, let note = Self.builtIn else { return false }
        HapticManager.shared.triggerNotification(type: .success)
        presentingIsReal = false
        presenting = note
        return true
    }

    // MARK: Показ

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            guard var current = stored, current.armedAt != nil, !current.ready else { return }
            current.ready = true
            stored = current
            save()
        case .active:
            checkPending()
        default:
            break
        }
    }

    /// Пора ли показать: заряжен, после зарядки приложение уходило в фон и прошло хотя бы 20 секунд
    func checkPending() {
        guard presenting == nil, !AppSelfTest.isLaunchRequested, !ScreenshotTour.isRequested,
              let current = stored, let armedAt = current.armedAt, current.ready,
              Date().timeIntervalSince(armedAt) >= Self.minimumDelay else { return }
        presentingIsReal = true
        presenting = current.note
    }

    /// Послание закрыли: настоящий сюрприз больше не показывается (текст остаётся для новой зарядки)
    func finish() {
        if presentingIsReal {
            disarm()
        }
        presentingIsReal = false
        presenting = nil
    }

    private func save() {
        guard let stored = stored, let data = try? JSONEncoder().encode(stored) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}
