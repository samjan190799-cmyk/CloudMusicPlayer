import SwiftUI

/// «Радио» на главной: бесконечные станции по жанру и под настроение (как «Сет Моей волны»)
struct RadioSection: View {
    @ObservedObject private var radio = RadioPlayer.shared
    @ObservedObject private var access = AppleMusicAccess.shared
    @ObservedObject private var status = PlaybackStatus.shared
    @ObservedObject private var playback = AppleSongPlayback.shared

    private enum Mode: String, CaseIterable, Identifiable {
        case genre
        case mood

        var id: String { rawValue }

        var title: String {
            switch self {
            case .genre: return "По жанру"
            case .mood: return "Под настроение"
            }
        }
    }

    @AppStorage("radioMode") private var modeRaw = Mode.genre.rawValue

    private var mode: Mode {
        Mode(rawValue: modeRaw) ?? .genre
    }

    private var stations: [RadioStation] {
        mode == .genre ? radio.genres : RadioStation.moods
    }

    var body: some View {
        if access.isAuthorized {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Text("Радио")
                        .font(.appTitle)
                        .foregroundColor(Palette.textPrimary)
                    Spacer()
                    ForEach(Mode.allCases) { item in
                        ChipButton(title: item.title, isSelected: mode == item) {
                            withAnimation(.easeInOut(duration: 0.2)) { modeRaw = item.rawValue }
                        }
                    }
                }
                .padding(.horizontal, Metrics.screenPadding)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(stations) { station in
                            Button {
                                radio.toggle(station)
                            } label: {
                                RadioCard(
                                    station: station,
                                    isActive: radio.isPlaying(station),
                                    isPlaying: radio.isPlaying(station) && status.isPlaying,
                                    isLoading: radio.loadingStationID == station.id
                                )
                            }
                            .buttonStyle(PressableButtonStyle())
                        }
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                    .padding(.vertical, 4)
                }

                Text("Песни подбираются из Apple Music, звук — из YouTube. ♥ в плеере — в избранное.")
                    .font(.appCaption)
                    .foregroundColor(Palette.textTertiary)
                    .padding(.horizontal, Metrics.screenPadding)
            }
            .onAppear {
                radio.loadGenresIfNeeded()
            }
        }
    }
}

/// Карточка станции: градиент, подпись и большая кнопка с названием
private struct RadioCard: View {
    let station: RadioStation
    let isActive: Bool
    let isPlaying: Bool
    let isLoading: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: station.colors, startPoint: .topLeading, endPoint: .bottomTrailing))

            // Мягкие «волны» поверх градиента
            Circle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 120, height: 120)
                .offset(x: 140, y: -34)
            Circle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 90, height: 90)
                .offset(x: 170, y: 38)

            VStack(alignment: .leading, spacing: 4) {
                Text(isActive ? "Сейчас играет" : station.caption)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.85))
                HStack(spacing: 8) {
                    Group {
                        if isLoading {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.8)
                        } else if isActive {
                            PlayingBars(isAnimating: isPlaying, color: .white, height: 14)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 15, weight: .bold))
                        }
                    }
                    .frame(width: 18)
                    Text(station.title)
                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundColor(.white)
            }
            .padding(.horizontal, 18)
        }
        .frame(width: 210, height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(isActive ? 0.7 : 0.15), lineWidth: isActive ? 2 : 1)
        )
        .shadow(color: (station.colors.last ?? .black).opacity(0.35), radius: 10, x: 0, y: 6)
        .accessibilityLabel("\(station.caption): \(station.title)")
    }
}
