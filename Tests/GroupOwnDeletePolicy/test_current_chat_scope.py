"""Structural gates only; macOS XCTest and full Telegram typecheck remain mandatory."""
from pathlib import Path
import unittest
R=Path(__file__).resolve().parents[2]
W=(R/'submodules/TelegramCore/Sources/TelegramEngine/Messages/GroupOwnMessageDeletion.swift').read_text()
U=(R/'submodules/TelegramUI/Sources/GroupOwnMessageDeletionScreen.swift').read_text()
C=(R/'submodules/TelegramUI/Sources/ChatController.swift').read_text()
D=(R/'PersonalChatGPTTranslation/Sources/ChatGPTTranslation/Diagnostics.swift').read_text()
class CurrentChatScopeTests(unittest.TestCase):
    def test_distinct_server_capabilities_and_rpc_namespaces(self):
        for fact in ['messages.getChats(id:', 'users.getUsers(id:', 'channels.getChannels(id:', 'data.migratedTo == nil', 'data.flags & ((1 << 13) | (1 << 14)) == 0', 'messages.getMessages(id:', 'channels.getMessages(channel:', 'messages.deleteMessages(flags:', 'channels.deleteMessages(channel:']:
            self.assertIn(fact,W)
        self.assertIn('chatKind != .supergroup || mode == .everyone',W)
        self.assertIn('deletionMode == .everyone ? (1 << 0) : 0',W)
    def test_private_omitted_author_is_tightly_bound_not_generic_outgoing(self):
        for fact in ['self.chatKind == .privateChat, data.fromId == nil, outgoing', 'data.peerId.peerId == self.peerId, message.authorId == self.accountPeerId', 'rawAuthor == message.authorId', 'channelPeer: self.chatKind == .supergroup']:
            self.assertIn(fact,W)
    def test_actual_click_entries_and_two_stage_explicit_mode(self):
        self.assertNotIn('presentOwnMessageTools', C + U)
        menu = (R/'submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift').read_text()
        self.assertIn('批量删除本聊天中我发的消息…', menu)
        self.assertIn('message.author?.id == context.account.peerId', menu)
        self.assertIn('message.id.peerId == peerId', menu)
        self.assertIn('source: .messageDeleteMenu', menu)
        self.assertEqual(menu.count('interfaceInteraction.deleteMessages(selectAll ? messages : [message], controller, f)'), 2)
        for fact in ['choose(.onlyMe', 'choose(.everyone', 'session.confirm(mode: mode)', 'color: .destructive', 'groupConfirmationCancelled', 'UIApplication.didEnterBackgroundNotification']:
            self.assertIn(fact,U)
        self.assertIn('if session.chatKind != .supergroup',U)
    def test_all_stages_finite_and_unknown_batch_not_replayed(self):
        for event in ['groupEntryMenu','groupEntry','groupCapability','groupScanPage','groupPreview','groupConfirmationPrompt','groupConfirmation','groupRevalidate','groupSubmit','groupAcknowledged','groupFinished','groupCancelled']:
            self.assertIn(event,D)
        self.assertEqual(W.count('automaticFloodWait: false, failOnServerErrors: true'),2)
        self.assertIn('possiblyInFlight: inFlight',W)
        self.assertIn('Earlier events overwritten:',D)
        self.assertIn('excluded=',D)
if __name__=='__main__': unittest.main(verbosity=2)
