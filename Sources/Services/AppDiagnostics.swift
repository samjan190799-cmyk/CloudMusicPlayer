import Foundation
import MetricKit

/// Почему приложение закрывалось. Отчёты присылает сама iOS (MetricKit):
/// о сбое — при следующем запуске, о выгрузках в фоне (нехватка памяти, лимиты) — раз в сутки.
/// Сюда же приложение пишет, в чём iOS отказала ему в фоне (`remember`).
/// Записи хранятся между запусками и видны в Настройки → «Журнал воспроизведения».
final class AppDiagnostics: NSObject, MXMetricManagerSubscriber {
    static let shared = AppDiagnostics()

    private static let notesKey = "appDiagnosticsNotes"
    private static let limit = 30

    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM HH:mm"
        return formatter
    }()

    func start() {
        let notes = UserDefaults.standard.stringArray(forKey: Self.notesKey) ?? []
        if !notes.isEmpty {
            AppLog.shared.append("Из прошлых запусков:")
            notes.suffix(10).forEach { AppLog.shared.append("  " + $0) }
        }
        MXMetricManager.shared.add(self)
    }

    // MARK: Сбои и зависания (приходят при следующем запуске)

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                var parts: [String] = []
                if let reason = crash.terminationReason, !reason.isEmpty { parts.append(reason) }
                if let type = crash.exceptionType { parts.append("исключение \(type)") }
                if let code = crash.exceptionCode { parts.append("код \(code)") }
                if let signal = crash.signal { parts.append("сигнал \(signal)") }
                let detail = parts.isEmpty ? "" : ": " + parts.joined(separator: ", ")
                note("💥 Сбой приложения (версия \(crash.applicationVersion))\(detail)", date: payload.timeStampEnd)
            }
            for hang in payload.hangDiagnostics ?? [] {
                let seconds = hang.hangDuration.converted(to: .seconds).value
                note("⏳ Зависание на \(String(format: "%.1f", seconds)) с (версия \(hang.applicationVersion))", date: payload.timeStampEnd)
            }
        }
    }

    // MARK: Закрытия за сутки (почему iOS выгружала приложение)

    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            guard let exits = payload.applicationExitMetrics else { continue }
            let background = exits.backgroundExitData
            var inBackground: [String] = []
            func add(_ count: Int, _ title: String, to list: inout [String]) {
                if count > 0 { list.append("\(title) — \(count)") }
            }
            add(background.cumulativeMemoryPressureExitCount, "системе не хватило памяти", to: &inBackground)
            add(background.cumulativeMemoryResourceLimitExitCount, "превышен лимит памяти", to: &inBackground)
            add(background.cumulativeSuspendedWithLockedFileExitCount, "усыплено с занятым файлом", to: &inBackground)
            add(background.cumulativeBackgroundTaskAssertionTimeoutExitCount, "фоновая задача не завершилась", to: &inBackground)
            add(background.cumulativeCPUResourceLimitExitCount, "превышен лимит процессора", to: &inBackground)
            add(background.cumulativeAppWatchdogExitCount, "сторож системы", to: &inBackground)
            add(background.cumulativeBadAccessExitCount + background.cumulativeIllegalInstructionExitCount, "сбой", to: &inBackground)
            add(background.cumulativeAbnormalExitCount, "аварийно", to: &inBackground)
            if !inBackground.isEmpty {
                note("📊 Закрытия в фоне за сутки: " + inBackground.joined(separator: ", "), date: payload.timeStampEnd)
            }

            let foreground = exits.foregroundExitData
            var onScreen: [String] = []
            add(foreground.cumulativeMemoryResourceLimitExitCount, "превышен лимит памяти", to: &onScreen)
            add(foreground.cumulativeAppWatchdogExitCount, "сторож системы", to: &onScreen)
            add(foreground.cumulativeBadAccessExitCount + foreground.cumulativeIllegalInstructionExitCount, "сбой", to: &onScreen)
            add(foreground.cumulativeAbnormalExitCount, "аварийно", to: &onScreen)
            if !onScreen.isEmpty {
                note("📊 Закрытия на экране за сутки: " + onScreen.joined(separator: ", "), date: payload.timeStampEnd)
            }
        }
    }

    /// Записать то, что понадобится и после перезапуска: обычный журнал живёт только в памяти
    func remember(_ text: String) {
        note(text, date: Date())
    }

    private func note(_ text: String, date: Date) {
        let line = "\(formatter.string(from: date)) \(text)"
        var notes = UserDefaults.standard.stringArray(forKey: Self.notesKey) ?? []
        notes.append(line)
        if notes.count > Self.limit {
            notes.removeFirst(notes.count - Self.limit)
        }
        UserDefaults.standard.set(notes, forKey: Self.notesKey)
        AppLog.shared.append(line)
    }
}
