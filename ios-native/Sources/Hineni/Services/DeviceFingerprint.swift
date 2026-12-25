import Foundation
import HineniCore
#if canImport(UIKit)
import UIKit
#endif

@MainActor
enum DeviceFingerprint {
    private static var cached: String?

    static func getInstallId() -> String {
        if let existing = KeychainStore.get(KeychainKeys.installId), !existing.isEmpty {
            return existing
        }
        let fresh = UUID().uuidString.lowercased()
        KeychainStore.set(fresh, for: KeychainKeys.installId)
        return fresh
    }

    /// Kept in the Keychain, so a reinstall is still the same phone. "app:" tells the server it isn't a browser.
    static func getFingerprint() -> String { "app:" + storedHash() }

    private static func storedHash() -> String {
        if let cached { return cached }
        if let persisted = KeychainStore.get(KeychainKeys.deviceFingerprint), !persisted.isEmpty {
            cached = persisted
            return persisted
        }

        var signals: [String] = [
            "inst:\(getInstallId())",
            "tz:\(TimeZone.current.identifier)",
            "lang:\(Locale.current.identifier)",
            "cpu:\(ProcessInfo.processInfo.processorCount)",
            "mem:\(ProcessInfo.processInfo.physicalMemory)",
        ]

        #if canImport(UIKit) && !os(macOS)
        let dev = UIDevice.current
        if let idfv = dev.identifierForVendor?.uuidString {
            signals.append("idfv:\(idfv)")
        }
        signals.append("model:\(dev.model)")
        signals.append("sys:\(dev.systemName)-\(dev.systemVersion)")
        let bounds = UIScreen.main.bounds
        let scale = UIScreen.main.scale
        signals.append("scr:\(Int(bounds.width))x\(Int(bounds.height))x\(scale)")
        #endif

        let fp = PureCrypto.sha256Hex(signals.joined(separator: "||"))
        KeychainStore.set(fp, for: KeychainKeys.deviceFingerprint)
        cached = fp
        return fp
    }

    static func reset() {
        cached = nil
        KeychainStore.delete(KeychainKeys.deviceFingerprint)
    }
}
