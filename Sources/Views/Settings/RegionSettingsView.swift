import SwiftUI

/// «Мой регион»: страна для чартов, «Популярного» в радио и подборок «Моей волны».
/// По умолчанию страна определяется по Apple ID и телефону — у кого Apple ID российский, чарты русские;
/// здесь можно выбрать свою страну вручную
struct RegionSettingsView: View {
    /// Открыт листом (из раздела чартов): есть «Готово», после выбора страны лист закрывается
    var isSheet = false

    @ObservedObject private var charts = AppleMusicChartsModel.shared
    @Environment(\.accent) private var accent
    @Environment(\.dismiss) private var dismiss

    /// Страны, у которых есть витрина Apple Music (у остальных чарта нет)
    private static let codes = [
        "am", "ge", "az", "ru", "by", "ua", "kz", "uz", "kg", "md", "lv", "lt", "ee", "pl", "cz", "sk", "hu", "ro", "bg",
        "rs", "hr", "si", "gr", "tr", "il", "ae", "sa", "qa", "kw", "eg", "ma", "us", "ca", "mx", "br", "ar", "cl", "co",
        "gb", "ie", "de", "fr", "it", "es", "pt", "nl", "be", "ch", "at", "se", "no", "dk", "fi", "jp", "kr", "in", "th",
        "vn", "id", "my", "sg", "ph", "au", "nz", "za", "ng"
    ]

    private static func name(of region: AppleChartRegion) -> String {
        Locale(identifier: "ru_RU").localizedString(forRegionCode: region.code.uppercased()) ?? region.code
    }

    /// Страны по алфавиту (по русскому названию)
    private var countries: [AppleChartRegion] {
        Self.codes.map(AppleChartRegion.country).sorted { Self.name(of: $0) < Self.name(of: $1) }
    }

    var body: some View {
        List {
            Section {
                row(
                    title: "Автоматически",
                    subtitle: "По Apple ID и телефону: \(charts.detectedRegion.title)",
                    isSelected: !charts.isHomeRegionManual
                ) {
                    charts.setHomeRegionOverride(nil)
                    AppRouter.shared.showToast("Регион определяется автоматически", icon: "globe")
                    if isSheet { dismiss() }
                }
            } footer: {
                Text("Если чарты не той страны, выберите свою ниже: чарты, «Популярное» в радио и «Моя волна» перестроятся.")
                    .font(.appCaption)
                    .foregroundColor(Palette.textTertiary)
            }

            Section {
                ForEach(countries) { region in
                    row(
                        title: region.title,
                        subtitle: nil,
                        isSelected: charts.isHomeRegionManual && charts.homeRegion == region
                    ) {
                        charts.setHomeRegionOverride(region.code)
                        AppRouter.shared.showToast("Регион: \(Self.name(of: region))", icon: "globe")
                        if isSheet { dismiss() }
                    }
                }
            } header: {
                Text("Страна")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.backgroundRaised.ignoresSafeArea())
        .navigationTitle("Мой регион")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.backgroundRaised, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if isSheet {
                    Button("Готово") { dismiss() }
                        .font(.system(size: 16, weight: .semibold))
                }
            }
        }
    }

    private func row(title: String, subtitle: String?, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticManager.shared.triggerSelection()
            action()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.appRowTitle)
                        .foregroundColor(Palette.textPrimary)
                    if let subtitle = subtitle {
                        Text(subtitle)
                            .font(.appCaption)
                            .foregroundColor(Palette.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Palette.surfaceStrong)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
