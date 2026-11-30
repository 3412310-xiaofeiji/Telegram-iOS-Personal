import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import ItemListUI
import PresentationDataUtils
import AlertUI
import DeviceAccess
import SwiftUI
import ManualAITranslation
import ChatGPTTranslation
import BuildConfig

private final class XiaofeijiSettingsArguments {
    let action: (Int32) -> Void
    let upload: (Bool) -> Void
    init(action: @escaping (Int32) -> Void, upload: @escaping (Bool) -> Void) {
        self.action = action
        self.upload = upload
    }
}

private struct XiaofeijiSettingsEntry: ItemListNodeEntry {
    enum Kind: Equatable {
        case header(String)
        case text(String)
        case action(String)
        case check(String, Bool)
        case toggle(String, Bool)
    }
    let stableId: Int32
    let section: ItemListSectionId
    let kind: Kind

    static func < (lhs: Self, rhs: Self) -> Bool { return lhs.stableId < rhs.stableId }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! XiaofeijiSettingsArguments
        switch self.kind {
        case let .header(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .text(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .action(text):
            return ItemListDisclosureItem(presentationData: presentationData, title: text, label: "", sectionId: self.section, style: .blocks, action: {
                arguments.action(self.stableId)
            })
        case let .check(text, checked):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: text, style: .left, checked: checked, zeroSeparatorInsets: false, sectionId: self.section, action: {
                arguments.action(self.stableId)
            })
        case let .toggle(text, value):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, title: text, value: value, sectionId: self.section, style: .blocks, updated: arguments.upload)
        }
    }
}

