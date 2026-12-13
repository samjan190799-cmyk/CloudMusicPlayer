import SwiftUI

/// Текст песни: строки с таймкодами подсвечиваются и прокручиваются в такт, нажатие — перемотка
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

    private let ticker = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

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
        .task(id: player.currentTrack?.id) {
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

    private func syncedView(_ lines: [LyricLine]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Color.clear.frame(height: 120)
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
                                player.seek(to: max(line.time - 0.2, 0))
                            }
                            .id(line.id)
                            .animation(.easeOut(duration: 0.25), value: isCurrent)
                    }
                    Color.clear.frame(height: 240)
                }
                .padding(.horizontal, 24)
            }
            .scrollIndicators(.hidden)
            .onChange(of: currentIndex) { index in
                guard let index = index else { return }
                withAnimation(.easeInOut(duration: 0.45)) {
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
        state = .loading
        currentIndex = nil
        let apple = appleInfo.cached(for: track.id)
        let display = track.display
        let found = await LyricsService.shared.lyrics(
            title: apple?.title ?? display.title,
            artist: apple?.artist ?? display.artist,
            album: apple?.album,
            duration: player.duration
        )
        guard player.currentTrack?.id == track.id else { return }
        if let found = found {
            state = .loaded(found)
            updateCurrentLine()
        } else {
            state = .notFound
        }
    }

    private func updateCurrentLine() {
        guard case .loaded(let lyrics) = state, !lyrics.synced.isEmpty else { return }
        let index = lyrics.lineIndex(at: player.preciseTime)
        if index != currentIndex {
            currentIndex = index
        }
    }
}
