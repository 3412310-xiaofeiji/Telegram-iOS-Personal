// Copyright (c) 2026. GPL-2.0-or-later; see repository LICENSE.
import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import PresentationDataUtils
import TelegramPresentationData
import AccountContext
import AlertUI
import ContextUI
import ChatGPTTranslation

/// Retained by the current chat, not a full-screen scanning page. No deletion before
/// complete search -> count preview -> one explicit, mode-specific destructive sheet.
final class GroupOwnMessageDeletionFlow {
    private weak var owner: ChatControllerImpl?
    private let context: AccountContext
    private let session: GroupOwnMessageDeletionSession
    private let subscription = MetaDisposable()
    private var progress: UIAlertController?
    private var confirmation: ActionSheetController?
    private var backgroundObserver: NSObjectProtocol?
    private var waitingLogged = false
    private var terminal = false
    private var scanStarted = false

    init(owner: ChatControllerImpl, context: AccountContext, peerId: EnginePeer.Id) {
        self.owner = owner; self.context = context
        session = context.engine.messages.groupOwnMessageDeletionSession(peerId: peerId)
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.cancel() }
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
            case .resumed: stage = .groupResumed; self.waitingLogged = false
            }
            self.record(stage)
        }
    }
    deinit { subscription.dispose(); if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) } }
    func start() {
        showProgress("正在查找我发的消息…")
        subscription.set((session.state |> deliverOnMainQueue).start(next: { [weak self] in self?.render($0) }))
        session.scan()
    }
    func cancel() { guard !terminal else { return }; session.cancel() }
    private func record(_ event: SIWCDiagnosticEvent, processed: Int? = nil, pending: Int? = nil) {
        ChatGPTServices.authorization.diagnostics.record(event,
            processed: processed ?? session.diagnosticExamined, total: session.diagnosticSelected,
            skipped: session.diagnosticSkipped, pending: pending, batches: session.diagnosticAcknowledgedBatches,
            pages: session.diagnosticPages, chatType: session.chatKind.rawValue, deleteMode: session.deletionMode?.rawValue,
            excluded: max(0, session.diagnosticExamined - session.diagnosticSelected),
            examined: session.diagnosticExamined, excludedAuthor: session.diagnosticExcludedAuthor,
            excludedIncoming: session.diagnosticExcludedIncoming, excludedSpecial: session.diagnosticExcludedSpecial)
    }
    private func showProgress(_ text: String) {
        guard !terminal else { return }
        if let progress { progress.message = text; return }
        let alert = UIAlertController(title: "批量删除本人消息", message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel, handler: { [weak self] _ in self?.cancel() }))
        progress = alert
        owner?.present(alert, animated: true)
    }
    private func dismissProgress(then: @escaping () -> Void) {
        guard let alert = progress else { then(); return }
        progress = nil
        alert.dismiss(animated: false, completion: then)
    }
    private func render(_ state: GroupOwnMessageDeletionState) {
        guard !terminal else { return }
        switch state {
        case .idle: break
        case let .scanning(examined, selected):
            if !scanStarted { scanStarted = true; record(.groupScan) }
            showProgress("已查找 \(examined) 条 · 可删除 \(selected) 条\n尚未删除")
        case let .waiting(seconds):
            if !waitingLogged { waitingLogged = true; record(.groupWaiting, pending: seconds) }
            let text = seconds > 0 ? "Telegram 限流，\(seconds) 秒后继续" : "等待已结束，正在恢复请求…"
            showProgress("\(text)\n已查找 \(session.diagnosticExamined) 条 · 候选 \(session.diagnosticSelected) 条")
        case let .ready(selected, _):
            record(.groupReady)
            dismissProgress { [weak self] in
                guard let self, !self.terminal else { return }
                if selected == 0 { self.finish("没有找到可删除的本人普通消息。") }
                else { self.presentConfirmation(count: selected) }
            }
        case let .deleting(acknowledged, skipped, total):
            record(.groupBatch, processed: acknowledged)
            showProgress("服务器已确认 \(acknowledged) / \(total) 个 ID\n复核跳过 \(skipped) 条；取消可停止后续批次")
        case let .finished(acknowledged, skipped, total):
            record(.groupFinished, processed: acknowledged)
            finish("候选 \(total) 条，服务器确认请求涉及 \(acknowledged) 个 ID，复核跳过 \(skipped) 条。服务器不提供实际新删除条数。")
        case let .cancelled(acknowledged, pending):
            record(.groupCancelled, processed: acknowledged, pending: pending)
            finish(acknowledged == 0 && pending == 0 ? "已取消，未发送删除请求。" : "已停止。已确认 \(acknowledged) 个 ID；最多 \(pending) 个在途 ID 结果未知，不能撤销。")
        case let .failed(_, acknowledged, pending):
            let event: SIWCDiagnosticEvent
            switch session.diagnosticFailureCode {
            case .none, .safetyValidation: event = .groupFailureSafety
            case .rateLimit: event = .groupFailureRateLimit
            case .permission: event = .groupFailurePermission
            case .access: event = .groupFailureAccess
            case .network: event = .groupFailureNetwork
            }
            record(event, processed: acknowledged, pending: pending)
            finish("操作已停止。已查找 \(session.diagnosticExamined) 条，候选 \(session.diagnosticSelected) 条；已确认 \(acknowledged) 个 ID，最多 \(pending) 个在途 ID 结果未知。", failed: true)
        }
    }
    private func presentConfirmation(count: Int) {
        guard let owner, owner.chatLocation.peerId == session.peerId else { cancel(); return }
        record(.groupConfirmationPrompt)
        let sheet = ActionSheetController(presentationData: context.sharedContext.currentPresentationData.with { $0 })
        confirmation = sheet
        var items: [ActionSheetItem] = [ActionSheetTextItem(title: "删除本聊天中我发的 \(count) 条普通消息？\n超级群包含所有话题，不含匿名或频道身份消息。删除不可撤销。")]
        if session.chatKind != .supergroup {
            items.append(ActionSheetButtonItem(title: "仅为我删除", color: .destructive, action: { [weak self, weak sheet] in
                self?.choose(.onlyMe, sheet: sheet)
            }))
        }
        let title = session.chatKind == .privateChat ? "为双方删除" : "为所有成员删除"
        items.append(ActionSheetButtonItem(title: title, color: .destructive, action: { [weak self, weak sheet] in
            self?.choose(.everyone, sheet: sheet)
        }))
        sheet.setItemGroups([ActionSheetItemGroup(items: items), ActionSheetItemGroup(items: [
            ActionSheetButtonItem(title: "取消", color: .accent, font: .bold, action: { [weak self, weak sheet] in
                self?.confirmation = nil
                ChatGPTServices.authorization.diagnostics.record(.groupConfirmationCancelled)
                sheet?.dismissed = { [weak self] _ in Queue.mainQueue().async { [weak self] in self?.cancel() } }
                sheet?.dismissAnimated()
            })
        ])])
        // A swipe/outside dismissal is cancellation, never consent.
        sheet.dismissed = { [weak self] _ in
            guard let self, self.confirmation != nil else { return }
            self.confirmation = nil; Queue.mainQueue().async { [weak self] in self?.cancel() }
        }
        owner.present(sheet, in: .window(.root))
    }
    private func choose(_ mode: OwnMessageDeletionMode, sheet: ActionSheetController?) {
        guard let sheet else { cancel(); return }
        confirmation = nil
        sheet.dismissed = { [weak self] _ in
            Queue.mainQueue().async { [weak self] in self?.confirm(mode: mode) }
        }
        sheet.dismissAnimated()
    }
    private func confirm(mode: OwnMessageDeletionMode) {
        guard !terminal, let owner, owner.chatLocation.peerId == session.peerId else { cancel(); return }
        session.confirm(mode: mode)
    }
    private func finish(_ message: String, failed: Bool = false) {
        guard !terminal else { return }; terminal = true
        confirmation?.dismissAnimated(); confirmation = nil
        dismissProgress { [weak self] in
            guard let self, let owner = self.owner else { return }
            guard UIApplication.shared.applicationState == .active else { owner.ownMessageDeletionFlow = nil; return }
            let context = self.context
            var actions = [TextAlertAction(type: .defaultAction, title: "好", action: {})]
            if failed {
                actions.append(TextAlertAction(type: .genericAction, title: "查看诊断", action: {
                    Task { @MainActor in context.sharedContext.applicationBindings.presentNativeController(ChatGPTTranslationPresentation.diagnosticsController()) }
                }))
            }
            owner.present(PresentationDataUtils.textAlertController(context: self.context, title: failed ? "未完成" : "本人消息批删", text: message, actions: actions), in: .window(.root))
            owner.ownMessageDeletionFlow = nil
        }
    }
}

