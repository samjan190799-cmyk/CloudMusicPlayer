import SwiftUI

// MARK: - Поле ввода в стиле приложения

struct AppTextField: View {
    let title: String
    @Binding var text: String
    var isSecure: Bool = false

    var body: some View {
        Group {
            if isSecure {
                SecureField("", text: $text, prompt: Text(title).foregroundColor(Palette.textTertiary))
            } else {
                TextField("", text: $text, prompt: Text(title).foregroundColor(Palette.textTertiary))
            }
        }
        .font(.appBody)
        .foregroundColor(Palette.textPrimary)
        .autocorrectionDisabled(true)
        .textInputAutocapitalization(.never)
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Palette.surfaceStrong)
        )
    }
}
