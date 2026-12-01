// Copyright (c) 2026. GPL-2.0-or-later; see repository LICENSE.
import Foundation
import Postbox
import SwiftSignalKit
import MtProtoKit
internal import TelegramApi

public enum OwnMessageDeletionChatKind: Int { case unsupported = 0, supergroup = 1, basicGroup = 2, privateChat = 3 }
public enum OwnMessageDeletionMode: Int { case onlyMe = 0, everyone = 1 }
public enum OwnMessageDeletionDiagnosticEvent { case capability, scanPage, preview, confirmation, revalidate, submit, acknowledged, resumed }

public enum GroupOwnMessageDeletionFailureCode {
    case none, safetyValidation, rateLimit, permission, access, network
}

public enum GroupOwnMessageDeletionState: Equatable {
    case idle
    case scanning(examined: Int, selected: Int)
    case ready(selected: Int, examined: Int)
    case deleting(acknowledged: Int, skipped: Int, total: Int)
    case waiting(seconds: Int)
    case finished(acknowledged: Int, skipped: Int, total: Int)
    case cancelled(acknowledged: Int, possiblyInFlight: Int)
    case failed(reason: String, acknowledged: Int, possiblyInFlight: Int)
}

/// Main-queue owned, immutable account + peer. Retain until terminal state; cancel on UI close.
/// CURRENT chat only: supergroups (all topics), basic groups, ordinary private cloud chats.
/// Never follows migration, broadcasts, secret chats, bots, anonymous/send-as or scheduled messages.
public final class GroupOwnMessageDeletionSession {
    public private(set) var diagnosticFailureCode: GroupOwnMessageDeletionFailureCode = .none
    public private(set) var diagnosticAcknowledgedBatches = 0
    public private(set) var chatKind: OwnMessageDeletionChatKind = .unsupported
    public private(set) var deletionMode: OwnMessageDeletionMode?
    public var diagnosticEvent: ((OwnMessageDeletionDiagnosticEvent) -> Void)?
    public var diagnosticPages: Int { policy.pages }
    public var diagnosticExamined: Int { policy.examined }
    public var diagnosticSelected: Int { selected }
    public var diagnosticSkipped: Int { skipped }
    public var diagnosticExcludedAuthor: Int { policy.excludedAuthor }
    public var diagnosticExcludedIncoming: Int { policy.excludedIncoming }
    public var diagnosticExcludedSpecial: Int { policy.excludedSpecial }
    private var waitTimer: Foundation.Timer?
    private func endWait() {
        if waitTimer != nil { waitTimer?.invalidate(); waitTimer = nil; diagnosticEvent?(.resumed) }
    }
    public let accountPeerId: PeerId
    public let peerId: PeerId
    private let account: Account
    private let promise = ValuePromise<GroupOwnMessageDeletionState>(.idle)
    public var state: Signal<GroupOwnMessageDeletionState, NoError> { return promise.get() }
    private let rpc = MetaDisposable()
    private var phase = 0 // 0 idle, 1 scan, 2 ready, 3 deleting, 4 terminal
    private var policy: GroupOwnMessageDeletionPolicy
    private var inputPeer: Api.InputPeer?
    private var inputChannel: Api.InputChannel?
    private var inputUser: Api.InputUser?
    private var ledgerURL: URL?
    private var writer: FileHandle?
    private var reader: FileHandle?
    private var selected = 0
    private var lastLedgerId = Int64(Int32.max) + 1
    private var progress = GroupOwnDeletionProgress()
    private var acknowledged: Int { progress.acknowledged }
    private var skipped = 0
    private var inFlight: Int { progress.possiblyInFlight }