extension ChatControllerImpl {
    func supportsOwnMessageBulkDeletion(peerId: EnginePeer.Id) -> Bool {
        guard chatLocation.peerId == peerId, peerId != context.account.peerId,
              let peer = presentationInterfaceState.renderedPeer?.chatMainPeer, peer.id == peerId else { return false }
        if case .scheduledMessages = presentationInterfaceState.subject { return false }
        if peerId.namespace == Namespaces.Peer.CloudChannel, let channel = peer as? TelegramChannel, case .group = channel.info { return channel.participationStatus == .member }
        if peerId.namespace == Namespaces.Peer.CloudGroup, let group = peer as? TelegramGroup { return group.membership == .Member && group.migrationReference == nil && !group.flags.contains(.deactivated) }
        if peerId.namespace == Namespaces.Peer.CloudUser, let user = peer as? TelegramUser { return user.botInfo == nil }
        return false
    }
    func openOwnMessageBulkDeletion(peerId: EnginePeer.Id, source: SIWCDeletionEntrySource) {
        guard ownMessageDeletionFlow == nil, supportsOwnMessageBulkDeletion(peerId: peerId) else { return }
        ChatGPTServices.authorization.diagnostics.record(.groupEntry, entrySource: source)
        chatDisplayNode.dismissInput()
        let flow = GroupOwnMessageDeletionFlow(owner: self, context: context, peerId: peerId)
        ownMessageDeletionFlow = flow
        flow.start()
    }
}
