#if canImport(SwiftUI)
import AppLanguage
import SwiftUI

/// Shows an error beside the button that caused it. Buttons in Theme note when they are tapped;
/// a screen's error then appears under the last one tapped, or where `ScreenError` stands
/// when no button is to blame (loading, scanning) or that button is gone.
struct ActionErrors {
    var message: String?
    var button: UUID?
    var tapped: (UUID?) -> Void = { _ in }
}

private struct ActionErrorsKey: EnvironmentKey {
    static var defaultValue: ActionErrors { ActionErrors() }
}

extension EnvironmentValues {
    var actionErrors: ActionErrors {
        get { self[ActionErrorsKey.self] }
        set { self[ActionErrorsKey.self] = newValue }
    }
}

struct ActionErrorHost<Content: View>: View {
    let message: String?
    let content: Content
    @State private var button: UUID?
    @State private var tappedAt = Date.distantPast

    init(_ message: String?, @ViewBuilder content: () -> Content) {
        self.message = message
        self.content = content()
    }

    var body: some View {
        content
            .environment(\.actionErrors, ActionErrors(message: message, button: button) { id in
                button = id
                tappedAt = Date()
            })
            .onChange(of: message) { new in
                // Long after a tap, an error is more likely from refreshing the screen.
                if new != nil && Date().timeIntervalSince(tappedAt) > 60 { button = nil }
            }
    }
}

struct ScreenError: View {
    @Environment(\.actionErrors) private var errors
    let message: String?
    let title: String?
    let inSection: Bool

    init(_ message: String?, title: String? = nil, inSection: Bool = false) {
        self.message = message
        self.title = title
        self.inSection = inSection
    }

    var body: some View {
        if let message, errors.button == nil {
            if inSection {
                Section { BannerAlert(kind: .error, title: title, message: message) }
            } else {
                BannerAlert(kind: .error, title: title, message: message)
            }
        }
    }
}

struct ActionErrorBelow: ViewModifier {
    @Environment(\.actionErrors) private var errors
    let id: UUID

    func body(content: Content) -> some View {
        VStack(spacing: 8) {
            content
            if errors.button == id, let message = errors.message {
                BannerAlert(kind: .error, message: message)
            }
        }
        .onDisappear {
            if errors.button == id { errors.tapped(nil) }
        }
    }
}

/// Wraps a button so that errors from its action appear under it.
struct ActionErrorSlot<Content: View>: View {
    @Environment(\.actionErrors) private var errors
    @State private var id = UUID()
    let action: () -> Void
    @ViewBuilder let content: (@escaping () -> Void) -> Content

    var body: some View {
        content {
            errors.tapped(id)
            action()
        }
        .modifier(ActionErrorBelow(id: id))
    }
}

/// A plain `Button` whose errors appear under it.
struct ErrorButton<Label: View>: View {
    let role: ButtonRole?
    let action: () -> Void
    let label: Label

    init(role: ButtonRole? = nil, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.role = role
        self.action = action
        self.label = label()
    }

    var body: some View {
        ActionErrorSlot(action: action) { action in
            Button(role: role, action: action) { label }
        }
    }
}

extension ErrorButton where Label == Text {
    init(_ title: String, action: @escaping () -> Void) {
        self.init(action: action) { Text(tr(title)) }
    }
}
#endif
