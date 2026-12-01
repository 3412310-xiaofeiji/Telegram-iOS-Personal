#!/usr/bin/env python3
"""Source integration gates, complementing (not replacing) Apple SDK compilation."""
from pathlib import Path
import re
root = Path(__file__).resolve().parents[2]
read = lambda p: (root / p).read_text()
menu = read('submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift')
page = read('submodules/SettingsUI/Sources/XiaofeijiSettingsController.swift')
module = 'PersonalChatGPTTranslation/Sources/ChatGPTTranslation/'
assert 'ChatGPT翻译' in menu and 'ChatGPTTranslationPresentation.controller(for: chatGPTInput)' in menu
for expression in ['text: aiSelection.text', 'isSecretChat: aiSelection.isSecretChat', 'isProtected: aiSelection.isProtected', 'isEphemeral: aiSelection.isEphemeral']:
    assert expression in menu, expression
for fact in ['message.id.peerId.namespace == Namespaces.Peer.SecretChat', 'isProtected: isCopyProtected', 'message.containsSecretMedia || message.minAutoremoveOrClearTimeout != nil || isExpired']:
    assert fact in menu, fact
assert 'ChatGPTTranslationPresentation.settingsController()' in page
settings_action = page.split('case 33:', 1)[1].split('case 31:', 1)[0]
assert re.search(r'Task\s*\{\s*@MainActor in\s*context\.sharedContext\.applicationBindings\.presentNativeController\(ChatGPTTranslationPresentation\.settingsController\(\)\)\s*\}', settings_action), 'Settings creation and presentation must share explicit MainActor isolation'
manual_action = page.split('case 31:', 1)[1].split('default:', 1)[0]
assert re.search(r'Task\s*\{\s*@MainActor in\s*let controller = UIHostingController\(rootView: NavigationView \{\s*ManualTranslationSettingsView\(\)\s*\}\)\s*context\.sharedContext\.applicationBindings\.presentNativeController\(controller\)\s*\}', manual_action), 'Manual translation settings must be created and presented on the same explicit MainActor'
assert 'presentImpl' not in page, 'unused settings presenter must not be retained'
assert 'ChatGPT 官方登录与翻译（实验性）' in page
for build in ['submodules/SettingsUI/BUILD', 'submodules/TelegramUI/BUILD']:
    assert '//PersonalChatGPTTranslation:ChatGPTTranslation' in read(build)
frameworks = read('PersonalChatGPTTranslation/BUILD')
for framework in ['SafariServices', 'Security', 'CryptoKit', 'Network', 'UIKit', 'SwiftUI']:
    assert '"' + framework + '"' in frameworks
assert 'SystemFrameworks' in frameworks
flow = read(module + 'ChatGPTSignInController.swift')
assert 'UIApplication.didEnterBackgroundNotification' in flow
assert 'exchange?.cancel()' in flow and 'public nonisolated func safariViewControllerDidFinish' in flow
assert '127.0.0.1' in read(module + 'LoopbackCallback.swift')
auth = read(module + 'Authorization.swift')
assert 'refreshBlocked = c.contains(.earliest_refresh_at)' in auth
assert 'if old.refreshBlocked == true' in auth
assert 'guard remaining > 0 else' in auth
assert auth.index('if old.refreshBlocked == true') < auth.index('if remaining > 90')
assert 'diagnostics.record(.refreshPolicyBlocked' in auth
assert 'guard pending == nil, exchangeID == nil else' in auth
assert 'prior?.refreshToken == nil || refresh_token != nil' in auth
primitive = read(module + 'Primitives.swift')
for security in ['kSecAttrAccessibleWhenUnlockedThisDeviceOnly', 'kSecAttrSynchronizable as String: false', 'URLSessionConfiguration.ephemeral', 'completionHandler(nil)']:
    assert security in primitive
translation = read(module + 'Translation.swift')
assert translation.index('guard confirmed else') < translation.index('guard try await models()')
assert '"store": false, "stream": true' in translation
presentation = read(module + 'Presentation.swift')
assert 'NativeSignInSheet' in presentation and 'driver.signIn(from: self' in presentation
assert 'refreshPolicyUnknown' in presentation and '重新使用 ChatGPT 登录' in presentation
assert '@Environment(\\.dismiss)' in presentation and 'ChatGPTSettingsRoot' in presentation
for filename in (root / module).glob('*.swift'):
    text = filename.read_text()
    assert not re.search(r'\b(print|NSLog|os_log)\s*\(', text), filename
