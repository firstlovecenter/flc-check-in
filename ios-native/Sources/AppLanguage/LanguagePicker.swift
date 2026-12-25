#if canImport(SwiftUI)
import SwiftUI

/// The app's languages, each under its own name.
public struct LanguagePicker: View {
    @ObservedObject private var settings = LanguageSettings.shared

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            ForEach(AppLanguage.allCases) { language in
                Button { settings.choose(language) } label: {
                    HStack {
                        Text(verbatim: language.label)
                        Spacer()
                        if settings.language == language { Image(systemName: "checkmark").font(.body.weight(.semibold)) }
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(settings.language == language ? .isSelected : [])
                if language != AppLanguage.allCases.last { Divider() }
            }
        }
    }
}
#endif
