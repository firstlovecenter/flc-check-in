import Foundation

/// Rotating QR token + 6-digit HOTP-style PIN primitives.
/// Matches `src/utils/checkinsCrypto.ts` byte-for-byte.
public enum CheckinsCrypto {
    public static func generatePin() -> String {
        let value = UInt32.random(in: 0..<1_000_000)
        return String(format: "%06u", value)
    }

    public static func generateQrSecretHex() -> String {
        var bytes = Data(count: 32)
        for i in 0..<32 {
            bytes[i] = UInt8.random(in: 0...255)
        }
        return PureCrypto.hexEncode(bytes)
    }

    public static func currentBucket(timestampMs: Double = Date().timeIntervalSince1970 * 1000.0, windowSec: Int = 60) -> Int64 {
        Int64(floor(timestampMs / 1000.0 / Double(windowSec)))
    }

    public static func generateQrToken(secretHex: String, eventId: String, bucket: Int64? = nil) -> String? {
        guard let secretBytes = PureCrypto.hexDecode(secretHex) else { return nil }
        let b = bucket ?? currentBucket()
        let message = "\(eventId):\(b)"
        let sig = PureCrypto.hmacSHA256Hex(key: secretBytes, message: message)
        return "\(eventId):\(b):\(sig)"
    }

    public static func verifyQrToken(
        _ token: String,
        secretHex: String,
        eventId: String,
        timestampMs: Double = Date().timeIntervalSince1970 * 1000.0
    ) -> Bool {
        let parts = token.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return false }
        let tokenEventId = String(parts[0])
        let bucketStr = String(parts[1])
        let sig = String(parts[2])

        guard tokenEventId == eventId, let bucket = Int64(bucketStr) else { return false }
        guard let secretBytes = PureCrypto.hexDecode(secretHex) else { return false }

        let now = currentBucket(timestampMs: timestampMs)
        guard bucket == now || bucket == now - 1 else { return false }

        let expected = PureCrypto.hmacSHA256Hex(key: secretBytes, message: "\(eventId):\(bucket)")
        return PureCrypto.constantTimeEqual(expected, sig)
    }

    public static func generateRotatingPin(secretHex: String, eventId: String, bucket: Int64? = nil) -> String? {
        guard let secretBytes = PureCrypto.hexDecode(secretHex) else { return nil }
        let b = bucket ?? currentBucket(windowSec: 15)
        let sig = PureCrypto.hmacSHA256Hex(key: secretBytes, message: "\(eventId):\(b)")
        guard sig.count >= 8, let num = UInt32(String(sig.suffix(8)), radix: 16) else { return nil }
        return String(format: "%06u", num % 1_000_000)
    }
}
