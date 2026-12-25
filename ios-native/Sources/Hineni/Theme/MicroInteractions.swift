#if canImport(SwiftUI)
import AppLanguage
import SwiftUI

// MARK: - 1. Toggle Squash

struct SquashToggleStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSquashing = false

    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 12)
            Button {
                Haptics.lightTap()
                if !reduceMotion {
                    isSquashing = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 210_000_000)
                        isSquashing = false
                    }
                }
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.65)) {
                    configuration.isOn.toggle()
                }
            } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? HineniTheme.brandPink : HineniTheme.border)
                        .frame(width: 48, height: 28)

                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.16), radius: 2, x: 0, y: 1)
                        .frame(width: 22, height: 22)
                        .scaleEffect(x: isSquashing ? 1.24 : 1.0, y: isSquashing ? 0.86 : 1.0)
                        .padding(3)
                }
                .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.64), value: configuration.isOn)
                .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.62), value: isSquashing)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(tr(configuration.isOn ? "On" : "Off"))
        }
    }
}

struct SquashToggle: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr(title))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(HineniTheme.foreground)
                if let subtitle, !subtitle.isEmpty {
                    Text(tr(subtitle))
                        .font(.caption)
                        .foregroundStyle(HineniTheme.mutedForeground)
                }
            }
        }
        .toggleStyle(SquashToggleStyle())
    }
}

// MARK: - 2. Hold to Confirm

struct HoldToConfirmButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.actionErrors) private var errors

    let title: String
    var holdingTitle: String? = nil
    var systemImage: String? = nil
    var tint: Color = HineniTheme.absent
    var durationSeconds: Double = 0.85
    var isDisabled: Bool = false
    let onConfirm: () -> Void

    @State private var isHolding = false
    @State private var errorID = UUID()
    @State private var progress: CGFloat = 0
    @State private var holdTask: Task<Void, Never>? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
            }
            Text(tr(isHolding ? (holdingTitle ?? title) : title))
                .font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 13)
        .padding(.horizontal, 16)
        .background(
            ZStack(alignment: .leading) {
                tint.opacity(0.11)
                GeometryReader { proxy in
                    Rectangle()
                        .fill(tint.opacity(0.26))
                        .frame(width: proxy.size.width * progress)
                }
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tint.opacity(0.35), lineWidth: 1)
        )
        .scaleEffect(isHolding ? 0.97 : 1.0)
        .opacity(isDisabled ? 0.45 : 1.0)
        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72), value: isHolding)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard !isDisabled else { return }
                    let distance = hypot(value.translation.width, value.translation.height)
                    if distance > 48 {
                        cancelHold()
                    } else if !isHolding {
                        startHold()
                    }
                }
                .onEnded { _ in
                    cancelHold()
                }
        )
        .onDisappear { cancelHold() }
        .accessibilityElement(children: .combine)
        .accessibilityHint(tr("Press and hold to confirm"))
        .modifier(ActionErrorBelow(id: errorID))
    }

    private func startHold() {
        isHolding = true
        Haptics.lightTap()
        holdTask?.cancel()

        if reduceMotion {
            progress = 1
            Haptics.success()
            isHolding = false
            progress = 0
            errors.tapped(errorID)
            onConfirm()
            return
        }

        let start = Date()
        holdTask = Task { @MainActor in
            while !Task.isCancelled && isHolding {
                let elapsed = Date().timeIntervalSince(start)
                let pct = min(1.0, elapsed / max(0.2, durationSeconds))
                progress = CGFloat(pct)
                if pct >= 1.0 {
                    Haptics.success()
                    isHolding = false
                    progress = 0
                    holdTask = nil
                    errors.tapped(errorID)
                    onConfirm()
                    return
                }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        isHolding = false
        withAnimation(.easeOut(duration: 0.16)) {
            progress = 0
        }
    }
}

// MARK: - 3. Magnetic Button

struct MagneticButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MagneticButtonBody(configuration: configuration)
    }

    private struct MagneticButtonBody: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        let configuration: ButtonStyleConfiguration

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
                .offset(y: configuration.isPressed && !reduceMotion ? 1.5 : 0)
                .animation(
                    reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.65),
                    value: configuration.isPressed
                )
                .onChange(of: configuration.isPressed) { pressed in
                    if pressed { Haptics.lightTap() }
                }
        }
    }
}

