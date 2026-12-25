import SwiftUI

/// «Что играло»: песни, которые звучали в эфире радиостанций, — чтобы сохранить понравившееся потом
struct LivePlayedView: View {
    @ObservedObject private var live = LiveRadio.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent

    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Group {
                if live.playedSongs.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(sections, id: \.title) { section in
                            Section(section.title) {
                                ForEach(section.songs) { entry in
                                    row(entry)
                                        .swipeActions(edge: .trailing) {
                                            Button(role: .destructive) {
                                                live.removePlayed(entry)
                                            } label: {
                                                Label("Удалить", systemImage: "trash")
                                            }
                                        }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Что играло")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !live.playedSongs.isEmpty {
                        Button("Очистить") { confirmClear = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
            .confirmationDialog("Очистить журнал «Что играло»?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Очистить", role: .destructive) { live.clearPlayed() }
            }
        }
        .overlay { ToastOverlay() }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 34, weight: .semibold))
                .foregroundColor(Palette.textTertiary)
            Text("Пока пусто")
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(Palette.textPrimary)
            Text("Здесь появятся песни, которые звучали в «Эфире», — если станция сообщает их названия.")
                .font(.appCaption)
                .foregroundColor(Palette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ entry: LivePlayedSong) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.text)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.textPrimary)
                    .lineLimit(2)
                Text("\(entry.stationName) · \(Self.timeFormatter.string(from: entry.date))")
                    .font(.appCaption)
                    .foregroundColor(Palette.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                live.saveSong(entry.text)
            } label: {
                Group {
                    if live.savingSong {
                        ProgressView()
                    } else {
                        Image(systemName: entry.saved ? "heart.fill" : "heart")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(entry.saved ? accent : Palette.textSecondary)
                    }
                }
                .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .disabled(entry.saved || live.savingSong)
            .accessibilityLabel(entry.saved ? "Уже в избранном" : "Сохранить в избранное")
        }
        .padding(.vertical, 2)
    }

    // MARK: По дням

    private struct DaySection {
        let title: String
        let songs: [LivePlayedSong]
    }

    private var sections: [DaySection] {
        let calendar = Calendar.current
        var result: [DaySection] = []
        var currentTitle: String? = nil
        var bucket: [LivePlayedSong] = []
        for entry in live.playedSongs {
            let title: String
            if calendar.isDateInToday(entry.date) {
                title = "Сегодня"
            } else if calendar.isDateInYesterday(entry.date) {
                title = "Вчера"
            } else {
                title = Self.dayFormatter.string(from: entry.date)
            }
            if title != currentTitle, let previous = currentTitle {
                result.append(DaySection(title: previous, songs: bucket))
                bucket = []
            }
            currentTitle = title
            bucket.append(entry)
        }
        if let last = currentTitle {
            result.append(DaySection(title: last, songs: bucket))
        }
        return result
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM"
        return formatter
    }()
}
