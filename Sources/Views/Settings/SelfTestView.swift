import SwiftUI
import UIKit

/// Настройки → «Проверка приложения»: прогон самопроверки на этом телефоне с отчётом по шагам
struct SelfTestView: View {
    @ObservedObject private var test = AppSelfTest.shared
    @Environment(\.accent) private var accent
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                intro
                runButton
                if test.isRunning {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(test.stage.isEmpty ? "Проверяем…" : test.stage)
                            .font(.appBody)
                            .foregroundColor(Palette.textSecondary)
                    }
                    .padding(.horizontal, 4)
                }
                if !test.steps.isEmpty {
                    summary
                    stepsList
                }
            }
            .padding(Metrics.screenPadding)
            .padding(.bottom, 30)
        }
        .scrollIndicators(.hidden)
        .background(AppBackground())
        .appNavigationBar(title: "Проверка приложения")
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Приложение само включит 8 песен подряд и проверит, что каждая стартует быстро и играет без остановок, а память и соединения не копятся. Ещё — пауза, перемотка, повтор, тишина между песнями, кэш, эквалайзер, тексты, эфир и «Радио по жанру» (8 песен подряд).")
                .font(.appBody)
                .foregroundColor(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text("8–12 минут, без звука. Нужен интернет. Текущая очередь заменится; история и настройки вернутся как были.")
                .font(.appCaption)
                .foregroundColor(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(cornerRadius: 18)
    }

    private var runButton: some View {
        Button {
            HapticManager.shared.triggerSelection()
            Task { await test.run(full: false) }
        } label: {
            Label(test.isRunning ? "Идёт проверка…" : (test.steps.isEmpty ? "Начать проверку" : "Проверить ещё раз"),
                  systemImage: "checkmark.seal")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Capsule().fill(accent))
        }
        .buttonStyle(PressableButtonStyle(scale: 0.97))
        .disabled(test.isRunning)
        .opacity(test.isRunning ? 0.6 : 1)
    }

    private var summary: some View {
        HStack(spacing: 14) {
            Text("✅ \(test.passedCount)")
            Text("❌ \(test.failedCount)")
            Text("⚠️ \(test.warningCount)")
            Spacer()
            if test.finishedAt != nil {
                Button {
                    UIPasteboard.general.string = test.report
                    copied = true
                    HapticManager.shared.triggerSelection()
                } label: {
                    Label(copied ? "Скопировано" : "Скопировать отчёт", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(accent)
                }
                .buttonStyle(.plain)
            }
        }
        .font(.system(size: 16, weight: .bold, design: .rounded))
        .foregroundColor(Palette.textPrimary)
        .padding(.horizontal, 4)
    }

    private var stepsList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(test.steps) { step in
                HStack(alignment: .top, spacing: 10) {
                    Text(AppSelfTest.mark(step.outcome))
                        .font(.system(size: 15))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(step.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Palette.textPrimary)
                        Text(step.detail)
                            .font(.appCaption)
                            .foregroundColor(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 14)
                if step.id != test.steps.last?.id {
                    Divider().padding(.leading, 40)
                }
            }
        }
        .glass(cornerRadius: 18)
        .onChange(of: test.isRunning) { running in
            if running { copied = false }
        }
    }
}
