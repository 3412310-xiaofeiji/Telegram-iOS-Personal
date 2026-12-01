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
    private let close = UIButton(type: .system)
    private let subscription = MetaDisposable()
    private let identitySubscription = MetaDisposable()
    private var identityText = ""
    private var readyCount: Int?

    init(context: AccountContext, peerId: EnginePeer.Id) {
        self.context = context
        self.session = context.engine.messages.groupOwnMessageDeletionSession(peerId: peerId)
        super.init(navigationBarPresentationData: nil)
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { subscription.dispose(); identitySubscription.dispose() }

    override func loadDisplayNode() {
        displayNode = ASDisplayNode()
        displayNode.backgroundColor = .systemBackground
        displayNodeDidLoad()
        let header = UILabel(); header.text = "仅批删当前超级群的本人普通消息\n普通群、广播频道、私聊暂不支持\n覆盖全群所有话题（thread=nil），不是仅当前话题\n群内删除可能对所有成员生效，无法撤销"; header.font = .boldSystemFont(ofSize: 20); header.numberOfLines = 0
        identity.numberOfLines = 0; status.numberOfLines = 0
        identity.font = .systemFont(ofSize: 15); status.font = .systemFont(ofSize: 16)
        everyone.setTitle("群内删除本人消息…", for: .normal)
        close.setTitle("停止并关闭", for: .normal)
        everyone.addTarget(self, action: #selector(confirmEveryone), for: .touchUpInside)
        close.addTarget(self, action: #selector(stop), for: .touchUpInside)
        let diagnostics = UIButton(type: .system)
        diagnostics.setTitle("查看 / 复制 / 导出安全诊断", for: .normal)
        diagnostics.addTarget(self, action: #selector(openDiagnostics), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [header, identity, status, everyone, diagnostics])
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
        everyone.isHidden = true
        status.text = "正在确认账户与当前超级群…"
        subscription.set((session.state |> deliverOnMainQueue).start(next: { [weak self] in self?.render($0) }))
        let ownId = session.accountPeerId; let peerId = session.peerId
        identitySubscription.set((context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Peer(id: ownId),
            TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
        ) |> deliverOnMainQueue).start(next: { [weak self] own, target in
            guard let self else { return }
            guard let own, let target else { self.status.text = "无法确认账户或超级群；未扫描、未删除。"; return }
            let names = (own.compactDisplayTitle, target.compactDisplayTitle)
            self.identityText = "账户：\(names.0)\n超级群：\(names.1)"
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
        case let .deleting(acknowledged, skipped, total): log.record(.groupBatch, processed: acknowledged, total: total, skipped: skipped, batches: session.diagnosticAcknowledgedBatches)
        case let .waiting(seconds): log.record(.groupWaiting, pending: seconds)
        case let .finished(acknowledged, skipped, total): log.record(.groupFinished, processed: acknowledged, total: total, skipped: skipped, batches: session.diagnosticAcknowledgedBatches)
        case let .cancelled(acknowledged, possiblyInFlight): log.record(.groupCancelled, processed: acknowledged, pending: possiblyInFlight, batches: session.diagnosticAcknowledgedBatches)
        case let .failed(_, acknowledged, possiblyInFlight):
            let event: SIWCDiagnosticEvent
            switch session.diagnosticFailureCode {
            case .none, .safetyValidation: event = .groupFailureSafety
            case .rateLimit: event = .groupFailureRateLimit
            case .permission: event = .groupFailurePermission
            case .access: event = .groupFailureAccess
            case .network: event = .groupFailureNetwork
            }
            log.record(event, processed: acknowledged, pending: possiblyInFlight, batches: session.diagnosticAcknowledgedBatches)
        }
        everyone.isHidden = true; readyCount = nil
        switch state {
        case .idle: break
        case let .scanning(examined, selected):
            status.text = "扫描中：已检查 \(examined) 条，找到本人普通消息 \(selected) 条。尚未删除。"
        case let .ready(selected, examined):
            readyCount = selected
            everyone.isHidden = selected == 0
            status.text = "扫描已到达当前账户可访问的服务器历史末尾：检查 \(examined) 条，候选 \(selected) 条。仅限本次扫描的普通云端消息；服务消息、定时消息、机器人代发、匿名或以频道身份发送及首屏快照之后新增的消息不在范围内。覆盖本群所有话题，不扫描迁移前旧群或其他群；仍需确认。"
        case let .deleting(acknowledged, skipped, total):
            status.text = "候选 \(total) 条；服务器已确认涉及 \(acknowledged) 个消息 ID 的删除请求；复核跳过 \(skipped) 条。取消只能阻止后续批次。"
        case let .waiting(seconds):
            status.text = "Telegram 要求等待 \(seconds) 秒（服务器返回的等待时长，非倒计时）。网络层自动等待后继续；可停止后续批次。"
        case let .finished(acknowledged, skipped, total):
            status.text = "处理结束：候选 \(total)；服务器确认的请求涉及 \(acknowledged) 个 ID；复核跳过 \(skipped)。这不是实际新删除条数：服务器不返回逐条删除计数。无撤销功能。"
        case let .cancelled(acknowledged, possiblyInFlight):
            status.text = "已停止后续批次。此前已确认 \(acknowledged) 个 ID；当前最多 \(possiblyInFlight) 个 ID 的请求可能已发出，无法撤销。"
        case let .failed(reason, acknowledged, possiblyInFlight):
            status.text = "\(reason)\n此前已确认 \(acknowledged) 个 ID；当前最多 \(possiblyInFlight) 个 ID 结果未知。未自动重试失败批次。"
        }
    }
    @objc private func confirmEveryone() {
        guard let count = readyCount, count > 0 else { return }
        let alert = PresentationDataUtils.textAlertController(context: context, title: "确认群内删除本人消息？", text: "\(identityText)\n\n全群所有话题，不仅当前话题。本次扫描候选：\(count) 条。\n群内删除可能对所有成员生效，不可撤销；没有‘仅为我’模式。\n\n严格只删作者为当前账户本人的普通消息；不使用管理权限删他人，不清空群历史。每批重新验证本人作者与群资格，服务器拒绝即停止。取消只能停止未来批次，已发送请求可能生效。", actions: [
            TextAlertAction(type: .genericAction, title: "取消", action: {}),
            TextAlertAction(type: .destructiveAction, title: "确认不可撤销的群内删除", action: { [weak self] in
                self?.session.confirm()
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
        guard let peerId = chatLocation.peerId,
              peerId.namespace == Namespaces.Peer.CloudChannel,
              let channel = presentationInterfaceState.renderedPeer?.chatMainPeer as? TelegramChannel,
              channel.id == peerId, case .group = channel.info,
              channel.participationStatus == .member else { return nil }
        if case .scheduledMessages = presentationInterfaceState.subject { return nil }
        return .action(ContextMenuActionItem(id: 41, text: "批删本超级群本人消息（全话题）…", textColor: .destructive, icon: { _ in nil }, action: { [weak self] _, completion in
            completion(.dismissWithoutContent)
            self?.openGroupOwnMessageBulkDeletion()
        }))
    }
    /// Integration point for current-chat More action id 41. No global-settings entry.
    func openGroupOwnMessageBulkDeletion() {
        guard let peerId = chatLocation.peerId, peerId.namespace == Namespaces.Peer.CloudChannel,
              let channel = presentationInterfaceState.renderedPeer?.chatMainPeer as? TelegramChannel,
              channel.id == peerId, case .group = channel.info,
              channel.participationStatus == .member else { return }
        if case .scheduledMessages = presentationInterfaceState.subject { return }
        chatDisplayNode.dismissInput()
        present(GroupOwnMessageDeletionScreen(context: context, peerId: peerId), in: .window(.root))
    }
}
