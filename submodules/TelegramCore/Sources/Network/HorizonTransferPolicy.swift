import Foundation

// Independently implemented parameter policy; reference: Swiftgram b460f1d8948e725331b34981cc2a563aeeae97fd.
// No Swiftgram services, credentials, app groups or source modules are imported.
public enum HorizonDownloadTier: Int {
    case none = 0
    case medium = 1
    case maximum = 2
}

public struct HorizonTransferSnapshot {
    public let download: HorizonDownloadTier
    public let uploadBoost: Bool

    public init(download: HorizonDownloadTier, uploadBoost: Bool) {
        self.download = download
        self.uploadBoost = uploadBoost
    }

    public func eligible(size: Int64?, secret: Bool) -> Bool {
        return !secret && (size ?? 0) > 1024 * 1024
    }

    public func usesV2(original: Bool, size: Int64?, secret: Bool) -> Bool {
        // Scoped automatic route migration, not a network-engine setting change.
        // Off returns the original routing decision; it never disables FetchV2.
        return original || (self.download != .none && self.eligible(size: size, secret: secret))
    }

    public func downloadPartSize(original: Int64, size: Int64?, secret: Bool, rust: Bool) -> Int64 {
        guard !rust, self.download != .none, self.eligible(size: size, secret: secret) else { return original }
        return max(original, self.download == .maximum ? 1024 * 1024 : 512 * 1024)
    }

    public func downloadPending(original: Int, size: Int64?, secret: Bool, rust: Bool) -> Int {
        guard !rust, self.download != .none, self.eligible(size: size, secret: secret) else { return original }
        return max(original, self.download == .maximum ? 12 : 8)
    }

    public func boostUpload(size: Int64?, secret: Bool, forceNoBigParts: Bool) -> Bool {
        return self.uploadBoost && !forceNoBigParts && self.eligible(size: size, secret: secret)
    }
}

public enum HorizonTransferPolicy {
    private static let lock = NSLock()
    private static let key = "HorizonTransferPolicy.v1"

    public static var isSupported: Bool {
        return self.isSupported(bundleIdentifier: Bundle.main.bundleIdentifier, group: Bundle.main.object(forInfoDictionaryKey: "HorizonAppGroupIdentifier") as? String)
    }

    public static func isSupported(bundleIdentifier: String?, group: String?) -> Bool {
        // Main self-signed app only: official builds and every extension are excluded.
        return bundleIdentifier == "org.h3412310.horizonchat" && group == "group.c62c547e05ec8894.2"
    }

    public static func read(defaults: UserDefaults, supported: Bool) -> HorizonTransferSnapshot {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard supported else { return HorizonTransferSnapshot(download: .none, uploadBoost: false) }
        let stored = defaults.dictionary(forKey: self.key)
        // Missing fields mean first install/upgrade, not a saved off preference.
        let tier = (stored?["download"] as? Int).flatMap(HorizonDownloadTier.init(rawValue:)) ?? .maximum
        let upload = stored?["uploadBoost"] as? Bool ?? true
        // One-time legacy medium -> enabled/maximum migration. Explicit off survives.
        // Persist under the existing key, so subsequent reads never reset a user choice.
        if tier == .medium {
            defaults.set(["download": HorizonDownloadTier.maximum.rawValue, "uploadBoost": upload] as [String: Any], forKey: self.key)
            return HorizonTransferSnapshot(download: .maximum, uploadBoost: upload)
        }
        return HorizonTransferSnapshot(download: tier, uploadBoost: upload)
    }

    public static func snapshot() -> HorizonTransferSnapshot {
        // UserDefaults is thread-safe; no shared mutable cached preferences object.
        return self.read(defaults: .standard, supported: self.isSupported)
    }

    public static func store(_ snapshot: HorizonTransferSnapshot, defaults: UserDefaults, supported: Bool) {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard supported else { return }
        // Only a primitive property list; never encode native Postbox preferences as JSON.
        defaults.set(["download": snapshot.download.rawValue, "uploadBoost": snapshot.uploadBoost] as [String: Any], forKey: self.key)
    }

    public static func set(download: HorizonDownloadTier, uploadBoost: Bool) {
        precondition(Thread.isMainThread)
        self.store(HorizonTransferSnapshot(download: download, uploadBoost: uploadBoost), defaults: .standard, supported: self.isSupported)
    }
}