// MARK: - 4. Tab Pill Glide

struct TabPillGlide<Item: Hashable>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pillNS

    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.self) { item in
                let active = item == selection
                Button {
                    if selection != item {
                        Haptics.lightTap()
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78)) {
                            selection = item
                        }
                    }
                } label: {
                    Text(tr(title(item)))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 8)
                        .foregroundStyle(active ? HineniTheme.brandPink : HineniTheme.mutedForeground)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(HineniTheme.card)
                                    .shadow(color: .black.opacity(0.08), radius: 3, x: 0, y: 1)
                                    .matchedGeometryEffect(id: "activeTabPill", in: pillNS)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(HineniTheme.secondarySurface)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

// MARK: - 5. Skeleton Handoff

struct SkeletonBlock: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var height: CGFloat = 14
    var cornerRadius: CGFloat = 8
    @State private var shimmerPhase: CGFloat = -1

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(HineniTheme.secondarySurface)
            .frame(height: height)
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: [.clear, Color.white.opacity(0.32), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: max(60, proxy.size.width * 0.55))
                        .offset(x: shimmerPhase * proxy.size.width)
                        .animation(
                            .linear(duration: 1.25).repeatForever(autoreverses: false),
                            value: shimmerPhase
                        )
                    }
                    .clipped()
                }
            }
            .compositingGroup()
            .onAppear {
                if !reduceMotion {
                    shimmerPhase = 1.4
                }
            }
    }
}

struct EventCardSkeletonView: View {
    var count: Int = 3

    var body: some View {
        VStack(spacing: 12) {
            ForEach(0..<count, id: \.self) { _ in
                HineniCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            SkeletonBlock(height: 16, cornerRadius: 6)
                                .frame(maxWidth: 200)
                            Spacer()
                            SkeletonBlock(height: 20, cornerRadius: 999)
                                .frame(width: 58)
                        }
                        SkeletonBlock(height: 12, cornerRadius: 5)
                            .frame(maxWidth: 140)
                        SkeletonBlock(height: 11, cornerRadius: 5)
                            .frame(maxWidth: 110)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Loading"))
    }
}

struct SkeletonHandoff<Placeholder: View, Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isLoading: Bool
    @ViewBuilder let placeholder: () -> Placeholder
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            if isLoading {
                placeholder()
                    .transition(.opacity)
            } else {
                content()
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: isLoading)
    }
}

// MARK: - 6. Button to Progress

enum MorphButtonState: Equatable {
    case idle, loading, success
}

struct ProgressMorphButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let state: MorphButtonState
    let idleTitle: String
    var loadingTitle: String = "Working…"
    var successTitle: String = "Done"
    var systemImage: String? = nil
    var tint: Color = HineniTheme.brandPink
    var isDisabled: Bool = false
    let action: () -> Void

    private var activeBackground: Color {
        switch state {
        case .idle:
            return isDisabled ? tint.opacity(0.45) : tint
        case .loading:
            return tint.opacity(0.90)
        case .success:
            return HineniTheme.present
        }
    }

    var body: some View {
        ActionErrorSlot(action: action) { action in
            HStack {
                Spacer(minLength: 0)
                Button(action: action) {
                    HStack(spacing: 8) {
                        switch state {
                        case .idle:
                            if let systemImage {
                                Image(systemName: systemImage)
                                    .font(.body.weight(.semibold))
                            }
                            Text(tr(idleTitle))
                                .font(.body.weight(.semibold))
                        case .loading:
                            ProgressView()
                                .tint(.white)
                            Text(tr(loadingTitle))
                                .font(.subheadline.weight(.semibold))
                        case .success:
                            Image(systemName: "checkmark.circle.fill")
                                .font(.body.weight(.bold))
                            Text(tr(successTitle))
                                .font(.subheadline.weight(.bold))
                        }
                    }
                    .frame(maxWidth: state == .idle ? .infinity : 210)
                    .padding(.vertical, 14)
                    .padding(.horizontal, 18)
                    .background(activeBackground)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: state == .idle ? 12 : 999, style: .continuous))
                }
                .buttonStyle(MagneticButtonStyle())
                .disabled(isDisabled || state == .loading)
                Spacer(minLength: 0)
            }
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80), value: state)
        }
    }
}

