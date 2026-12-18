import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Cross-platform SHA-256 and HMAC-SHA256 primitives.
/// Uses Apple CryptoKit on iOS/macOS and a FIPS 180-4 / RFC 2104 Swift implementation on Linux
/// so HineniCore tests run natively in WSL without needing the Darwin SDK.
public enum PureCrypto {
    public static func sha256(_ data: Data) -> Data {
        #if canImport(CryptoKit)
        return Data(CryptoKit.SHA256.hash(data: data))
        #else
        return pureSHA256(data)
        #endif
    }

    public static func sha256Hex(_ string: String) -> String {
        hexEncode(sha256(Data(string.utf8)))
    }

    public static func hmacSHA256(key: Data, message: Data) -> Data {
        #if canImport(CryptoKit)
        let symKey = CryptoKit.SymmetricKey(data: key)
        let mac = CryptoKit.HMAC<CryptoKit.SHA256>.authenticationCode(for: message, using: symKey)
        return Data(mac)
        #else
        return pureHMACSHA256(key: key, message: message)
        #endif
    }

    public static func hmacSHA256Hex(key: Data, message: String) -> String {
        hexEncode(hmacSHA256(key: key, message: Data(message.utf8)))
    }

    public static func hexEncode(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    public static func hexDecode(_ hex: String) -> Data? {
        let chars = Array(hex)
        guard chars.count % 2 == 0 else { return nil }
        var bytes = Data()
        bytes.reserveCapacity(chars.count / 2)
        var i = 0
        while i < chars.count {
            let pair = String([chars[i], chars[i + 1]])
            guard let byte = UInt8(pair, radix: 16) else { return nil }
            bytes.append(byte)
            i += 2
        }
        return bytes
    }

    public static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= aBytes[i] ^ bBytes[i]
        }
        return diff == 0
    }

    // MARK: - FIPS 180-4 SHA-256 & RFC 2104 HMAC-SHA256 (Linux fallback)

    static func pureSHA256(_ input: Data) -> Data {
        let k: [UInt32] = [
            0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
            0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
            0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
            0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
            0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
            0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
            0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
            0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
        ]
        var h: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
            0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
        ]

        var padded = [UInt8](input)
        let bitLen = UInt64(padded.count) * 8
        padded.append(0x80)
        while (padded.count % 64) != 56 {
            padded.append(0x00)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            padded.append(UInt8((bitLen >> UInt64(shift)) & 0xff))
        }

        func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 {
            (x >> n) | (x << (32 - n))
        }

        var w = [UInt32](repeating: 0, count: 64)
        for chunkStart in stride(from: 0, to: padded.count, by: 64) {
            for i in 0..<16 {
                let b = chunkStart + i * 4
                w[i] = (UInt32(padded[b]) << 24)
                    | (UInt32(padded[b + 1]) << 16)
                    | (UInt32(padded[b + 2]) << 8)
                    | UInt32(padded[b + 3])
            }
            for i in 16..<64 {
                let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }

            var a = h[0], b = h[1], c = h[2], d = h[3]
            var e = h[4], f = h[5], g = h[6], hh = h[7]

            for i in 0..<64 {
                let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
                let ch = (e & f) ^ ((~e) & g)
                let temp1 = hh &+ s1 &+ ch &+ k[i] &+ w[i]
                let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
                let maj = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ maj

                hh = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }

            h[0] = h[0] &+ a
            h[1] = h[1] &+ b
            h[2] = h[2] &+ c
            h[3] = h[3] &+ d
            h[4] = h[4] &+ e
            h[5] = h[5] &+ f
            h[6] = h[6] &+ g
            h[7] = h[7] &+ hh
        }

        var out = Data()
        out.reserveCapacity(32)
        for val in h {
            out.append(UInt8((val >> 24) & 0xff))
            out.append(UInt8((val >> 16) & 0xff))
            out.append(UInt8((val >> 8) & 0xff))
            out.append(UInt8(val & 0xff))
        }
        return out
    }

    static func pureHMACSHA256(key: Data, message: Data) -> Data {
        let blockSize = 64
        var normalizedKey = [UInt8](key.count > blockSize ? pureSHA256(key) : key)
        if normalizedKey.count < blockSize {
            normalizedKey.append(contentsOf: repeatElement(0, count: blockSize - normalizedKey.count))
        }
        var oKeyPad = [UInt8](repeating: 0x5c, count: blockSize)
        var iKeyPad = [UInt8](repeating: 0x36, count: blockSize)
        for i in 0..<blockSize {
            oKeyPad[i] ^= normalizedKey[i]
            iKeyPad[i] ^= normalizedKey[i]
        }
        var inner = Data(iKeyPad)
        inner.append(message)
        let innerHash = pureSHA256(inner)
        var outer = Data(oKeyPad)
        outer.append(innerHash)
        return pureSHA256(outer)
    }
}
