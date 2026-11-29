import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext

// This UI is deliberately opt-in: upgrading must not replace a user's theme or data.
private let horizonAppearanceBackupKey = "HorizonAppearanceBackup.v2"

func horizonAppearancePreset(_ current: PresentationThemeSettings) -> PresentationThemeSettings {
    let reference: PresentationThemeReference = .builtin(.dayClassic)
    var accents = current.themeSpecificAccentColors
    var wallpapers = current.themeSpecificChatWallpapers
    let color = PresentationThemeAccentColor(index: 206001, baseColor: .custom, accentColor: 0x168544, bubbleColors: [0x95EC69], wallpaper: .color(0xEDEDED))
    accents[reference.index] = color
    wallpapers[reference.index] = .color(0xEDEDED)
    wallpapers[coloredThemeIndex(reference: reference, accentColor: color)] = .color(0xEDEDED)
    // Classic light theme supplies white incoming bubbles and the standard accessible list layout.
    // Keep automatic night mode, text sizes, per-chat themes and all account data unchanged.
    return current.withUpdatedTheme(reference)
        .withUpdatedThemeSpecificAccentColors(accents)
        .withUpdatedThemeSpecificChatWallpapers(wallpapers)
}

// Never export normal Telegram logs. Reconstruct every line from a closed numeric vocabulary.
func horizonSafeStartupPhases(_ input: String) -> [Int] {
    return input.split(separator: "\n").suffix(256).compactMap { line in
        let parts = line.split(separator: "=", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "v1 phase", let phase = Int(parts[1]),
            (1...14).contains(phase), String(phase) == parts[1] else { return nil }
        return phase
    }
}

private func horizonDiagnosticReport() -> String {
    var lines = ["Horizon V2 — privacy-safe startup report", "Schema: 2"]
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    let numericVersion = { (value: String) -> String in
        return !value.isEmpty && value.count <= 24 && value.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) ? value : "unknown"
    }
    lines.append("App: \(numericVersion(version)) (\(numericVersion(build)))")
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

func presentHorizonTools(context: AccountContext, present: @escaping (ViewController) -> Void) {
    guard Bundle.main.object(forInfoDictionaryKey: "HorizonAppGroupIdentifier") is String else { return }
    let data = context.sharedContext.currentPresentationData.with { $0 }
    let sheet = ActionSheetController(presentationData: data)
    var items: [ActionSheetItem] = []
    items.append(ActionSheetTextItem(title: "Horizon V2 · 外观与诊断 / Appearance & diagnostics"))
    items.append(ActionSheetButtonItem(title: "启用清新绿白外观 / Apply green & white", color: .accent, action: { [weak sheet] in
        sheet?.dismissAnimated()
        let confirmation = ActionSheetController(presentationData: data)
        confirmation.setItemGroups([ActionSheetItemGroup(items: [
            ActionSheetTextItem(title: "仅在确认后更换全局日间主题：绿白气泡、浅灰背景、绿色强调色。保留夜间模式、字号和聊天数据；不覆盖单独设置的聊天主题。会先备份当前外观，可从 Horizon 菜单恢复。\nChanges global light appearance only, after confirmation. Saves your previous appearance; keeps automatic night mode and chat data."),
            ActionSheetButtonItem(title: "确认应用 / Apply", color: .accent, action: { [weak confirmation] in
                confirmation?.dismissAnimated()
                let _ = updatePresentationThemeSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                    // Fail closed if the backup cannot be encoded; never destroy the last backup.
                    if UserDefaults.standard.data(forKey: horizonAppearanceBackupKey) == nil {
                        guard let backup = try? JSONEncoder().encode(current) else { return current }
                        UserDefaults.standard.set(backup, forKey: horizonAppearanceBackupKey)
                    }
                    return horizonAppearancePreset(current)
                }).startStandalone()
            })
        ]), ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak confirmation] in confirmation?.dismissAnimated() })])])
        present(confirmation)
    }))
    if let backup = UserDefaults.standard.data(forKey: horizonAppearanceBackupKey), let saved = try? JSONDecoder().decode(PresentationThemeSettings.self, from: backup) {
        items.append(ActionSheetButtonItem(title: "恢复上次外观 / Restore previous appearance", color: .accent, action: { [weak sheet] in
            sheet?.dismissAnimated()
            let _ = updatePresentationThemeSettingsInteractively(accountManager: context.sharedContext.accountManager, { current in
                return current.withUpdatedTheme(saved.theme)
                    .withUpdatedThemeSpecificAccentColors(saved.themeSpecificAccentColors)
                    .withUpdatedThemeSpecificChatWallpapers(saved.themeSpecificChatWallpapers)
            }).startStandalone()
        }))
    }
    items.append(ActionSheetButtonItem(title: "预览并分享脱敏诊断 / Preview safe diagnostics", color: .accent, action: { [weak sheet] in
        sheet?.dismissAnimated()
        let controller = context.sharedContext.makeShareScreen(context: context, params: ShareControllerParams(subject: .text(horizonDiagnosticReport()), externalShare: true))
        present(controller)
    }))
    items.append(ActionSheetTextItem(title: "本版不含全历史本人消息批删或额外传输加速。已采用官方 ChatGPT 计划 SIWC 协议作为后续登录方案，但移动端安全实现与回调尚未验收，本版不提供 OAuth 登录；不静默改走付费 API。现有手动 API Key 翻译不是 OAuth 登录。\nNot included: full-history own-message deletion or additional transfer acceleration. Official ChatGPT-plan SIWC is the selected login design, but mobile implementation and callback validation are pending; OAuth is not available in this build. No silent paid-API fallback. Manual API-key translation is not OAuth."))
    sheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [ActionSheetButtonItem(title: data.strings.Common_Cancel, color: .accent, action: { [weak sheet] in sheet?.dismissAnimated() })])])
    present(sheet)
}
