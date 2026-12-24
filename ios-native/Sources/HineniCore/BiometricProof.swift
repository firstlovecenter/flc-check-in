import Foundation

/// What the phone signs after a Face ID or Touch ID match; the biometric-checkin function verifies it.
public struct BiometricProof: Sendable, Equatable {
    public let nonce: String
    /// Sent and signed as this exact text.
    public let lat: String
    public let lng: String
    public var publicKey = ""
    public var signature = ""

    public init(nonce: String, lat: Double, lng: Double) {
        let posix = Locale(identifier: "en_US_POSIX")
        self.nonce = nonce
        self.lat = String(format: "%.7f", locale: posix, lat)
        self.lng = String(format: "%.7f", locale: posix, lng)
    }

    /// Must match signedMessage() in supabase/functions/biometric-checkin/signature.ts.
    public func message(eventId: String, memberId: String, fingerprint: String) -> String {
        Self.signedText(nonce, eventId, memberId, fingerprint, lat, lng)
    }

    /// What the phone signs when it is set up after sign-in: enrolmentFields() in signature.ts.
    public static func enrolmentMessage(nonce: String, memberId: String, fingerprint: String) -> String {
        signedText(nonce, "enrol", memberId, fingerprint, "", "")
    }

    private static func signedText(_ fields: String...) -> String {
        (["hineni-biometric-v1"] + fields).joined(separator: "\n")
    }
}

/// Whether this phone is set up for biometric check-in, and for whom.
public struct BiometricStatus: Sendable, Equatable, Identifiable {
    public let registered: Bool
    public let otherPhone: Bool
    public let otherMember: Bool
    public var id: String { "\(registered)-\(otherPhone)-\(otherMember)" }

    public init(registered: Bool, otherPhone: Bool, otherMember: Bool) {
        self.registered = registered
        self.otherPhone = otherPhone
        self.otherMember = otherMember
    }
}
