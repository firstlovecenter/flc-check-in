import Foundation

/// Check-in is locked to one phone per person.
public enum PhoneLock {
    /// Nil when the refusal isn't about the phone.
    public static func message(for reason: String?, owner: String? = nil) -> String? {
        switch reason {
        case "phone_not_yours": return "Your check-in is locked to another phone. Use that phone, or ask an admin to release it."
        case "phone_of_other":
            guard let owner, !owner.isEmpty else { return "This phone is locked to another member. Check in on your own phone, or ask an admin to release it." }
            return "This phone is locked to \(owner). Check in on your own phone, or ask an admin to release it."
        case "phone_unknown": return "We could not identify this phone. Try again."
        case "phone_own": return "You can't release your own phone. Ask another admin."
        case "phone_not_your_member": return "You can only release phones for people in churches you administer."
        case "phone_none": return "This member has no locked phone."
        default: return nil
        }
    }

    /// Refusals that trying again on this phone can't fix.
    public static func isFinal(_ reason: String?) -> Bool {
        ["device_already_used", "phone_not_yours", "phone_of_other"].contains(reason)
    }
}

/// A finished scan from the camera page: 128 numbers per template. No photo leaves the page.
public struct FaceScan: Sendable, Equatable {
    public let templates: [[Double]]

    /// Nil when it isn't what the page should send.
    public init?(json: String) {
        struct Body: Decodable { let templates: [[Double]] }
        guard let body = try? JSONDecoder().decode(Body.self, from: Data(json.utf8)),
              !body.templates.isEmpty, body.templates.allSatisfy({ $0.count == 128 }) else { return nil }
        templates = body.templates
    }

    /// Wording for refusals only face scans can get; nil for the ones every method shares.
    public static func message(for reason: String?) -> String? {
        switch reason {
        case "face_unclear": return "The scan wasn't clear enough. Try again in better light."
        case "face_no_match": return "This doesn't match your saved face. Try again in better light, or use another method."
        case "face_not_set_up": return "Your face isn't set up yet. Open Profile Setup in your profile."
        case "face_already_set": return "Your face is already set up. Ask an admin to clear it before you scan again."
        case "own_face": return "You can't clear your own face. Ask another admin."
        case "not_your_member": return "You can only clear faces for people in churches you administer."
        case "no_saved_face": return "This member has no saved face."
        case "face_locked": return "Too many tries. Wait 5 minutes or use another method."
        case "admin_outside_fence": return "This device is outside the meeting area."
        case "forbidden": return "Only the person who created this event can check others in by face."
        default: return nil
        }
    }
}
