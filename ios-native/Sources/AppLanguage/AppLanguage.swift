import Foundation
#if canImport(Combine)
import Combine
#endif

public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "en", french = "fr", spanish = "es", portuguese = "pt", german = "de"

    public var id: String { rawValue }

    /// Its own name for itself.
    public var label: String {
        switch self {
        case .english: return "English"
        case .french: return "Français"
        case .spanish: return "Español"
        case .portuguese: return "Português"
        case .german: return "Deutsch"
        }
    }

    public var translator: Translator? {
        guard self != .english, let url = Bundle.module.url(forResource: rawValue, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return Translator(json: data)
    }

    static let key = "flcone.language"

    /// The saved choice, or the phone's own language when the app has it.
    static var saved: AppLanguage {
        if let code = UserDefaults.standard.string(forKey: key), let language = AppLanguage(rawValue: code) { return language }
        return Locale.preferredLanguages.first.flatMap { AppLanguage(rawValue: String($0.prefix(2))) } ?? .english
    }
}

/// The language in use, readable from any thread.
private final class Current: @unchecked Sendable {
    static let shared = Current()
    private let lock = NSLock()
    private var translator: Translator?

    init() { translator = AppLanguage.saved.translator }

    func set(_ next: Translator?) {
        lock.lock()
        translator = next
        lock.unlock()
    }

    func translate(_ text: String) -> String {
        lock.lock()
        let t = translator
        lock.unlock()
        return t?.translate(text) ?? text
    }
}

#if canImport(Combine)
/// The one language of the whole app. Views with `.id(settings.language)` redraw when it changes.
@MainActor
public final class LanguageSettings: ObservableObject {
    public static let shared = LanguageSettings()
    @Published public private(set) var language = AppLanguage.saved

    public func choose(_ next: AppLanguage) {
        guard next != language else { return }
        UserDefaults.standard.set(next.rawValue, forKey: AppLanguage.key)
        Current.shared.set(next.translator)
        language = next
    }
}
#endif

/// The text to show for this English text in the chosen language.
public func tr(_ english: ShownText) -> String { Current.shared.translate(english.text) }

@_disfavoredOverload
public func tr(_ english: String) -> String { Current.shared.translate(english) }

/// A literal such as `"\(count) members"`, with whole numbers grouped (1,234) the way SwiftUI's Text shows them.
public struct ShownText: ExpressibleByStringInterpolation {
    public let text: String

    public init(stringLiteral value: String) { text = value }
    public init(stringInterpolation: StringInterpolation) { text = stringInterpolation.text }

    public struct StringInterpolation: StringInterpolationProtocol {
        var text = ""

        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) { text += literal }
        public mutating func appendInterpolation<T>(_ value: T) { text += "\(value)" }
        public mutating func appendInterpolation(_ value: Int) {
            let digits = Array(String(value.magnitude))
            var out = value < 0 ? "-" : ""
            for (i, d) in digits.enumerated() {
                if i > 0, (digits.count - i) % 3 == 0 { out += Locale.current.groupingSeparator ?? "," }
                out.append(d)
            }
            text += out
        }
    }
}
