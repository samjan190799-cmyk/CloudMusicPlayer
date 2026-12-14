import SwiftUI

/// Текст песни: строки с таймкодами подсвечиваются и прокручиваются в такт, нажатие — перемотка.
/// Если запись отличается от версии текста (клип со вступлением), сдвиг подстраивается кнопками
/// или удержанием строки, которую сейчас поют; сдвиг запоминается для этого трека.
struct LyricsView: View {
    let palette: ArtworkPalette

    @ObservedObject private var player = AudioPlayerManager.shared
    @ObservedObject private var appleInfo = NowPlayingAppleInfo.shared
    @Environment(\.dismiss) private var dismiss

    private enum LoadState {
        case loading
        case loaded(Lyrics)
        case notFound
    }

    @State private var state: LoadState = .loading
    @State private var currentIndex: Int? = nil
    @State private var loadedTrackID: String? = nil
    /// Сдвиг текста относительно записи, с: строка с меткой t звучит в момент t + offset
    @State private var offset: Double = 0

    private let ticker = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    /// Перезагрузка при смене трека и когда пришли подписи Apple Music (по ним текст находится точнее)
    private var requestKey: String {
        guard let id = player.currentTrack?.id else { return "" }
        return id + "|" + (appleInfo.cached(for: id)?.title ?? "")
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [palette.tint, palette.deep], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                content
                Text("Тексты: LRCLIB")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.45))
                    .padding(.vertical, 10)
            }
        }
        .task(id: requestKey) {
            await load()
        }
        .onReceive(ticker) { _ in
            updateCurrentLine()
        }
    }

    // MARK: Шапка

    private var header: some View {
        let display = player.currentTrack.map { appleInfo.display(for: $0) }

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(display?.title ?? "")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(display?.artist ?? "")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.7))
                    .lineLimit(1)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.16)))
            }
            .accessibilityLabel("Закрыть текст")
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 8)
    }

    // MARK: Текст

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            Spacer()
            ProgressView()
                .tint(.white)
            Spacer()
        case .notFound:
            Spacer()
            VStack(spacing: 10) {
                Image(systemName: "text.quote")
                    .font(.system(size: 30, weight: .semibold))
                Text("Текст не найден")
                    .font(.system(size: 20, weight: .bold))
                Text("В открытой базе LRCLIB пока нет текста этой песни.")
                    .font(.system(size: 14))
                    .multilineTextAlignment(.center)
                    .opacity(0.7)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 32)
            Spacer()
        case .loaded(let lyrics):
            if !lyrics.synced.isEmpty {
                syncBar(lyrics)
                syncedView(lyrics.synced)
            } else if let plain = lyrics.plain, !plain.isEmpty {
                ScrollView {
                    Text(plain)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(.white)
                        .lineSpacing(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 20)
                }
                .scrollIndicators(.hidden)
            } else {
                Spacer()
                Text("Инструментальная композиция")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)
                Spacer()
            }
        }
    }

    // MARK: Подстройка сдвига

    private var offsetLabel: String {
        if abs(offset) < 0.01 { return "Текст в такт" }
        let value = String(format: "%.2f", abs(offset)).replacingOccurrences(of: ".", with: ",")
        return offset > 0 ? "Текст позже на \(value) с" : "Текст раньше на \(value) с"
    }

    private func syncBar(_ lyrics: Lyrics) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                syncButton("Раньше", systemImage: "minus") { setOffset(offset - 0.25) }
                Button {
                    setOffset(0)
                } label: {
                    Text(offsetLabel)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                }
                .accessibilityLabel("\(offsetLabel). Нажмите, чтобы сбросить")
                syncButton("Позже", systemImage: "plus") { setOffset(offset + 0.25) }
            }
            if let hint = versionHint(lyrics) {
                Text(hint)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 4)
    }

    private func syncButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 44, height: 32)
                .background(Capsule().fill(Color.white.opacity(0.16)))
        }
        .accessibilityLabel("Текст \(title.lowercased()) на четверть секунды")
    }

    /// Запись и текст разной длины — значит, это другая версия (клип, live): подскажем, как подстроить
    private func versionHint(_ lyrics: Lyrics) -> String? {
        guard let length = lyrics.duration, player.duration > 0, abs(length - player.duration) > 3 else { return nil }
        return "Текст от версии \(Formatters.time(length)), а звучит \(Formatters.time(player.duration)). "
            + "Удерживайте строку, которую сейчас поют, — текст подстроится."
    }

    private func setOffset(_ value: Double) {
        let rounded = (value * 20).rounded() / 20
        offset = min(max(rounded, -60), 60)
        HapticManager.shared.triggerSelection()
        if let id = player.currentTrack?.id {
            LyricsOffsets.set(offset, for: id)
        }
        updateCurrentLine()
    }

    // MARK: Строки

    private func syncedView(_ lines: [LyricLine]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Color.clear.frame(height: 100)
                    ForEach(lines) { line in
                        let isCurrent = line.id == currentIndex
                        let isPast = (currentIndex ?? -1) > line.id
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(.system(size: 27, weight: .heavy, design: .rounded))
                            .foregroundColor(Color.white.opacity(isCurrent ? 1 : (isPast ? 0.45 : 0.3)))
                            .scaleEffect(isCurrent ? 1.0 : 0.97, anchor: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                HapticManager.shared.triggerImpact(style: .light)
                                player.seek(to: max(line.time + offset - 0.1, 0))
                            }
                            .onLongPressGesture(minimumDuration: 0.4) {
                                // «Эту строку поют сейчас» — точная подстройка под звучащую запись
                                HapticManager.shared.triggerNotification(type: .success)
                                setOffset(player.preciseTime - line.time)
                                AppRouter.shared.showToast("Текст подстроен под запись", icon: "text.badge.checkmark")
                            }
                            .id(line.id)
                            .animation(.easeOut(duration: 0.2), value: isCurrent)
                    }
                    Color.clear.frame(height: 240)
                }
                .padding(.horizontal, 24)
            }
            .scrollIndicators(.hidden)
            .onChange(of: currentIndex) { index in
                guard let index = index else { return }
                withAnimation(.easeInOut(duration: 0.4)) {
                    proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.35))
                }
            }
            .onAppear {
                if let index = currentIndex {
                    proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.35))
                }
            }
        }
    }

    // MARK: Загрузка и время

    private func load() async {
        guard let track = player.currentTrack else {
            state = .notFound
            return
        }
        // Повторная загрузка того же трека (пришли подписи Apple Music) — без мигания крутилки
        if loadedTrackID != track.id {
            state = .loading
            currentIndex = nil
            offset = LyricsOffsets.value(for: track.id)
        }

        // Версию текста выбираем по НАСТОЯЩЕЙ длине звучащей записи — она известна, когда поток открылся
        var waited = 0
        while (player.playbackState == .loading || player.duration <= 0), waited < 40 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled || player.currentTrack?.id != track.id { return }
            waited += 1
        }

        let apple = appleInfo.cached(for: track.id)
        let display = track.display
        let found = await LyricsService.shared.lyrics(
            title: apple?.title ?? display.title,
            artist: apple?.artist ?? display.artist,
            album: apple?.album,
            duration: player.duration
        )
        guard !Task.isCancelled, player.currentTrack?.id == track.id else { return }
        loadedTrackID = track.id
        if let found = found {
            state = .loaded(found)
            updateCurrentLine()
        } else if case .loaded = state {
            // Текст уже показан — оставляем
        } else {
            state = .notFound
        }
    }

    private func updateCurrentLine() {
        guard case .loaded(let lyrics) = state, !lyrics.synced.isEmpty else { return }
        let index = lyrics.lineIndex(at: player.preciseTime - offset)
        if index != currentIndex {
            currentIndex = index
        }
    }
}

/// Сдвиг текста для каждого трека (у одной песни на YouTube бывают версии с вступлением)
enum LyricsOffsets {
    private static let key = "lyricsOffsets"

    static func value(for trackID: String) -> Double {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Double])?[trackID] ?? 0
    }

    static func set(_ value: Double, for trackID: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        if abs(value) < 0.01 {
            all.removeValue(forKey: trackID)
        } else {
            all[trackID] = value
        }
        if all.count > 500 {
            all = Dictionary(uniqueKeysWithValues: all.prefix(400).map { ($0.key, $0.value) })
        }
        UserDefaults.standard.set(all, forKey: key)
    }
}
