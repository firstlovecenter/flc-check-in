#if canImport(SwiftUI)
import AppLanguage
import SwiftUI
import HineniCore

struct HineniCard<Content: View>: View {
    let padding: CGFloat
    @ViewBuilder let content: () -> Content

    init(padding: CGFloat = 16, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    var body: some View {
        content()
            .padding(padding)
            .background(HineniTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: HineniTheme.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: HineniTheme.cornerRadius, style: .continuous)
                    .stroke(HineniTheme.border.opacity(0.6), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.04), radius: 8, x: 0, y: 2)
    }
}

struct HineniPrimaryButton: View {
    let title: String
    var systemImage: String?
    var isLoading: Bool = false
    var isDisabled: Bool = false
    var tint: Color = HineniTheme.brandPink
    let action: () -> Void

    var body: some View {
        ActionErrorSlot(action: action) { action in
            Button(action: action) {
                HStack(spacing: 8) {
                    if isLoading {
                        ProgressView()
                            .tint(.white)
                    } else if let systemImage {
                        Image(systemName: systemImage)
                            .font(.body.weight(.semibold))
                    }
                    Text(tr(title))
                        .font(.body.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .padding(.horizontal, 18)
                .background(isDisabled || isLoading ? tint.opacity(0.45) : tint)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(MagneticButtonStyle())
            .disabled(isDisabled || isLoading)
        }
    }
}

struct HineniSecondaryButton: View {
    let title: String
    var systemImage: String?
    var foreground: Color = HineniTheme.foreground
    let action: () -> Void

    var body: some View {
        ActionErrorSlot(action: action) { action in
            Button(action: action) {
                HStack(spacing: 8) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.subheadline.weight(.semibold))
                    }
                    Text(tr(title))
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .padding(.horizontal, 16)
                .background(HineniTheme.secondarySurface)
                .foregroundStyle(foreground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(tr(text))
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.14))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

struct PulsingLiveDot: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .fill(HineniTheme.present.opacity(0.35))
                .frame(width: 14, height: 14)
                .scaleEffect(pulse ? 1.35 : 0.85)
                .opacity(pulse ? 0.15 : 0.7)
                .animation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true), value: pulse)
            Circle()
                .fill(HineniTheme.present)
                .frame(width: 8, height: 8)
        }
        .compositingGroup()
        .onAppear {
            pulse = true
        }
    }
}

struct BannerAlert: View {
    enum Kind {
        case info, success, warning, error

        var color: Color {
            switch self {
            case .info: return HineniTheme.accentMaps
            case .success: return HineniTheme.present
            case .warning: return HineniTheme.warning
            case .error: return HineniTheme.absent
            }
        }

        var icon: String {
            switch self {
            case .info: return "info.circle.fill"
            case .success: return "checkmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            }
        }
    }

    let kind: Kind
    let title: String?
    let message: String

    init(kind: Kind, title: String? = nil, message: String) {
        self.kind = kind
        self.title = title
        self.message = message
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: kind.icon)
                .foregroundStyle(kind.color)
                .font(.body)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                if let title, !title.isEmpty {
                    Text(tr(title))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HineniTheme.foreground)
                }
                Text(tr(message))
                    .font(.subheadline)
                    .foregroundStyle(HineniTheme.foreground.opacity(0.9))
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(kind.color.opacity(0.11))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(kind.color.opacity(0.3), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 36))
                .foregroundStyle(HineniTheme.mutedForeground)
            Text(tr(title))
                .font(.headline)
                .foregroundStyle(HineniTheme.foreground)
            Text(tr(message))
                .font(.subheadline)
                .foregroundStyle(HineniTheme.mutedForeground)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 20)
    }
}

struct OfflineBannerView: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.caption.weight(.semibold))
            Text(tr("You are offline. Check-in requires an internet connection."))
                .font(.caption.weight(.medium))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(HineniTheme.warning)
        .foregroundStyle(.black)
    }
}

struct ToastOverlay: View {
    let toast: ToastMessage

    private var color: Color {
        switch toast.kind {
        case .info: return HineniTheme.foreground
        case .success: return HineniTheme.present
        case .error: return HineniTheme.absent
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(tr(toast.message))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.86))
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 4)
        .padding(.horizontal, 20)
    }
}

struct LoadingView: View {
    var message: String = "Loading…"

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(HineniTheme.brandPink)
            Text(tr(message))
                .font(.subheadline)
                .foregroundStyle(HineniTheme.mutedForeground)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(HineniTheme.background)
    }
}

