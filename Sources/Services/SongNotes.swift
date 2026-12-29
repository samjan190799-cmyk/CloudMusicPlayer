import Foundation
import Combine

/// Личные заметки к песням: «слушал на море», «песня с нашей свадьбы».
/// Хранятся в UserDefaults по id трека и видны в «Истории трека» и «Песне дня». Вошли в аккаунт — они и на iPad (`SharedExtras`)
final class SongNotes: ObservableObject {
    static let shared = SongNotes()

    private static let storageKey = "songNotes"
    /// Сколько знаков хранить в одной заметке
    static let maxLength = 1000

    @Published private(set) var notes: [String: String]

    private init() {
        notes = UserDefaults.standard.dictionary(forKey: Self.storageKey) as? [String: String] ?? [:]
    }

    func note(for trackID: String) -> String? {
        let text = notes[trackID]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    /// Пустая заметка удаляется
    func setNote(_ text: String, for trackID: String) {
        let trimmed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxLength))
        if trimmed.isEmpty {
            guard notes[trackID] != nil else { return }
            notes[trackID] = nil
        } else {
            guard notes[trackID] != trimmed else { return }
            notes[trackID] = trimmed
        }
        UserDefaults.standard.set(notes, forKey: Self.storageKey)
    }

    /// Заметки, собранные со всех устройств
    func replace(with next: [String: String]) {
        guard next != notes else { return }
        notes = next
        UserDefaults.standard.set(notes, forKey: Self.storageKey)
    }
}
