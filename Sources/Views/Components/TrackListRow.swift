import SwiftUI

// MARK: - Единая строка трека для списков

/// Строка трека в стиле Obsidian Glass: обложка, название, подзаголовок, длительность и произвольное действие справа.
/// Нажатие на левую часть запускает трек, правая часть (меню, плюс) обрабатывает свои нажатия отдельно.
struct TrackListRow<Trailing: View>: View {
    let trackId: String
    let title: String
    let subtitle: String
    let sourceName: String
    var coverURL: URL? = nil
    var duration: Double? = nil
    var isCurrent: Bool = false
    var isPlaying: Bool = false
    let onTap: () -> Void
    let trailing: Trailing

    init(
        trackId: String,
        title: String,
        subtitle: String,
        sourceName: String,
        coverURL: URL? = nil,
        duration: Double? = nil,
        isCurrent: Bool = false,
        isPlaying: Bool = false,
        onTap: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.trackId = trackId
        self.title = title
        self.subtitle = subtitle
        self.sourceName = sourceName
        self.coverURL = coverURL
        self.duration = duration
        self.isCurrent = isCurrent
        self.isPlaying = isPlaying
        self.onTap = onTap
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 14) {
                    TrackThumbnail(
                        trackId: trackId,
                        sourceName: sourceName,
                        localCoverURL: coverURL,
                        size: 54,
                        cornerRadius: 14,
                        isCurrent: isCurrent,
                        isPlaying: isPlaying
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.system(size: 15, weight: isCurrent ? .heavy : .semibold, design: .rounded))
                            .foregroundColor(.white)
                            .lineLimit(1)

                        Text(subtitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(.white.opacity(isCurrent ? 0.72 : 0.5))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    if let text = TrackFormat.duration(duration) {
                        Text(text)
                            .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundColor(.white.opacity(0.42))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(SpringScaleButtonStyle(scale: 0.98))

            trailing
        }
        .padding(10)
        .glassCard(cornerRadius: 20, highlighted: isCurrent)
    }
}

extension TrackListRow where Trailing == EmptyView {
    init(
        trackId: String,
        title: String,
        subtitle: String,
        sourceName: String,
        coverURL: URL? = nil,
        duration: Double? = nil,
        isCurrent: Bool = false,
        isPlaying: Bool = false,
        onTap: @escaping () -> Void
    ) {
        self.init(
            trackId: trackId,
            title: title,
            subtitle: subtitle,
            sourceName: sourceName,
            coverURL: coverURL,
            duration: duration,
            isCurrent: isCurrent,
            isPlaying: isPlaying,
            onTap: onTap
        ) { EmptyView() }
    }
}

/// Круглая кнопка-иконка справа в строке трека
struct RowIconButtonLabel: View {
    let systemName: String

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.08))
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white.opacity(0.75))
        }
        .frame(width: 34, height: 34)
    }
}