struct AvatarInitialsView: View {
    let name: String
    let imageURL: String?
    var size: CGFloat = 40

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map { String($0).uppercased() }.joined()
        return letters.isEmpty ? "FL" : letters
    }

    var body: some View {
        Group {
            if let imageURL, let url = URL(string: imageURL) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        fallback
                    }
                }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var fallback: some View {
        ZStack {
            Circle()
                .fill(HineniTheme.brandPink.opacity(0.16))
            Text(tr(initials))
                .font(.system(size: size * 0.36, weight: .bold))
                .foregroundStyle(HineniTheme.brandPink)
        }
    }
}

enum HineniFormatting {
    static func formatTimeRange(startsAt: String, endsAt: String) -> String {
        guard let start = HineniDateParser.parse(startsAt) else { return "" }
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        if let end = HineniDateParser.parse(endsAt) {
            let tf = DateFormatter()
            tf.timeStyle = .short
            return "\(df.string(from: start)) – \(tf.string(from: end))"
        }
        return df.string(from: start)
    }

    static func formatShortTime(_ iso: String) -> String {
        guard let d = HineniDateParser.parse(iso) else { return iso }
        let tf = DateFormatter()
        tf.dateStyle = .none
        tf.timeStyle = .short
        return tf.string(from: d)
    }

    static func formatDistance(_ meters: Double) -> String {
        if meters < 1000 {
            return "\(Int(meters.rounded())) m away"
        }
        return String(format: "%.1f km away", meters / 1000.0)
    }
}

extension HineniTheme {
    static func color(for level: ScopeLevel) -> Color {
        switch level {
        case .bacenta: return brandPink
        case .governorship: return accentMembers
        case .council: return accentMaps
        case .stream: return accentChurches
        case .campus: return Color(red: 0.247, green: 0.318, blue: 0.710) // #3F51B5
        case .oversight: return warning
        case .denomination: return present
        case .special_group: return accentChurches
        }
    }
}

struct PoimenSectionCard<Content: View, Trailing: View>: View {
    let title: String
    var systemImage: String? = nil
    var tone: Color = HineniTheme.brandPink
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    init(
        title: String,
        systemImage: String? = nil,
        tone: Color = HineniTheme.brandPink,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tone = tone
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let systemImage {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(tone.opacity(0.14))
                            .frame(width: 24, height: 24)
                        Image(systemName: systemImage)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(tone)
                    }
                }
                Text(tr(title.uppercased()))
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(HineniTheme.mutedForeground)
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Divider()

            VStack(spacing: 0) {
                content()
            }
            .padding(6)
        }
        .background(HineniTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(HineniTheme.border.opacity(0.65), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 8, x: 0, y: 2)
    }
}

struct TrailingCountPill: View {
    let text: String
    var color: Color = HineniTheme.mutedForeground

    var body: some View {
        Text(tr(text))
            .font(.caption.weight(.bold))
            .monospacedDigit()
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color.opacity(0.14))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
}

struct PoimenActionRowLabel<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    let systemImage: String
    var tone: Color = HineniTheme.brandPink
    var showChevron: Bool = true
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        tone: Color = HineniTheme.brandPink,
        showChevron: Bool = true,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tone = tone
        self.showChevron = showChevron
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(tone.opacity(0.14))
                    .frame(width: 40, height: 40)
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(tone)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(tr(title))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HineniTheme.foreground)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(tr(subtitle))
                        .font(.caption)
                        .foregroundStyle(HineniTheme.mutedForeground)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing()
            if showChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(HineniTheme.mutedForeground.opacity(0.75))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

struct ProfileRoleCardView: View {
    let hat: RoleScope
    let isActive: Bool
    let action: () -> Void

    private var tone: Color { HineniTheme.color(for: hat.level) }
    private var initials: String {
        let trimmed = hat.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(2)).uppercased()
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(tone.opacity(0.15))
                            .frame(width: 46, height: 46)
                        Text(tr(initials.isEmpty ? "FL" : initials))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(tone)
                    }
                    VStack(spacing: 2) {
                        Text(tr(hat.name))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(HineniTheme.foreground)
                            .lineLimit(1)
                        Text(tr("\(hat.level.displayName) · \(hat.source == .admin ? "Admin" : "Leader")"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(HineniTheme.mutedForeground)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .padding(.horizontal, 10)
                .background(HineniTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(isActive ? HineniTheme.brandPink : tone.opacity(0.35), lineWidth: isActive ? 2 : 1)
                )

                if isActive {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(HineniTheme.brandPink)
                        .padding(8)
                }
            }
        }
        .buttonStyle(.plain)
    }
}
#endif
