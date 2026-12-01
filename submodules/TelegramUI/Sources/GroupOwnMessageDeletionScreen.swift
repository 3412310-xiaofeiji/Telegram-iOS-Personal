// Copyright (c) 2026. GPL-2.0-or-later; see repository LICENSE.
import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import PresentationDataUtils
import AccountContext
import AlertUI
import ContextUI
import LocalizedPeerData
import ChatGPTTranslation

/// A separate current-chat screen: never a global Settings deletion action.
final class GroupOwnMessageDeletionScreen: ViewController {
    private let context: AccountContext
    private let session: GroupOwnMessageDeletionSession
    private let status = UILabel()
    private let identity = UILabel()
    private let everyone = UIButton(type: .system)
    private let onlyMe = UIButton(type: .system)
    private let close = UIButton(type: .system)
    private let subscription = MetaDisposable()
    private let identitySubscription = MetaDisposable()
    private var identityText = ""
    private var readyCount: Int?
    private var backgroundObserver: NSObjectProtocol?

    init(context: AccountContext, peerId: EnginePeer.Id) {
        self.context = context
        self.session = context.engine.messages.groupOwnMessageDeletionSession(peerId: peerId)
        super.init(navigationBarPresentationData: nil)
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.session.cancel() }
        session.diagnosticEvent = { [weak self] event in
            guard let self else { return }
            let stage: SIWCDiagnosticEvent
            switch event {
            case .capability: stage = .groupCapability
            case .scanPage: stage = .groupScanPage
            case .preview: stage = .groupPreview
            case .confirmation: stage = .groupConfirmation
            case .revalidate: stage = .groupRevalidate
            case .submit: stage = .groupSubmit
            case .acknowledged: stage = .groupAcknowledged
            }
            ChatGPTServices.authorization.diagnostics.record(stage, processed: self.session.diagnosticExamined,
                total: self.session.diagnosticSelected, skipped: self.session.diagnosticSkipped,
                batches: self.session.diagnosticAcknowledgedBatches, pages: self.session.diagnosticPages,
                chatType: self.session.chatKind.rawValue, deleteMode: self.session.deletionMode?.rawValue,
                excluded: max(0, self.session.diagnosticExamined - self.session.diagnosticSelected))
        }
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { subscription.dispose(); identitySubscription.dispose(); if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) } }

    override func loadDisplayNode() {
        displayNode = ASDisplayNode()
        displayNode.backgroundColor = .systemBackground
        displayNodeDidLoad()
        let header = UILabel(); header.text = "批删当前聊天的本人普通消息\n支持普通群、超级群及普通用户私聊；不处理其他会话\n先扫描预览，再选择删除方式并二次确认\n超级群覆盖全话题；不跟随群迁移。删除不可撤销。"; header.font = .boldSystemFont(ofSize: 20); header.numberOfLines = 0
        identity.numberOfLines = 0; status.numberOfLines = 0
        identity.font = .systemFont(ofSize: 15); status.font = .systemFont(ofSize: 16)
        everyone.setTitle("为所有人 / 双方删除本人消息…", for: .normal)
        onlyMe.setTitle("仅为我删除本人消息…", for: .normal)
        onlyMe.addTarget(self, action: #selector(confirmOnlyMe), for: .touchUpInside)
        close.setTitle("停止并关闭", for: .normal)
        everyone.addTarget(self, action: #selector(confirmEveryone), for: .touchUpInside)
        close.addTarget(self, action: #selector(stop), for: .touchUpInside)
        let diagnostics = UIButton(type: .system)
        diagnostics.setTitle("查看 / 复制 / 导出安全诊断", for: .normal)
        diagnostics.addTarget(self, action: #selector(openDiagnostics), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [header, identity, status, onlyMe, everyone, diagnostics])
        stack.axis = .vertical; stack.spacing = 20
        let scroll = UIScrollView()
        displayNode.view.addSubview(scroll); displayNode.view.addSubview(close)
        scroll.addSubview(stack)
        let layoutViews: [UIView] = [scroll, close, stack]
        for view in layoutViews { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            close.leadingAnchor.constraint(equalTo: displayNode.view.leadingAnchor, constant: 24),
            close.trailingAnchor.constraint(equalTo: displayNode.view.trailingAnchor, constant: -24),
            close.bottomAnchor.constraint(equalTo: displayNode.view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            close.heightAnchor.constraint(equalToConstant: 48),
            scroll.leadingAnchor.constraint(equalTo: displayNode.view.leadingAnchor, constant: 24),
            scroll.trailingAnchor.constraint(equalTo: displayNode.view.trailingAnchor, constant: -24),
            scroll.topAnchor.constraint(equalTo: displayNode.view.safeAreaLayoutGuide.topAnchor, constant: 24),
            scroll.bottomAnchor.constraint(equalTo: close.topAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
        everyone.isHidden = true; onlyMe.isHidden = true
        status.text = "正在确认账户与当前聊天…"
        subscription.set((session.state |> deliverOnMainQueue).start(next: { [weak self] in self?.render($0) }))
        let ownId = session.accountPeerId; let peerId = session.peerId
        identitySubscription.set((context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Peer(id: ownId),
            TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
        ) |> deliverOnMainQueue).start(next: { [weak self] own, target in
            guard let self else { return }
            guard let own, let target else { ChatGPTServices.authorization.diagnostics.record(.groupFailureSafety); self.status.text = "无法确认账户或聊天；未扫描、未删除。"; return }
            let names = (own.compactDisplayTitle, target.compactDisplayTitle)
            self.identityText = "账户：\(names.0)\n当前聊天：\(names.1)"
            self.identity.text = self.identityText
            self.session.scan()
        }))
    }
    private func render(_ state: GroupOwnMessageDeletionState) {
        let log = ChatGPTServices.authorization.diagnostics
        switch state {
        case .idle: break
        case let .scanning(examined, selected): log.record(.groupScan, processed: examined, total: selected)
        case let .ready(selected, examined): log.record(.groupReady, processed: examined, total: selected)
        case let .deleting(acknowledged, skipped, total): log.record(.groupBatch, processed: acknowledged, total: total, skipped: skipped, batches: session.diagnosticAcknowledgedBatches, pages: session.diagnosticPages, chatType: session.chatKind.rawValue, deleteMode: session.deletionMode?.rawValue)
        case let .waiting(seconds): log.record(.groupWaiting, pending: seconds)
        case let .finished(acknowledged, skipped, total): log.record(.groupFinished, processed: acknowledged, total: total, skipped: skipped, batches: session.diagnosticAcknowledgedBatches, pages: session.diagnosticPages, chatType: session.chatKind.rawValue, deleteMode: session.deletionMode?.rawValue)
        case let .cancelled(acknowledged, possiblyInFlight): log.record(.groupCancelled, processed: acknowledged, pending: possiblyInFlight, batches: session.diagnosticAcknowledgedBatches, pages: session.diagnosticPages, chatType: session.chatKind.rawValue, deleteMode: session.deletionMode?.rawValue)
        case let .failed(_, acknowledged, possiblyInFlight):
            let event: SIWCDiagnosticEvent
            switch session.diagnosticFailureCode {
            case .none, .safetyValidation: event = .groupFailureSafety
            case .rateLimit: event = .groupFailureRateLimit
            case .permission: event = .groupFailurePermission
            case .access: event = .groupFailureAccess
            case .network: event = .groupFailureNetwork
            }
            log.record(event, processed: acknowledged, pending: possiblyInFlight, batches: session.diagnosticAcknowledgedBatches, pages: session.diagnosticPages, chatType: session.chatKind.rawValue, deleteMode: session.deletionMode?.rawValue)
        }
        everyone.isHidden = true; onlyMe.isHidden = true; readyCount = nil
        switch state {
        case .idle: break
        case let .scanning(examined, selected):
            status.text = "扫描中：已检查 \(examined) 条，找到本人普通消息 \(selected) 条。尚未删除。"
        case let .ready(selected, examined):
            readyCount = selected
            everyone.isHidden = selected == 0
            onlyMe.isHidden = selected == 0 || session.chatKind == .supergroup
            status.text = "扫描已到达当前账户可访问的服务器历史末尾：检查 \(examined) 条，候选 \(selected) 条。仅限本次扫描的普通云端消息；服务消息、定时消息、机器人代发、匿名或以频道身份发送及首屏快照之后新增的消息不在范围内。超级群覆盖所有话题；不扫描迁移前旧群或其他聊天。请选择仅为我（普通群/私聊）或为所有人/双方（需服务器允许），仍需不可逆确认。"
        case let .deleting(acknowledged, skipped, total):
            status.text = "候选 \(total) 条；服务器已确认涉及 \(acknowledged) 个消息 ID 的删除请求；复核跳过 \(skipped) 条。取消只能阻止后续批次。"
        case let .waiting(seconds):
            status.text = "Telegram 要求等待 \(seconds) 秒（服务器返回的等待时长，非倒计时）。只读扫描/复核可由网络层等待；删除请求不自动等待重试，返回限流则停止并保留在途不确定性。"
        case let .finished(acknowledged, skipped, total):
            status.text = "处理结束：候选 \(total)；服务器确认的请求涉及 \(acknowledged) 个 ID；复核跳过 \(skipped)。这不是实际新删除条数：服务器不返回逐条删除计数。无撤销功能。"
        case let .cancelled(acknowledged, possiblyInFlight):
            status.text = "已停止后续批次。此前已确认 \(acknowledged) 个 ID；当前最多 \(possiblyInFlight) 个 ID 的请求可能已发出，无法撤销。"
        case let .failed(reason, acknowledged, possiblyInFlight):
            status.text = "\(reason)\n此前已确认 \(acknowledged) 个 ID；当前最多 \(possiblyInFlight) 个 ID 结果未知。未自动重试失败批次。"
        }
    }
    @objc private func confirmEveryone() { confirm(mode: .everyone) }
    @objc private func confirmOnlyMe() { confirm(mode: .onlyMe) }
    private func confirm(mode: OwnMessageDeletionMode) {
        guard let count = readyCount, count > 0,
              session.chatKind != .supergroup || mode == .everyone else { return }
        let meaning: String
        if mode == .onlyMe { meaning = "仅为当前账户删除这些本人消息；对方或其他成员仍可保留。" }
        else if session.chatKind == .privateChat { meaning = "为双方删除这些本人消息；对方也可能无法再查看。服务器可能拒绝不具备双向删除资格的消息，拒绝即停止，不降级为仅自己。" }
        else { meaning = "群内为所有成员删除本人消息；不使用管理员权限删除任何他人消息。服务器拒绝即停止，不降级为仅自己。" }
        ChatGPTServices.authorization.diagnostics.record(.groupConfirmationPrompt, total: count,
            chatType: session.chatKind.rawValue, deleteMode: mode.rawValue)
        let alert = PresentationDataUtils.textAlertController(context: context, title: "确认不可撤销地删除本人消息？", text: "\(identityText)\n\n本次候选：\(count) 条。\n\(meaning)\n超级群包括所有话题；仅当前聊天、本次扫描快照中的本人普通云端消息。\n每批重新核实作者、聊天及资格。取消只能阻止后续批次；已发送请求可能生效，无法撤销。", actions: [
            TextAlertAction(type: .genericAction, title: "取消", action: {
                ChatGPTServices.authorization.diagnostics.record(.groupConfirmationCancelled)
            }),
            TextAlertAction(type: .destructiveAction, title: mode == .onlyMe ? "确认仅为我删除" : "确认为双方 / 所有成员删除", action: { [weak self] in
                self?.session.confirm(mode: mode)
            })
        ])
        present(alert, in: .window(.root))
    }
    @objc private func openDiagnostics() {
        context.sharedContext.applicationBindings.presentNativeController(ChatGPTTranslationPresentation.diagnosticsController())
    }
    @objc private func stop() { session.cancel(); dismiss() }
    override func dismiss(completion: (() -> Void)? = nil) {
        session.cancel(); super.dismiss(completion: completion)
    }
    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        session.cancel(); super.dismiss(animated: flag, completion: completion)
    }
    override func viewWillLeaveNavigation() {
        session.cancel(); super.viewWillLeaveNavigation()
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || isMovingFromParent { session.cancel() }
    }
}

extension ChatControllerImpl {
    /// Current-chat header context menu only. This factory never captures a different peer.
    func groupOwnMessageBulkDeletionMenuItem() -> ContextMenuItem? {
        guard let peerId = chatLocation.peerId, peerId != context.account.peerId,
              let peer = presentationInterfaceState.renderedPeer?.chatMainPeer, peer.id == peerId else { return nil }
        let supported: Bool
        if peerId.namespace == Namespaces.Peer.CloudChannel, let channel = peer as? TelegramChannel, case .group = channel.info { supported = channel.participationStatus == .member }
        else if peerId.namespace == Namespaces.Peer.CloudGroup, let group = peer as? TelegramGroup { supported = group.membership == .Member && group.migrationReference == nil && !group.flags.contains(.deactivated) }
        else if let user = peer as? TelegramUser { supported = user.botInfo == nil && peerId.namespace == Namespaces.Peer.CloudUser }
        else { supported = false }
        guard supported else { return nil }
        if case .scheduledMessages = presentationInterfaceState.subject { return nil }
        return .action(ContextMenuActionItem(id: 41, text: "批删当前聊天本人消息…", textColor: .destructive, icon: { _ in nil }, action: { [weak self] _, completion in
            completion(.dismissWithoutContent)
            self?.openGroupOwnMessageBulkDeletion()
        }))
    }
    /// Integration point for current-chat More action id 41. No global-settings entry.
    func openGroupOwnMessageBulkDeletion() {
        guard groupOwnMessageBulkDeletionMenuItem() != nil, let peerId = chatLocation.peerId else { return }
        ChatGPTServices.authorization.diagnostics.record(.groupEntry)
        if case .scheduledMessages = presentationInterfaceState.subject { return }
        chatDisplayNode.dismissInput()
        present(GroupOwnMessageDeletionScreen(context: context, peerId: peerId), in: .window(.root))
    }
    func presentOwnMessageTools(openOriginal: @escaping () -> Void) -> Bool {
        guard groupOwnMessageBulkDeletionMenuItem() != nil else { return false }
        ChatGPTServices.authorization.diagnostics.record(.groupEntryMenu)
        let menu = PresentationDataUtils.textAlertController(context: context, title: "当前聊天操作", text: "消息批删仅限当前聊天中本人发送的普通消息；先扫描，不会立即删除。", actions: [
            TextAlertAction(type: .genericAction, title: "原有聊天资料 / 更多菜单", action: openOriginal),
            TextAlertAction(type: .genericAction, title: "扫描并批删本人消息…", action: { [weak self] in self?.openGroupOwnMessageBulkDeletion() }),
            TextAlertAction(type: .genericAction, title: "取消", action: {})
        ])
        present(menu, in: .window(.root))
        return true
    }

}
