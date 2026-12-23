import SwiftUI
import UniformTypeIdentifiers

// MARK: - Перетаскивание прямо в ленте

/// Отпустили перетаскиваемый элемент (или бросили мимо) — сбрасываем «подсветку»:
/// система держит provider, пока идёт перетаскивание, и освобождает его в конце
private final class ReorderItemProvider: NSItemProvider {
    var onEnd: (() -> Void)?

    deinit {
        let callback = onEnd
        DispatchQueue.main.async { callback?() }
    }
}

private struct ReorderDropDelegate: DropDelegate {
    let target: String
    @Binding var dragging: String?
    let move: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging = dragging, dragging != target else { return }
        HapticManager.shared.triggerSelection()
        withAnimation(.easeInOut(duration: 0.22)) {
            move(dragging, target)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

extension View {
    /// Долгое нажатие и перетаскивание меняет порядок в ScrollView / LazyHStack (где нет `List.onMove`).
    /// `move(dragging, target)` ставит перетаскиваемый элемент на место того, над которым палец
    func reorderable(id: String, dragging: Binding<String?>, move: @escaping (String, String) -> Void) -> some View {
        self
            .opacity(dragging.wrappedValue == id ? 0.4 : 1)
            .onDrag {
                dragging.wrappedValue = id
                let provider = ReorderItemProvider(object: id as NSString)
                provider.onEnd = {
                    if dragging.wrappedValue == id { dragging.wrappedValue = nil }
                }
                return provider
            }
            .onDrop(of: [UTType.text], delegate: ReorderDropDelegate(target: id, dragging: dragging, move: move))
    }
}

// MARK: - Список «Порядок» (для дальних перестановок)

struct ReorderItem: Identifiable, Hashable {
    let id: String
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
}

/// Лист со списком: тянуть за «≡» справа. Порядок сохраняется сразу при каждом перемещении
struct ReorderSheet: View {
    let title: String
    var footer: String? = nil
    let onMove: ([String]) -> Void
    var onReset: (() -> Void)? = nil

    @State private var items: [ReorderItem]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accent) private var accent

    init(title: String, items: [ReorderItem], footer: String? = nil,
         onMove: @escaping ([String]) -> Void, onReset: (() -> Void)? = nil) {
        self.title = title
        self.footer = footer
        self.onMove = onMove
        self.onReset = onReset
        _items = State(initialValue: items)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(items) { item in
                        HStack(spacing: 12) {
                            if let icon = item.icon {
                                Image(systemName: icon)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(accent)
                                    .frame(width: 30, height: 30)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(accent.opacity(0.15)))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.appRowTitle)
                                    .foregroundColor(Palette.textPrimary)
                                    .lineLimit(1)
                                if let subtitle = item.subtitle, !subtitle.isEmpty {
                                    Text(subtitle)
                                        .font(.appCaption)
                                        .foregroundColor(Palette.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                        // Непрозрачно: иначе под поднятой строкой просвечивает соседняя
                        .listRowBackground(Palette.backgroundRaised.overlay(Palette.surfaceStrong))
                    }
                    .onMove { source, destination in
                        items.move(fromOffsets: source, toOffset: destination)
                        HapticManager.shared.triggerSelection()
                        onMove(items.map { $0.id })
                    }
                } footer: {
                    Text(footer ?? "Тяните за «≡» справа, чтобы поменять порядок.")
                        .font(.appCaption)
                        .foregroundColor(Palette.textTertiary)
                }

                if let onReset = onReset {
                    Section {
                        Button {
                            HapticManager.shared.triggerImpact(style: .light)
                            onReset()
                            dismiss()
                        } label: {
                            Label("Вернуть обычный порядок", systemImage: "arrow.counterclockwise")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(accent)
                        }
                        .listRowBackground(Palette.surfaceStrong)
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Palette.backgroundRaised.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Palette.backgroundRaised, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                        .font(.system(size: 16, weight: .semibold))
                }
            }
        }
        .themed()
    }
}
