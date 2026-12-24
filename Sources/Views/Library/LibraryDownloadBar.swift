import SwiftUI

/// Сколько песен медиатеки уже на iPhone, кнопка «Докачать» и ход загрузки (просьба владельца:
/// «если не всё скачано, то кнопка докачать, и я должен видеть прогресс»).
/// Отдельный вид: проценты меняются часто, перерисовывается он, а не весь список песен
struct LibraryDownloadBar: View {
    /// Сколько песен в списке
    let total: Int
    /// Те из них, которых нет на iPhone
    let missing: [PlayerTrack]
    /// Открыть «Скачанное»: там каждая загрузка отдельно и причины неудач
    let onShowDetails: () -> Void

    @ObservedObject private var downloads = DownloadManager.shared
    @Environment(\.accent) private var accent

    var body: some View {
        let batch = downloads.batch
        // Пока пачка идёт, неудачные из неё не предлагаем: повторить их можно, когда она закончится
        let waiting = missing.filter {
            TrackActions.canDownload($0) && !(batch.isActive && downloads.failedDownloads[$0.id] != nil)
        }

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("\(Formatters.tracks(total)) · \(readyText)")
                    .font(.appCaption)
                    .foregroundColor(Palette.textTertiary)
                Spacer(minLength: 0)
                if !waiting.isEmpty {
                    downloadButton(waiting)
                }
            }

            if batch.isActive {
                progressCard(batch)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: batch.isActive)
    }

    private var readyText: String {
        if missing.isEmpty {
            return total == 1 ? "на iPhone" : "все на iPhone"
        }
        return "\(total - missing.count) на iPhone"
    }

    private func downloadButton(_ tracks: [PlayerTrack]) -> some View {
        Button {
            HapticManager.shared.triggerNotification(type: .success)
            tracks.forEach { TrackActions.download($0, announce: false) }
        } label: {
            Label(missing.count == total ? "Скачать всё" : "Докачать \(tracks.count)", systemImage: "arrow.down.circle")
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundColor(Palette.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .controlBackground(cornerRadius: 18)
        }
        .buttonStyle(PressableButtonStyle())
    }

    private func progressCard(_ batch: DownloadBatch) -> some View {
        let progress = downloads.batchProgress

        return Button(action: onShowDetails) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Text(batch.total > 1 ? "Скачано \(batch.done) из \(batch.total)" : "Скачивается 1 трек")
                        .font(.appRowTitle)
                        .foregroundColor(Palette.textPrimary)
                    Spacer(minLength: 0)
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundColor(Palette.textPrimary)
                    Button(action: TrackActions.cancelAllDownloads) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(Palette.textSecondary)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Palette.surface))
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel("Отменить загрузку")
                }
                .monospacedDigit()

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.stroke)
                        Capsule()
                            .fill(accent)
                            .frame(width: max(proxy.size.width * CGFloat(progress), 6))
                    }
                }
                .frame(height: 6)
                .animation(.linear(duration: 0.3), value: progress)

                HStack(spacing: 4) {
                    if batch.failed.isEmpty {
                        Text("Идёт, пока приложение открыто")
                            .foregroundColor(Palette.textSecondary)
                    } else {
                        Text("Не вышло: \(batch.failed.count)")
                            .foregroundColor(Palette.danger)
                    }
                    Spacer(minLength: 0)
                    Text("Подробнее")
                        .foregroundColor(Palette.textSecondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Palette.textSecondary)
                }
                .font(.appCaption)
            }
            .padding(14)
            .cardBackground(cornerRadius: 18)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
    }
}