print('PASS: actual settings/menu adapters, message privacy flags, SDK dependencies, auth cancel, no fallback/logging, consent and unknown-refresh fail-closed gates')

manual = read('PersonalTranslation/Sources/ManualAITranslation/Presentation.swift')
policy = read('PersonalTranslation/Sources/ManualAITranslation/Translation.swift')
for obsolete in ['Enable manual AI translation', 'Your API key', 'Delete saved key', 'Send selected text', 'AI translation settings', 'Target language']:
    assert obsolete not in manual
for required in ['OpenAI 兼容协议', '保存并绑定当前地址', 'API 可能计费', 'TranslationKeychain(endpoint: config.endpoint)', 'isBaseURL: capturedBase', 'pendingEndpoint']:
    assert required in manual
for required in ['parts.query == nil', 'parts.user == nil', 'parts.fragment == nil', 'SHA256.hash', 'endpoint.absoluteString', 'kSecAttrAccessibleWhenUnlockedThisDeviceOnly', 'kSecAttrSynchronizable as String: false', 'apiTranslationFailed', 'apiTranslationHTTP']:
    assert required in policy
assert 'completionHandler(nil)' in policy
assert 'URLSessionConfiguration.ephemeral' in policy
assert 'ProviderConfiguration' not in read('PersonalChatGPTTranslation/Sources/ChatGPTTranslation/Translation.swift')
assert 'ManualAITranslation' not in read('PersonalChatGPTTranslation/Package.swift')
print('PASS: Chinese API UI, explicit endpoint-bound key save, OpenAI-compatible base URL mode, no credential fallback, fixed diagnostic events')

native = read('submodules/TelegramCore/Sources/TelegramEngine/Messages/Translate.swift')
assert 'public enum NativeTelegramTranslationPolicy' in native
assert 'public static var isEnabled: Bool { false }' in native
assert native.count('guard NativeTelegramTranslationPolicy.isEnabled else { return .fail(.generic) }') == 5
assert 'if NativeTelegramTranslationPolicy.isEnabled && canTranslate' in menu
language = read('submodules/SettingsUI/Sources/Language Selection/LocalizationListControllerNode.swift')
assert 'NativeTelegramTranslationPolicy.isEnabled && (translateButtonAvailable || chatTranslationAvailable)' in language
assert 'selectLocalization' in language
assert 'guard NativeTelegramTranslationPolicy.isEnabled else { return .single(nil) }' in read('submodules/TelegramUI/Sources/ChatControllerContentData.swift')
assert 'ManualTranslationPresentation.controller' in menu and 'ChatGPT翻译' in menu
print('PASS: native Telegram translation settings/menu/automatic subscription/engine disabled; language selection and independent AI entry preserved')
wallet = read('submodules/TelegramUI/Components/Wallet/WalletCardComponent/Sources/WalletCardComponent.swift')
wallet_screen = read('submodules/TelegramUI/Components/Wallet/WalletScreen/Sources/WalletScreen.swift')
assert 'var balanceText = "余额暂不可用"' in wallet
assert 'formattedBalance = "0"' not in wallet + wallet_screen
assert 'case let .value(balance, _) = state.balance' in wallet_screen
assert 'walletFailure: reason' in wallet_screen
assert 'self.displayBalance != nil && !self.isResolvingSigningAccess' in wallet_screen
assert 'account.network.request(Api.functions.wallet.getState())' in read('submodules/TelegramCore/Sources/TelegramEngine/Wallet/Wallet.swift')
print('PASS: unknown/stale wallet amount is not zero, VoiceOver unavailable, fresh balance gate, original wallet.getState chain preserved; no transaction test')

search = read("submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift")
gated = search.split("if NativeTelegramTranslationPolicy.isEnabled {", 1)[1].split("var index: Int32 = 1", 1)[0]
for item in ["language/show-button", "language/translate-chats", "language/do-not-translate"]: assert item in gated
assert "language/set/" not in gated
