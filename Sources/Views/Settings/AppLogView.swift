import SwiftUI
import UIKit

/// Журнал воспроизведения: что происходило при поиске и запуске песен (для диагностики)
struct AppLogView: View {
    @State private var lines: [String] = []
    @Environment(\.accent) private var accent

    private let ticker = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if lines.isEmpty {
                        Text("Пока пусто. Включите песню — здесь появятся шаги поиска и загрузки звука.")
                            .font(.appSubheadline)
                            .foregroundColor(Palette.textSecondary)
                            .padding(.top, 20)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(line.contains("❌") || line.contains("ОШИБКА") || line.contains("LOGIN_REQUIRED") ? Palette.danger : Palette.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .id(index)
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.bottom, 24)
            }
            .onChange(of: lines.count) { count in
                if count > 0 {
                    proxy.scrollTo(count - 1, anchor: .bottom)
                }
            }
        }
        .background(AppBackground())
        .navigationTitle("Журнал")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button {
                        UIPasteboard.general.string = AppLog.shared.text
                        AppRouter.shared.showToast("Журнал скопирован", icon: "doc.on.doc")
                    } label: {
                        Label("Скопировать всё", systemImage: "doc.on.doc")
                    }
                    Button {
                        YouTubeService.shared.resetSession()
                        AppRouter.shared.showToast("Сессия YouTube сброшена", icon: "arrow.clockwise")
                    } label: {
                        Label("Сбросить сессию YouTube", systemImage: "arrow.clockwise")
                    }
                    Button(role: .destructive) {
                        AppLog.shared.clear()
                        lines = []
                    } label: {
                        Label("Очистить", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundColor(accent)
                }
            }
        }
        .onAppear { lines = AppLog.shared.recent }
        .onReceive(ticker) { _ in
            let fresh = AppLog.shared.recent
            if fresh != lines { lines = fresh }
        }
    }
}