// MARK: - 7. Origin-Aware Menu

struct OriginAwarePopover<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let anchor: UnitPoint
    @ViewBuilder let content: () -> Content

    @State private var appeared = false

    var body: some View {
        content()
            .background(HineniTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(HineniTheme.border.opacity(0.8), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.16), radius: 18, x: 0, y: 8)
            .scaleEffect(appeared || reduceMotion ? 1.0 : 0.90, anchor: anchor)
            .opacity(appeared || reduceMotion ? 1.0 : 0.0)
            .onAppear {
                if reduceMotion {
                    appeared = true
                } else {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                        appeared = true
                    }
                }
            }
    }
}

// MARK: - 8. Search Expand

struct SearchExpandBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var text: String
    var placeholder: String = "Search…"
    var collapsedLabel: String = "Search"
    var onSubmit: (() -> Void)? = nil

    @State private var isExpanded = false
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            if !isExpanded && text.isEmpty {
                Button {
                    Haptics.lightTap()
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                        isExpanded = true
                    }
                    isFocused = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HineniTheme.brandPink)
                        Text(tr(collapsedLabel))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(HineniTheme.mutedForeground)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(HineniTheme.card)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(HineniTheme.border.opacity(0.8), lineWidth: 1))
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HineniTheme.brandPink)
                    TextField(tr(placeholder), text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($isFocused)
                        .font(.subheadline)
                        .submitLabel(.search)
                        .onSubmit { onSubmit?() }
                    if !text.isEmpty {
                        Button {
                            text = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(HineniTheme.mutedForeground)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(HineniTheme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(HineniTheme.brandPink.opacity(0.45), lineWidth: 1.2)
                )

                Button(tr("Done")) {
                    isFocused = false
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.82)) {
                            isExpanded = false
                        }
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(HineniTheme.brandPink)
            }
        }
    }
}

// MARK: - 9. Velocity Tilt

private struct ScrollOffsetPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct ScrollVelocityTracker: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var tiltAngle: Double

    @State private var lastY: CGFloat? = nil
    @State private var lastTime: Date = Date()
    @State private var settleTask: Task<Void, Never>? = nil

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: ScrollOffsetPreferenceKey.self,
                        value: proxy.frame(in: .named("hineniScrollSpace")).minY
                    )
                }
            )
            .onPreferenceChange(ScrollOffsetPreferenceKey.self) { minY in
                guard !reduceMotion else {
                    tiltAngle = 0
                    return
                }
                let now = Date()
                if let prev = lastY {
                    let dt = max(0.012, now.timeIntervalSince(lastTime))
                    let dy = minY - prev
                    let velocity = Double(dy) / dt // pt/sec
                    let nextAngle = max(-3.5, min(3.5, velocity * 0.0028))
                    withAnimation(.easeOut(duration: 0.12)) {
                        tiltAngle = nextAngle
                    }
                }
                lastY = minY
                lastTime = now

                settleTask?.cancel()
                settleTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.80)) {
                        tiltAngle = 0
                    }
                }
            }
    }
}

extension View {
    func trackScrollVelocity(_ tiltAngle: Binding<Double>) -> some View {
        modifier(ScrollVelocityTracker(tiltAngle: tiltAngle))
    }

