import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext

// Never export normal Telegram logs. Reconstruct every line from a closed numeric vocabulary.
func horizonSafeStartupPhases(_ input: String) -> [Int] {
    return input.split(separator: "\n").suffix(256).compactMap { line in
        let parts = line.split(separator: "=", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "v1 phase", let phase = Int(parts[1]),
            (1...14).contains(phase), String(phase) == parts[1] else { return nil }
        return phase
    }
}

func horizonDiagnosticReport() -> String {
    var lines = ["小飞机 — 隐私安全启动诊断", "Schema: 2"]
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    let numericVersion = { (value: String) -> String in
        return !value.isEmpty && value.count <= 24 && value.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) ? value : "unknown"
    }
    lines.append("App: \(numericVersion(version)) (\(numericVersion(build)))")
    let transfer = HorizonTransferPolicy.snapshot()
    lines.append("Transfer schema: 1; download tier: \(transfer.download.rawValue); upload boost: \(transfer.uploadBoost ? 1 : 0)")
    lines.append("Transfer scope: main app only; known >1MiB non-secret; CDN and Rust windows unchanged; no transfer identifiers or ordinary logs collected.")
    lines.append("OS major: \(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)")
    if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
       let pin = try? String(contentsOf: support.appendingPathComponent("HorizonStartup/storage-selection-v1.txt"), encoding: .utf8) {
        lines.append("Storage: \(pin == "private-v1" ? "private" : (pin.hasPrefix("group-v1:") ? "shared" : "unrecognized"))")
    } else {
        lines.append("Storage: unavailable")
    }
    if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
        for filename in ["startup.previous.log", "startup.log"] {
            lines.append(filename == "startup.log" ? "Current launch phases:" : "Previous launch phases:")
            let url = documents.appendingPathComponent("StartupDiagnostics").appendingPathComponent(filename)
            // Only the two dedicated bounded phase files; no recursive directory or account scans.
            if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attributes[.size] as? NSNumber, size.intValue <= 65536,
               let input = try? String(contentsOf: url, encoding: .utf8) {
                lines.append(contentsOf: horizonSafeStartupPhases(input).map { "phase=\($0)" })
            } else {
                lines.append("unavailable")
            }
        }
    }
    lines.append("Phases: 1 launch; 2 group available; 3 group unavailable; 4 private; 5 shared pinned; 6 storage unavailable; 7 write begin; 8 write passed; 9 write failed; 10 logger ready; 11 window attached; 12 terminating; 13 configuration conflict; 14 filesystem error.")
    lines.append("No chat text, account/peer/device identifiers, paths, URLs, keys, tokens or normal logs included. Nothing is uploaded until you choose a share destination.")
    return lines.joined(separator: "\n")
}
