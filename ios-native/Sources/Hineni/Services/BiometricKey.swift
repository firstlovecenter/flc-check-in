#if canImport(LocalAuthentication) && canImport(CryptoKit)
import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Face ID or Touch ID confirmation that the server can verify. iOS does the matching, and a match
/// unlocks a private key that never leaves the Secure Enclave. Adding a face or finger to the phone
/// makes the key unusable, so a new one is registered. The app never sees face or fingerprint data.
@MainActor
enum BiometricKey {
    enum Outcome {
        case signed(publicKey: String, signature: String)
        case cancelled
        case failed(String)
    }

    private static let storageKey = "hineni.biometricKey.v1"

    static var isAvailable: Bool {
        SecureEnclave.isAvailable && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// "Face ID" or "Touch ID", whichever this device has.
    static var name: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return context.biometryType == .touchID ? "Touch ID" : "Face ID"
    }

    static var symbol: String { name == "Touch ID" ? "touchid" : "faceid" }

    static func sign(_ message: Data, reason: String) async -> Outcome {
        let context = LAContext()
        context.localizedFallbackTitle = "" // No passcode fallback: only the face or finger counts.
        var problem: NSError?
        guard SecureEnclave.isAvailable,
              context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &problem),
              let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], nil)
        else { return outcome(forCode: problem?.code) }

        let failure: Int? = await withCheckedContinuation { continuation in
            context.evaluateAccessControl(access, operation: .useKeySign, localizedReason: reason) { @Sendable success, error in
                continuation.resume(returning: success ? nil : (error as NSError?)?.code ?? LAError.authenticationFailed.rawValue)
            }
        }
        if let failure { return outcome(forCode: failure) }

        if let saved = KeychainStore.get(storageKey).flatMap({ Data(base64Encoded: $0) }),
           let key = try? SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: saved, authenticationContext: context),
           let signed = try? sign(message, with: key) {
            return signed
        }
        // First use, or the enrolled faces or fingers changed.
        do {
            let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access, authenticationContext: context)
            let signed = try sign(message, with: key)
            KeychainStore.set(key.dataRepresentation.base64EncodedString(), for: storageKey)
            return signed
        } catch {
            return outcome(forCode: nil)
        }
    }

    private static func sign(_ message: Data, with key: SecureEnclave.P256.Signing.PrivateKey) throws -> Outcome {
        .signed(
            publicKey: key.publicKey.derRepresentation.base64EncodedString(),
            signature: try key.signature(for: message).derRepresentation.base64EncodedString()
        )
    }

    private static func outcome(forCode code: Int?) -> Outcome {
        switch code.flatMap(LAError.Code.init(rawValue:)) {
        case .userCancel, .systemCancel, .appCancel, .userFallback:
            return .cancelled
        case .biometryLockout:
            return .failed("\(name) is locked after too many attempts. Lock your phone, unlock it with your passcode, then try again.")
        case .biometryNotEnrolled, .passcodeNotSet:
            return .failed("\(name) isn't set up on this phone. Set it up in Settings, or use another check-in method.")
        case .biometryNotAvailable:
            return .failed("\(name) is turned off for this app. Turn it on in Settings, or use another check-in method.")
        case .authenticationFailed:
            return .failed("\(name) didn't recognise you. Please try again.")
        default:
            return .failed("This phone couldn't confirm it's you. Please try again, or use another check-in method.")
        }
    }
}
#endif