// UI lives in SettingsUI. TelegramCore owns only the existing Foundation transfer policy.
// Exact bundle + group gating excludes official builds and every extension.
public func xiaofeijiSettingsController(context: AccountContext) -> ViewController {
    let refresh = ValuePromise<Int>(0, ignoreRepeated: false)
    var presentImpl: ((ViewController) -> Void)?
    var pushImpl: ((ViewController) -> Void)?
    let arguments = XiaofeijiSettingsArguments(action: { id in
        guard HorizonTransferPolicy.isSupported else { return }
        switch id {
        case 1, 2, 3:
            if let tier = HorizonDownloadTier(rawValue: Int(id - 1)) {
                HorizonTransferPolicy.set(download: tier, uploadBoost: HorizonTransferPolicy.snapshot().uploadBoost)
                refresh.set(0)
            }
        case 11:
            let data = context.sharedContext.currentPresentationData.with { $0 }
            presentImpl?(textAlertController(context: context, title: "恢复升级前外观？", text: "只恢复本 App 首次升级前保存的原生外观；不会删除聊天、帐号或修改独立聊天主题。", actions: [
                TextAlertAction(type: .genericAction, title: data.strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultAction, title: "恢复", action: {
                    let _ = horizonRestoreAppearance(accountManager: context.sharedContext.accountManager).startStandalone()
                })
            ]))
        case 12:
            presentImpl?(context.sharedContext.makeShareScreen(context: context, params: ShareControllerParams(subject: .text(horizonDiagnosticReport()), externalShare: true)))
        case 21:
            context.sharedContext.applicationBindings.registerForNotifications { _ in
                // This is an authorization/registration request, NOT proof of APNs delivery.
                DispatchQueue.main.async { refresh.set(0) }
            }
        case 22:
            context.sharedContext.applicationBindings.openSettings()
        case 23:
            pushImpl?(notificationsAndSoundsController(context: context, exceptionsList: nil))
        case 25, 26:
            guard let bundle = Bundle.main.bundleIdentifier,
                  let defaults = UserDefaults(suiteName: BuildConfig.appGroupIdentifier(baseAppBundleId: bundle)) else { return }
            let key = id == 25 ? "horizon.notifications.hideRecipientAccountName" : "horizon.notifications.cleanupLegacyEmpty"
            defaults.set(!defaults.bool(forKey: key), forKey: key)
            refresh.set(0)
        case 33:
            Task { @MainActor in
                context.sharedContext.applicationBindings.presentNativeController(ChatGPTTranslationPresentation.settingsController())
            }
        case 31:
            let controller = UIHostingController(rootView: NavigationView {
                ManualTranslationSettingsView()
            })
            context.sharedContext.applicationBindings.presentNativeController(controller)
        default:
            break
        }
    }, upload: { value in
        guard HorizonTransferPolicy.isSupported else { return }
        HorizonTransferPolicy.set(download: HorizonTransferPolicy.snapshot().download, uploadBoost: value)
        refresh.set(0)
    })

    let authorization = refresh.get()
    |> mapToSignal { _ in
        return DeviceAccess.authorizationStatus(applicationInForeground: context.sharedContext.applicationBindings.applicationInForeground, subject: .notifications)
    }
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, refresh.get(), authorization)
    |> map { presentationData, _, authorization -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let data = presentationData.withUpdated(theme: presentationData.theme.withModalBlocksBackground())
        var entries: [XiaofeijiSettingsEntry] = []
        func add(_ id: Int32, _ section: Int32, _ kind: XiaofeijiSettingsEntry.Kind) {
            entries.append(XiaofeijiSettingsEntry(stableId: id, section: section, kind: kind))
        }
        if HorizonTransferPolicy.isSupported {
            let transfer = HorizonTransferPolicy.snapshot()
            add(0, 0, .header("传输优化"))
            add(1, 0, .check("下载：关闭", transfer.download == .none))
            add(2, 0, .check("下载：中档", transfer.download == .medium))
            add(3, 0, .check("下载：最大（默认）", transfer.download == .maximum))
            add(4, 0, .toggle("上传 Boost", transfer.uploadBoost))
            add(5, 0, .text("新装与未保存选择的升级默认最大 + 上传 Boost，无需启用。选择跨启动保留，仅新任务生效。仅主 App、已知大小 >1MiB 的非秘密文件。最大下载：非 Rust 主站 1MiB / 12 并发，中档 512KiB / 8。Rust 动态窗口、CDN 128KiB 与校验不变。上传复用原 larger-parts / 30 并发，forceNoBigParts 不覆盖。可能增加发热、耗电或反而更慢；不绕过帐号、Premium 或服务器限速。"))
            add(10, 1, .header("外观与诊断"))
            add(11, 1, .action("恢复升级前外观"))
            add(12, 1, .action("预览并分享脱敏诊断"))
            add(13, 1, .text("首次升级已自动应用绿白外观，之后的主题和夜间模式选择保留，不会每次启动重置。诊断只包含白名单启动阶段、版本和传输配置；不读取消息、帐号标识、普通日志或令牌。选择分享目标前不会上传。"))
            add(20, 2, .header("通知与推送"))
            let status: String
            switch authorization {
            case .allowed: status = "系统通知已允许（不代表远程推送已送达）"
            case .denied: status = "系统通知已拒绝，请前往系统设置"
            case .unreachable: status = "系统通知提醒不可用，请检查系统设置"
            default: status = "系统通知尚未授权或状态未知"
            }
            add(21, 2, .action("请求通知权限与注册"))
            add(22, 2, .action("打开系统通知设置"))
            add(23, 2, .action("消息通知与声音"))
            add(24, 2, .text(status + "\n继续使用 Telegram 原生通知注册、消息解密与通知扩展。第三方推送不能通过复制 Swiftgram 的证书或身份启用：需要本 bundle 对应的有效推送 entitlement、签名描述文件及服务端 APNs 配置。自签包能否离线收推送仍待真机验证，本页不把授权成功当作推送可用。"))
            let notificationDefaults = Bundle.main.bundleIdentifier.flatMap { UserDefaults(suiteName: BuildConfig.appGroupIdentifier(baseAppBundleId: $0)) }
            add(25, 2, .check("通知隐藏接收账户名称", notificationDefaults?.bool(forKey: "horizon.notifications.hideRecipientAccountName") ?? false))
            add(26, 2, .check("清理旧版空通知占位（兼容）", notificationDefaults?.bool(forKey: "horizon.notifications.cleanupLegacyEmpty") ?? false))
            add(27, 2, .text("以上仅处理已送达通知的显示，默认关闭；隐藏接收账户名不等于隐藏全部消息内容，兼容清理仅移除完全空白的旧占位。离线推送未验证：需要目标 App ID 的合法 Push profile、匹配环境和 Telegram 自己 API application 设置中的 APNs provider certificate；Signulous 签名证书本身不是 provider 资格。LiveContainer 不支持远程推送。"))
            add(30, 3, .header("翻译"))
            add(31, 3, .action("手动 API Key 翻译设置"))
            add(32, 3, .text("此项是已有的手动 API Key 服务，不是 ChatGPT 帐号登录；仅手动选中文本并逐次确认才外发，可能按服务商 API 计费。不会静默改走付费 API。"))
            add(33, 3, .action("ChatGPT 官方登录与翻译（实验性）"))
            add(34, 3, .text("真实官方 OAuth 登录入口；仅供主动测试，尚未通过真机回调验证。登录后选择帐号允许的模型，再从消息菜单选择 ChatGPT翻译；逐次确认后仅发送该条文本。Plus 不保证接口资格，绝不回退 API Key。"))
        }
        let state = ItemListControllerState(presentationData: ItemListPresentationData(data), title: .text("小飞机"), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: data.strings.Common_Back))
        let list = ItemListNodeState(presentationData: ItemListPresentationData(data), entries: entries, style: .blocks, animateChanges: true)
        return (state, (list, arguments))
    }
    let controller = ItemListController(context: context, state: signal)
    presentImpl = { [weak controller] value in
        controller?.present(value, in: .window(.root))
    }
    pushImpl = { [weak controller] value in
        (controller?.navigationController as? NavigationController)?.pushViewController(value)
    }
    return controller
}