    func velocityTilt(angle: Double) -> some View {
        rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), perspective: 0.45)
    }
}

// MARK: - 10. Liquid Heart + Favorite Events Store

@MainActor
final class FavoriteEventsStore: ObservableObject {
    static let shared = FavoriteEventsStore()
    private let key = "hineni.favoriteEventIds.v1"

    @Published private(set) var favoriteIds: Set<String>

    private init() {
        let saved = UserDefaults.standard.stringArray(forKey: key) ?? []
        self.favoriteIds = Set(saved)
    }

    func isFavorite(_ eventId: String) -> Bool {
        favoriteIds.contains(eventId)
    }

    func toggle(_ eventId: String) {
        if favoriteIds.contains(eventId) {
            favoriteIds.remove(eventId)
        } else {
            favoriteIds.insert(eventId)
        }
        UserDefaults.standard.set(Array(favoriteIds), forKey: key)
    }
}

private struct HeartShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: w * 0.5, y: h * 0.90))
        p.addCurve(
            to: CGPoint(x: w * 0.06, y: h * 0.34),
            control1: CGPoint(x: w * 0.18, y: h * 0.68),
            control2: CGPoint(x: w * 0.06, y: h * 0.50)
        )
        p.addArc(
            center: CGPoint(x: w * 0.28, y: h * 0.30),
            radius: w * 0.22,
            startAngle: .degrees(180),
            endAngle: .degrees(0),
            clockwise: false
        )
        p.addArc(
            center: CGPoint(x: w * 0.72, y: h * 0.30),
            radius: w * 0.22,
            startAngle: .degrees(180),
            endAngle: .degrees(0),
            clockwise: false
        )
        p.addCurve(
            to: CGPoint(x: w * 0.5, y: h * 0.90),
            control1: CGPoint(x: w * 0.94, y: h * 0.50),
            control2: CGPoint(x: w * 0.82, y: h * 0.68)
        )
        return p
    }
}

struct LiquidHeartButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isActive: Bool
    var size: CGFloat = 18
    var activeColor: Color = HineniTheme.brandPink
    var inactiveColor: Color = HineniTheme.mutedForeground
    let action: () -> Void

    @State private var burstProgress: CGFloat = 0
    @State private var popScale: CGFloat = 1.0

    var body: some View {
        Button {
            Haptics.lightTap()
            if !isActive && !reduceMotion {
                burstProgress = 0
                withAnimation(.spring(response: 0.24, dampingFraction: 0.52)) {
                    popScale = 1.24
                }
                withAnimation(.easeOut(duration: 0.42)) {
                    burstProgress = 1.0
                }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 220_000_000)
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.70)) {
                        popScale = 1.0
                    }
                    try? await Task.sleep(nanoseconds: 240_000_000)
                    burstProgress = 0
                }
            }
            action()
        } label: {
            ZStack {
                if burstProgress > 0 && !reduceMotion {
                    ForEach(0..<6, id: \.self) { idx in
                        let rad = Double(idx) * (.pi / 3.0)
                        let dist = size * 0.9 * burstProgress
                        Circle()
                            .fill(activeColor)
                            .frame(width: 4, height: 4)
                            .offset(x: cos(rad) * dist, y: sin(rad) * dist)
                            .opacity(Double(1.0 - burstProgress))
                    }
                }

                ZStack {
                    HeartShape()
                        .fill(activeColor)
                        .offset(y: isActive ? 0 : size + 4)
                        .clipShape(HeartShape())

                    HeartShape()
                        .stroke(isActive ? activeColor : inactiveColor, lineWidth: 1.7)
                }
                .frame(width: size, height: size)
                .scaleEffect(popScale)
                .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.72), value: isActive)
            }
            .frame(width: size + 12, height: size + 12)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr(isActive ? "Remove favorite" : "Favorite"))
    }
}
#endif