    init(account: Account, peerId: PeerId) {
        self.account = account; self.accountPeerId = account.peerId; self.peerId = peerId
        self.policy = GroupOwnMessageDeletionPolicy(account: account.peerId.toInt64(), peer: peerId.toInt64())
    }
    deinit { rpc.dispose(); cleanup() }
    private func cleanup() {
        waitTimer?.invalidate(); waitTimer = nil
        try? writer?.close(); writer = nil; try? reader?.close(); reader = nil
        if let url = ledgerURL { try? FileManager.default.removeItem(at: url) }
        ledgerURL = nil
    }
    private func fail(_ reason: String) {
        guard phase != 4 else { return }
        if case .none = diagnosticFailureCode { diagnosticFailureCode = .safetyValidation }
        phase = 4; progress.stop(); rpc.set(nil); cleanup()
        promise.set(.failed(reason: reason, acknowledged: acknowledged, possiblyInFlight: inFlight))
    }
    private func wireFailure(_ text: String, context: String) {
        let reason: String
        if let seconds = GroupOwnMessageDeletionPolicy.floodSeconds(text) {
            diagnosticFailureCode = .rateLimit
            reason = "服务器限流：要求等待 \(seconds) 秒。"
        } else if ["MESSAGE_DELETE_FORBIDDEN", "CHAT_ADMIN_REQUIRED", "USER_BANNED_IN_CHANNEL"].contains(text) {
            diagnosticFailureCode = .permission
            reason = "服务器拒绝删除权限；不会降级为其他删除方式。"
        } else if ["PEER_ID_INVALID", "CHANNEL_PRIVATE", "USER_DEACTIVATED", "AUTH_KEY_UNREGISTERED", "SESSION_REVOKED"].contains(text) {
            diagnosticFailureCode = .access
            reason = "聊天访问或当前账户授权不可用。"
        } else {
            diagnosticFailureCode = .network
            reason = "服务器/网络请求失败，未获得有效确认。"
        }
        fail(context + "\n" + reason)
    }
    private func flood(_ text: String) {
        Queue.mainQueue().async { [weak self] in
            guard let self, self.phase == 1 || self.phase == 3 else { return }
            if let seconds = GroupOwnMessageDeletionPolicy.floodSeconds(text) {
                self.waitTimer?.invalidate()
                let deadline = Date().addingTimeInterval(TimeInterval(seconds))
                self.promise.set(.waiting(seconds: seconds))
                self.waitTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    guard let self, self.phase == 1 || self.phase == 3 else { return }
                    // Zero means the wait elapsed, NOT that a request succeeded.
                    self.promise.set(.waiting(seconds: max(0, Int(ceil(deadline.timeIntervalSinceNow)))))
                }
            }
        }
    }
    public func cancel() {
        precondition(Thread.isMainThread)
        guard phase != 4 else { return }
        phase = 4; progress.stop(); rpc.set(nil); cleanup()
        promise.set(.cancelled(acknowledged: acknowledged, possiblyInFlight: inFlight))
    }
    public func scan() {
        precondition(Thread.isMainThread)
        guard phase == 0 else { return }
        guard [Namespaces.Peer.CloudChannel, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudUser].contains(peerId.namespace),
              accountPeerId.namespace == Namespaces.Peer.CloudUser, peerId != accountPeerId else {
            fail("仅支持当前普通群、超级群或普通用户私聊；秘密聊天、收藏和广播频道不支持。"); return
        }
        phase = 1
        rpc.set((account.postbox.transaction { transaction -> (Peer?, Peer?) in
            (transaction.getPeer(self.peerId), transaction.getPeer(self.accountPeerId))
        } |> deliverOnMainQueue).start(next: { [weak self] peers in
            guard let self, self.phase == 1 else { return }
            guard let own = peers.1 as? TelegramUser, own.botInfo == nil,
                  let target = peers.0, target.id == self.peerId, let input = apiInputPeer(target) else {
                self.fail("无法确认当前账户与当前聊天；未扫描、未删除。"); return
            }
            if self.peerId.namespace == Namespaces.Peer.CloudChannel, let channel = target as? TelegramChannel, case .group = channel.info,
               channel.participationStatus == .member, let channelInput = apiInputChannel(channel) {
                self.chatKind = .supergroup; self.inputChannel = channelInput
            } else if self.peerId.namespace == Namespaces.Peer.CloudGroup, let group = target as? TelegramGroup, group.membership == .Member,
                      group.migrationReference == nil, !group.flags.contains(.deactivated) {
                self.chatKind = .basicGroup
            } else if self.peerId.namespace == Namespaces.Peer.CloudUser, let user = target as? TelegramUser, user.botInfo == nil,
                      user.id != self.accountPeerId,
                      let userInput = apiInputUser(user) {
                self.chatKind = .privateChat; self.inputUser = userInput
            } else { self.fail("当前聊天类型、成员身份或访问凭据不支持；不会迁移或改删其他会话。"); return }
            self.policy = GroupOwnMessageDeletionPolicy(account: self.accountPeerId.toInt64(), peer: self.peerId.toInt64(), channelPeer: self.chatKind == .supergroup)
            self.inputPeer = input
            self.diagnosticEvent?(.capability)
            do {
                let directory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("GroupOwnMessageDeletion", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                var url = directory.appendingPathComponent(UUID().uuidString + ".ids")
                guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600, .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]) else { throw GroupOwnMessageDeletionPolicy.Failure.invalidPage }
                self.ledgerURL = url
                var values = URLResourceValues(); values.isExcludedFromBackup = true
                try url.setResourceValues(values)
                self.writer = try FileHandle(forWritingTo: url)
                // Dispatch avoids replacing a MetaDisposable from a synchronous start callback.
                Queue.mainQueue().async { [weak self] in
                    self?.checkServerChannel { [weak self] in self?.scanPage() }
                }
            } catch { self.fail("无法创建私有、禁止备份的候选 ID 清单；未删除任何消息。") }
        }))
    }
    /// Server membership/type refresh before scan and EACH deletion batch. InputChannel
    /// and InputPeer stay fixed; no migration or linked-discussion expansion is performed.
    private func checkServerChannel(then: @escaping () -> Void) {
        guard phase == 1 || phase == 3 else { return }
        let expectedPhase = phase
        if chatKind == .basicGroup {
            rpc.set((account.network.request(Api.functions.messages.getChats(id: [peerId.id._internalGetInt64Value()]), onFloodWaitError: { [weak self] in self?.flood($0) })
            |> deliverOnMainQueue).start(next: { [weak self] result in
                guard let self, self.phase == expectedPhase else { return }
                self.endWait()
                let chats: [Api.Chat]
                switch result { case let .chats(data): chats = data.chats; case let .chatsSlice(data): chats = data.chats }
                guard chats.count == 1, case let .chat(data) = chats[0],
                      data.id == self.peerId.id._internalGetInt64Value(), data.migratedTo == nil,
                      data.flags & ((1 << 1) | (1 << 2) | (1 << 5)) == 0 else {
                    self.fail("服务器无法确认同一普通群成员资格；不跟随升级迁移。"); return
                }
                Queue.mainQueue().async { [weak self] in guard self?.phase == expectedPhase else { return }; then() }
            }, error: { [weak self] error in self?.wireFailure(error.errorDescription, context: "普通群能力复核失败。") }))
            return
        }
        if chatKind == .privateChat, let inputUser {
            rpc.set((account.network.request(Api.functions.users.getUsers(id: [inputUser]), onFloodWaitError: { [weak self] in self?.flood($0) })
            |> deliverOnMainQueue).start(next: { [weak self] users in
                guard let self, self.phase == expectedPhase else { return }
                self.endWait()
                guard users.count == 1, case let .user(data) = users[0],
                      data.id == self.peerId.id._internalGetInt64Value(),
                      data.flags & ((1 << 13) | (1 << 14)) == 0 else {
                    self.fail("服务器无法确认同一普通用户私聊；机器人或已删除用户不支持。"); return
                }
                Queue.mainQueue().async { [weak self] in guard self?.phase == expectedPhase else { return }; then() }
            }, error: { [weak self] error in self?.wireFailure(error.errorDescription, context: "私聊能力复核失败。") }))
            return
        }
        guard chatKind == .supergroup, let inputChannel else { fail("聊天能力不受支持。"); return }
        rpc.set((account.network.request(Api.functions.channels.getChannels(id: [inputChannel]), onFloodWaitError: { [weak self] in self?.flood($0) })
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, self.phase == expectedPhase else { return }
                self.endWait()
            let chats: [Api.Chat]
            switch result {
            case let .chats(data): chats = data.chats
            case let .chatsSlice(data): chats = data.chats
            }
            guard chats.count == 1, case let .channel(data) = chats[0],
                  data.id == self.peerId.id._internalGetInt64Value(),
                  GroupOwnMessageDeletionPolicy.supportedChannel(flags: data.flags, flags2: data.flags2),
                  data.accessHash != nil else {
                self.fail("服务器无法确认同一超级群成员资格；广播频道、普通群或已离开的群不支持。"); return
            }
            Queue.mainQueue().async { [weak self] in
                guard let self, self.phase == expectedPhase else { return }; then()
            }
        }, error: { [weak self] error in self?.wireFailure(error.errorDescription, context: "超级群访问/成员资格复核失败；后续请求已停止。") }))
    }
    private func records(_ messages: [Api.Message]) throws -> [GroupOwnMessageDeletionPolicy.Record] {
        return try messages.map { api in
            // A server placeholder cannot prove a peer or author. Fail closed rather than
            // treating a malformed/partial page as end-of-history.
            guard let message = StoreMessage(apiMessage: api, accountPeerId: accountPeerId, peerIsForum: false), case let .Id(id) = message.id else {
                throw GroupOwnMessageDeletionPolicy.Failure.invalidPage
            }
            var regular = false
            var rawAuthor: PeerId?
            var outgoing = false
            if case let .message(data) = api {
                // Do NOT use StoreMessage's fromId fallback as authorship proof.
                if let from = data.fromId, case .peerUser = from { rawAuthor = from.peerId }
                outgoing = data.flags & (1 << 1) != 0 && !message.flags.contains(.Incoming)
                // Private TL messages may omit from_id. Only the exact ordinary private
                // recipient + wire out bit + decoded own author can establish this case.
                // Explicit from_id always wins; a conflicting sender is never repaired.
                if self.chatKind == .privateChat, data.fromId == nil, outgoing,
                   data.peerId.peerId == self.peerId, message.authorId == self.accountPeerId {
                    rawAuthor = self.accountPeerId
                }
                regular = GroupOwnMessageDeletionPolicy.ordinaryWireMessage(flags: data.flags,
                    botMediated: data.viaBotId != nil || data.viaBusinessBotId != nil || data.guestchatViaFrom != nil,
                    signed: data.postAuthor != nil,
                    special: data.scheduleRepeatPeriod != nil || data.quickReplyShortcutId != nil)
            }
            // Native supergroup deleteGlobally permits outgoing messages without any admin
            // privilege/time-window branch (ChatInterfaceStateContextMenus.swift). This
            // predicate is STRICTER: explicit own user author + no special sending mode.
            return GroupOwnMessageDeletionPolicy.Record(id: id.id, peer: id.peerId.toInt64(),
                author: rawAuthor == message.authorId ? rawAuthor?.toInt64() : nil,
                cloud: id.namespace == Namespaces.Message.Cloud,
                channelPeer: id.peerId.namespace == Namespaces.Peer.CloudChannel,
                userAuthor: rawAuthor?.namespace == Namespaces.Peer.CloudUser,
                outgoing: outgoing, regular: regular)
        }
    }
    private func unpack(_ result: Api.messages.Messages) throws -> [Api.Message] {
        switch result {
        case let .messages(data): return data.messages
        case let .messagesSlice(data):
            guard data.flags & (1 << 1) == 0 else { throw GroupOwnMessageDeletionPolicy.Failure.invalidPage }
            return data.messages
        case let .channelMessages(data):
            guard data.flags & (1 << 1) == 0 else { throw GroupOwnMessageDeletionPolicy.Failure.invalidPage }
            return data.messages
        case .messagesNotModified: throw GroupOwnMessageDeletionPolicy.Failure.invalidPage
        }
    }
    private func scanPage() {
        guard phase == 1, let inputPeer else { return }
        guard policy.pages < policy.pageLimit else { fail("搜索达到安全页数上限，无法证明本聊天本人消息搜索完整；当前版本不允许继续确认，也不会只删除已扫描部分。"); return }
        promise.set(.scanning(examined: policy.examined, selected: selected))
        guard phase == 1 else { return }
        rpc.set((account.network.request(Api.functions.messages.search(flags: 1 << 0, peer: inputPeer, q: "", fromId: .inputPeerSelf, savedPeerId: nil, savedReaction: nil, topMsgId: nil, filter: .inputMessagesFilterEmpty, minDate: 0, maxDate: 0, offsetId: policy.offset, addOffset: 0, limit: 100, maxId: 0, minId: 0, hash: 0), onFloodWaitError: { [weak self] in self?.flood($0) })
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, self.phase == 1 else { return }
            self.endWait()
            do {
                let ids = try self.policy.consume(self.records(self.unpack(result)))
                var data = Data()
                for id in ids { var value = id.littleEndian; withUnsafeBytes(of: &value) { data.append(contentsOf: $0) } }
                guard let writer = self.writer else { throw GroupOwnMessageDeletionPolicy.Failure.invalidPage }
                // FileHandle's throwing API prevents disk-full from silently truncating the plan.
                try writer.write(contentsOf: data)
                self.selected += ids.count
                // UI progresses every page; the 160-event log samples only 1/10 pages.
                self.promise.set(.scanning(examined: self.policy.examined, selected: self.selected))
                if self.policy.pages == 1 || self.policy.pages % 10 == 0 || self.policy.complete { self.diagnosticEvent?(.scanPage) }
                if self.policy.complete {
                    try writer.synchronize(); try writer.close(); self.writer = nil
                    self.phase = 2
                    self.diagnosticEvent?(.preview)
                    self.promise.set(.ready(selected: self.selected, examined: self.policy.examined))
                } else {
                    // Bound request bursts even for large own-message catalogs.
                    Queue.mainQueue().after(0.35) { [weak self] in self?.scanPage() }
                }
            } catch { self.fail("扫描中出现占位消息(messageEmpty)、不完整分页、顺序异常或清单 IO 错误，无法证明历史扫描完整；未发送删除请求。") }
        }, error: { [weak self] error in self?.wireFailure(error.errorDescription, context: "服务器本人消息搜索失败；未发送删除请求，不回退全聊天遍历。") }))
    }
    /// Explicit irreversible confirmation; private/basic mode is chosen by the user, never inferred.
    public func confirm(mode: OwnMessageDeletionMode) {
        precondition(Thread.isMainThread)
        guard phase == 2, policy.complete, let url = ledgerURL,
              chatKind != .unsupported, chatKind != .supergroup || mode == .everyone else { return }
        deletionMode = mode
        diagnosticEvent?(.confirmation)
        do { reader = try FileHandle(forReadingFrom: url) } catch { fail("候选清单不可读；未删除。"); return }
        phase = 3
        nextBatch()
    }
    private func nextBatch() {
        guard phase == 3 else { return }
        promise.set(.deleting(acknowledged: acknowledged, skipped: skipped, total: selected))
        guard phase == 3 else { return }
        do {
            guard let reader else { throw GroupOwnMessageDeletionPolicy.Failure.invalidPage }
            let data = try reader.read(upToCount: 400) ?? Data()
            guard data.count % 4 == 0 else { throw GroupOwnMessageDeletionPolicy.Failure.invalidPage }
            if data.isEmpty {
                guard acknowledged + skipped == selected else { throw GroupOwnMessageDeletionPolicy.Failure.invalidPage }
                phase = 4; progress.stop(); rpc.set(nil); cleanup()
                promise.set(.finished(acknowledged: acknowledged, skipped: skipped, total: selected)); return
            }
            let bytes = [UInt8](data)
            let ids: [Int32] = stride(from: 0, to: bytes.count, by: 4).map { i in
                Int32(bitPattern: UInt32(bytes[i]) | (UInt32(bytes[i + 1]) << 8) | (UInt32(bytes[i + 2]) << 16) | (UInt32(bytes[i + 3]) << 24))
            }
            guard acknowledged + skipped + ids.count <= selected else { throw GroupOwnMessageDeletionPolicy.Failure.invalidPage }
            for id in ids {
                guard id > 0, Int64(id) < lastLedgerId else { throw GroupOwnMessageDeletionPolicy.Failure.invalidPage }
                lastLedgerId = Int64(id)
            }
            checkServerChannel { [weak self] in self?.revalidate(ids) }
        } catch { fail("读取候选清单失败；后续批次已停止。") }
    }
    private func revalidate(_ ids: [Int32]) {
        // Every batch is fetched again from this same account. Never trust Postbox
        // presence, queue completion, server search's author filter, or outgoing alone.
        guard phase == 3 else { return }
        diagnosticEvent?(.revalidate)
        let request: Signal<Api.messages.Messages, MTRpcError>
        let inputIds = ids.map { Api.InputMessage.inputMessageID(.init(id: $0)) }
        if chatKind == .supergroup, let inputChannel {
            request = account.network.request(Api.functions.channels.getMessages(channel: inputChannel, id: inputIds), onFloodWaitError: { [weak self] in self?.flood($0) })
        } else if chatKind == .basicGroup || chatKind == .privateChat {
            request = account.network.request(Api.functions.messages.getMessages(id: inputIds), onFloodWaitError: { [weak self] in self?.flood($0) })
        } else { fail("删除前聊天类型异常。"); return }
        rpc.set((request
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, self.phase == 3 else { return }
            self.endWait()
            do {
                let response = try self.unpack(result)
                var seen = Set<Int32>()
                let requested = Set(ids)
                for item in response {
                    let id: Int32
                    switch item {
                    case let .message(data): id = data.id
                    case let .messageService(data): id = data.id
                    case let .messageEmpty(data):
                        id = data.id
                        if let peer = data.peerId, peer.peerId != self.peerId { throw GroupOwnMessageDeletionPolicy.Failure.invalidPage }
                    }
                    guard requested.contains(id), seen.insert(id).inserted else { throw GroupOwnMessageDeletionPolicy.Failure.invalidPage }
                }
                // Only revalidation treats requested messageEmpty as absent; history
                // scanning never accepts a placeholder as completeness evidence.
                let api = response.filter { if case .messageEmpty = $0 { return false }; return true }
                let allowed = try self.policy.revalidated(self.records(api), requested: ids)
                self.skipped += ids.count - allowed.count
                Queue.mainQueue().async { [weak self] in
                    guard let self, self.phase == 3 else { return }
                    if allowed.isEmpty { self.nextBatch() } else { self.deleteBatch(allowed) }
                }
            } catch { self.fail("逐条本人身份/当前聊天删除资格复核失败；后续批次已停止。") }
        }, error: { [weak self] error in self?.wireFailure(error.errorDescription, context: "服务器身份复核失败；后续批次已停止。") }))
    }
    private func deleteBatch(_ ids: [Int32]) {
        guard phase == 3, !ids.isEmpty, ids.count <= 100, let deletionMode else { return }
        let request: Signal<Api.messages.AffectedMessages, MTRpcError>
        if chatKind == .supergroup, let inputChannel, deletionMode == .everyone {
            request = account.network.request(Api.functions.channels.deleteMessages(channel: inputChannel, id: ids), automaticFloodWait: false, failOnServerErrors: true)
        } else if chatKind == .basicGroup || chatKind == .privateChat {
            let flags: Int32 = deletionMode == .everyone ? (1 << 0) : 0
            request = account.network.request(Api.functions.messages.deleteMessages(flags: flags, id: ids), automaticFloodWait: false, failOnServerErrors: true)
        } else { fail("删除方式与聊天类型不匹配。"); return }
        do { try progress.begin(ids) } catch { fail("删除批次状态异常；已停止。"); return }
        diagnosticEvent?(.submit)
        rpc.set((request
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self, self.phase == 3 else { return }
            switch result {
            case let .affectedMessages(data):
                if self.chatKind == .supergroup {
                    self.account.stateManager.addUpdateGroups([.updateChannelPts(channelId: self.peerId.id._internalGetInt64Value(), pts: data.pts, ptsCount: data.ptsCount)])
                } else {
                    self.account.stateManager.addUpdateGroups([.updatePts(pts: data.pts, ptsCount: data.ptsCount)])
                }
            }
            // AffectedMessages has no per-ID count. This is acknowledged submitted IDs,
            // NOT a claim that exactly N previously-existing messages were removed.
            do { try self.progress.acknowledge() } catch { self.fail("删除 ACK 状态异常；已停止。"); return }
            self.diagnosticAcknowledgedBatches += 1
            self.diagnosticEvent?(.acknowledged)
            let messageIds = ids.map { MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: $0) }
            self.rpc.set((self.account.postbox.transaction { transaction -> Void in
                _internal_deleteMessages(transaction: transaction, mediaBox: self.account.postbox.mediaBox, ids: messageIds)
            } |> deliverOnMainQueue).start(completed: { [weak self] in
                Queue.mainQueue().async { [weak self] in self?.nextBatch() }
            }))
        }, error: { [weak self] error in self?.wireFailure(error.errorDescription, context: "删除 RPC 未获确认；停止后续批次。当前批次可能已到达服务器，请勿视为已撤销。") }))
    }
}

extension TelegramEngine.Messages {
    /// No UI imports in TelegramCore. Caller must hold the returned session.
    public func groupOwnMessageDeletionSession(peerId: PeerId) -> GroupOwnMessageDeletionSession {
        return GroupOwnMessageDeletionSession(account: self.account, peerId: peerId)
    }
}
