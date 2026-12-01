import Foundation

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}
let mib: Int64 = 1024 * 1024
let maximum = HorizonTransferSnapshot(download: .maximum, uploadBoost: true)
let medium = HorizonTransferSnapshot(download: .medium, uploadBoost: true)
let off = HorizonTransferSnapshot(download: .none, uploadBoost: false)
let smallSizes: [Int64?] = [nil, 0, 1, mib - 1, mib]
for size in smallSizes {
    require(maximum.downloadPartSize(original: 131072, size: size, secret: false, rust: false) == 131072, "small/unknown download")
    require(maximum.downloadPending(original: 6, size: size, secret: false, rust: false) == 6, "small/unknown pending")
    require(!maximum.boostUpload(size: size, secret: false, forceNoBigParts: false), "small/unknown upload")
    require(!maximum.usesV2(original: false, size: size, secret: false), "small/unknown route")
}
for size in [mib + 1, 10 * mib - 1, 10 * mib, 10 * mib + 1, 100 * mib] {
    require(maximum.downloadPartSize(original: 131072, size: size, secret: false, rust: false) == mib, "maximum parts")
    require(medium.downloadPartSize(original: 131072, size: size, secret: false, rust: false) == 524288, "medium parts")
    require(maximum.downloadPending(original: 6, size: size, secret: false, rust: false) == 12, "maximum pending")
    require(medium.downloadPending(original: 6, size: size, secret: false, rust: false) == 8, "medium pending")
    require(maximum.downloadPending(original: 16, size: size, secret: false, rust: true) == 16, "Rust master")
    require(maximum.downloadPending(original: 32, size: size, secret: false, rust: true) == 32, "Rust CDN")
    require(maximum.downloadPartSize(original: 524288, size: size, secret: false, rust: true) == 524288, "Rust adaptive part unchanged")
    require(maximum.downloadPartSize(original: 131072, size: size, secret: true, rust: false) == 131072, "secret download")
    require(maximum.boostUpload(size: size, secret: false, forceNoBigParts: false), "upload boost")
    require(!maximum.boostUpload(size: size, secret: true, forceNoBigParts: false), "secret upload")
    require(!maximum.boostUpload(size: size, secret: false, forceNoBigParts: true), "forceNoBigParts")
    require(!off.boostUpload(size: size, secret: false, forceNoBigParts: false), "off upload")
    require(off.downloadPartSize(original: 131072, size: size, secret: false, rust: false) == 131072, "off download")
    require(off.downloadPending(original: 6, size: size, secret: false, rust: false) == 6, "off pending")
    require(!off.usesV2(original: false, size: size, secret: false), "off keeps V1")
    require(off.usesV2(original: true, size: size, secret: false), "off does not disable V2")
    require(maximum.usesV2(original: false, size: size, secret: false), "automatic V2 migration")
    require(!maximum.usesV2(original: false, size: size, secret: true), "no secret migration")
}
require(HorizonTransferPolicy.isSupported(bundleIdentifier: "org.h3412310.horizonchat", group: "group.c62c547e05ec8894.2"), "main supported")
for bundle in ["ph.telegra.Telegraph", "org.h3412310.horizonchat.Share", "org.h3412310.horizonchat.NotificationService"] {
    require(!HorizonTransferPolicy.isSupported(bundleIdentifier: bundle, group: "group.c62c547e05ec8894.2"), "official/extensions excluded")
}
require(!HorizonTransferPolicy.isSupported(bundleIdentifier: "org.h3412310.horizonchat", group: nil), "configuration required")
let suite = "HorizonTransferTests." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let initial = HorizonTransferPolicy.read(defaults: defaults, supported: true)
require(initial.download == .maximum && initial.uploadBoost, "13.2(7) upgrade/new install defaults maximum")
HorizonTransferPolicy.store(off, defaults: defaults, supported: true)
let reopened = UserDefaults(suiteName: suite)!
let savedOff = HorizonTransferPolicy.read(defaults: reopened, supported: true)
require(savedOff.download == .none && !savedOff.uploadBoost, "explicit off persists across reopen")
reopened.set(["download": 1, "uploadBoost": true], forKey: "HorizonTransferPolicy.v1")
let savedMedium = HorizonTransferPolicy.read(defaults: defaults, supported: true)
require(savedMedium.download == .maximum && savedMedium.uploadBoost, "legacy medium migrated to enabled maximum")
let unsupported = HorizonTransferPolicy.read(defaults: defaults, supported: false)
require(unsupported.download == .none && !unsupported.uploadBoost, "no other process defaults")
HorizonTransferPolicy.store(off, defaults: defaults, supported: false)
require(HorizonTransferPolicy.read(defaults: defaults, supported: true).download == .maximum, "unsupported writes ignored")
DispatchQueue.concurrentPerform(iterations: 100) { _ in
    let value = HorizonTransferPolicy.read(defaults: defaults, supported: true)
    require(value.download == .maximum && value.uploadBoost, "thread-safe immutable snapshots")
}
print("PASS: production Swift transfer policy, default maximum, explicit off persistence, boundaries, secret, forceNoBigParts, Rust, routing, scope, concurrent snapshots")

require(defaults.dictionary(forKey: "HorizonTransferPolicy.v1")?["download"] as? Int == 2, "migration persisted once")
HorizonTransferPolicy.store(off, defaults: defaults, supported: true)
require(HorizonTransferPolicy.read(defaults: reopened, supported: true).download == .none, "off after migration stays off")
HorizonTransferPolicy.store(HorizonTransferSnapshot(download: .maximum, uploadBoost: false), defaults: defaults, supported: true)
let independent = HorizonTransferPolicy.read(defaults: reopened, supported: true)
require(independent.download == .maximum && !independent.uploadBoost, "two switches persist independently")
