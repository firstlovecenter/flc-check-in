#if canImport(LocalAuthentication) && canImport(UIKit)
import AppLanguage
import Foundation
import LocalAuthentication
import Security
import SwiftUI
import UIKit

/// Sign-in with this phone's own Face ID or Touch ID. The sign-in details sit in the Keychain behind
/// a match, and iOS destroys them when a face or finger is added. Not related to face check-in.
@MainActor
public final class BiometricLogin: ObservableObject {
    public static let shared = BiometricLogin()

    struct Credentials: Codable {
        let email: String
        let password: String
    }

    public enum Outcome {
        case done
        case cancelled
        case failed(String)
    }

    @Published private(set) var isOn = UserDefaults.standard.bool(forKey: Keys.isOn)
    /// Waiting for the phone's owner. Shown in its own window so it also covers open sheets.
    @Published private(set) var isLocked = false {
        didSet { updateLockWindow() }
    }
    /// Locked since launch, so the app must not be drawn yet.
    @Published public private(set) var isLockedAtLaunch = false
    /// Held in memory only while the person decides.
    @Published var offer: Credentials?
    /// Not straight after signing out.
    private(set) var promptsOnLogin = true

    /// Set by the app.
    var signIn: (String, String) async throws -> Void = { _, _ in }
    var signOut: () -> Void = {}

    private static let lockAfter: Duration = .seconds(5 * 60)
    private var hasSession = false
    private var backgroundSince: ContinuousClock.Instant?
    private var lockWindow: UIWindow?

    private enum Keys {
        static let isOn = "hineni.biometricLogin.on"
        static let owner = "hineni.biometricLogin.owner"
        static let declined = "hineni.biometricLogin.declined"
        static let item = "biometricLogin.v1"
        static let service = "com.firstlovecenter.biometricLogin"
    }

    // MARK: - This phone

    static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// "Face ID" or "Touch ID", whichever this device has.
    static var name: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType == .touchID ? "Touch ID" : "Face ID"
    }

    static var symbol: String { name == "Touch ID" ? "touchid" : "faceid" }

    // MARK: - Session

    public func sessionRestored() {
        hasSession = true
        guard isOn else { return }
        isLockedAtLaunch = true
        isLocked = true
    }

    /// After someone typed their password.
    public func signedIn(email: String, password: String) {
        hasSession = true
        let owner = Self.normalised(email)
        if UserDefaults.standard.string(forKey: Keys.owner) != owner { turnOff() }
        if !isOn, Self.isAvailable, UserDefaults.standard.string(forKey: Keys.declined) != owner {
            offer = Credentials(email: email, password: password)
        }
    }

    func signedOut() {
        hasSession = false
        offer = nil
        promptsOnLogin = false
        isLocked = false
        isLockedAtLaunch = false
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            backgroundSince = .now
        case .active:
            if let since = backgroundSince, hasSession, isOn, .now - since >= Self.lockAfter { isLocked = true }
            backgroundSince = nil
            updateLockWindow()
        default:
            break
        }
    }

    // MARK: - Actions

    func turnOn(_ credentials: Credentials) async -> Outcome {
        guard let access = Self.access(), let data = try? JSONEncoder().encode(credentials) else { return .failed(Self.unavailable) }
        let (context, problem) = await Self.confirm(access, .createItem, reason: "Turn on sign-in with \(Self.name)")
        guard let context else { return problem }
        SecItemDelete(Self.query as CFDictionary)
        var item = Self.query
        item[kSecValueData as String] = data
        item[kSecAttrAccessControl as String] = access
        item[kSecUseAuthenticationContext as String] = context
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { return .failed(Self.unavailable) }
        UserDefaults.standard.set(true, forKey: Keys.isOn)
        UserDefaults.standard.set(Self.normalised(credentials.email), forKey: Keys.owner)
        UserDefaults.standard.removeObject(forKey: Keys.declined)
        isOn = true
        offer = nil
        return .done
    }

    func turnOff() {
        SecItemDelete(Self.query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: Keys.isOn)
        UserDefaults.standard.removeObject(forKey: Keys.owner)
        isOn = false
    }

    func declineOffer() {
        if let offer { UserDefaults.standard.set(Self.normalised(offer.email), forKey: Keys.declined) }
        offer = nil
    }

    /// Opens a locked app, or signs in again when there is no session.
    func unlock() async -> Outcome {
        guard let access = Self.access() else { return .failed(Self.unavailable) }
        let (context, problem) = await Self.confirm(access, .useItem, reason: "Sign in")
        guard let context else { return problem }
        var query = Self.query
        query[kSecReturnData as String] = true
        query[kSecUseAuthenticationContext as String] = context
        var found: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data,
              let saved = try? JSONDecoder().decode(Credentials.self, from: data) else {
            turnOff()
            return .failed("The faces or fingers on this phone changed. Sign in with your password to turn this on again.")
        }
        if !hasSession {
            do {
                try await signIn(saved.email, saved.password)
                hasSession = true
            } catch AuthServiceError.rejected {
                turnOff()
                return .failed("Your saved password no longer works. Sign in with your current password.")
            } catch {
                return .failed(error.userMessage)
            }
        }
        isLocked = false
        isLockedAtLaunch = false
        return .done
    }

    // MARK: - Keychain and matching

    private static let unavailable = "This phone couldn't confirm it's you. Use your password."

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Keys.service, kSecAttrAccount as String: Keys.item]
    }

    private static func normalised(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func access() -> SecAccessControl? {
        SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil)
    }

    /// The context is nil unless the face or finger matched.
    private static func confirm(
        _ access: SecAccessControl, _ operation: LAAccessControlOperation, reason: String
    ) async -> (LAContext?, Outcome) {
        let context = LAContext()
        context.localizedFallbackTitle = "" // No passcode fallback: the app offers the password itself.
        var problem: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &problem) else {
            return (nil, outcome(forCode: problem?.code))
        }
        let failure: Int? = await withCheckedContinuation { continuation in
            context.evaluateAccessControl(access, operation: operation, localizedReason: tr(reason)) { @Sendable success, error in
                continuation.resume(returning: success ? nil : (error as NSError?)?.code ?? LAError.authenticationFailed.rawValue)
            }
        }
        if let failure { return (nil, outcome(forCode: failure)) }
        return (context, .done)
    }

    private static func outcome(forCode code: Int?) -> Outcome {
        switch code.flatMap(LAError.Code.init(rawValue:)) {
        case .userCancel, .systemCancel, .appCancel, .userFallback:
            return .cancelled
        case .biometryLockout:
            return .failed("\(name) is locked after too many attempts. Lock your phone, unlock it with your passcode, then try again.")
        case .biometryNotEnrolled, .passcodeNotSet:
            return .failed("\(name) isn't set up on this phone. Use your password.")
        case .biometryNotAvailable:
            return .failed("\(name) is turned off for this app. Turn it on in Settings, or use your password.")
        case .authenticationFailed:
            return .failed("\(name) didn't recognise you. Please try again.")
        default:
            return .failed(unavailable)
        }
    }

    // MARK: - Lock window

    private func updateLockWindow() {
        guard isLocked else {
            lockWindow?.isHidden = true
            lockWindow = nil
            return
        }
        guard lockWindow == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        if let app = scene.windows.first(where: \.isKeyWindow) {
            window.overrideUserInterfaceStyle = app.rootViewController?.traitCollection.userInterfaceStyle ?? .unspecified
        }
        window.rootViewController = UIHostingController(rootView: BiometricLockView(login: self))
        window.isHidden = false
        lockWindow = window
    }
}
#endif
