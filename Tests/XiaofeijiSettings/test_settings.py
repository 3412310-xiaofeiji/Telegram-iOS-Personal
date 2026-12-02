#!/usr/bin/env python3
"""Settings integration and real wallet display regressions; no account/network access."""
from pathlib import Path
import hashlib
import json
import struct
import shutil
import subprocess
import tempfile
root = Path(__file__).resolve().parents[2]
read = lambda p: (root / p).read_text()
page = read('submodules/SettingsUI/Sources/XiaofeijiSettingsController.swift')
items = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift')
actions = read('submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreenSettingsActions.swift')
assert 'text: "小飞机"' in items and 'interaction.openSettings(.xiaofeiji)' in items
assert 'if HorizonTransferPolicy.isSupported {' in items
assert 'text: "小飞机", icon: renderSettingsIcon(name: "Settings/XiaofeijiCat")' in items
assert 'text: presentationData.strings.Settings_Appearance, icon: PresentationResourcesSettings.appearance' in items
asset = root / 'submodules/TelegramUI/Images.xcassets/Settings/XiaofeijiCat.imageset'
contents = json.loads((asset / 'Contents.json').read_text())
assert contents['properties']['template-rendering-intent'] == 'original'
for entry in contents['images']:
    scale = int(entry['scale'][0])
    data = (asset / entry['filename']).read_bytes()
    assert data[:8] == b'\x89PNG\r\n\x1a\n'
    assert struct.unpack('>II', data[16:24]) == (30 * scale, 30 * scale)
assert {entry['scale'] for entry in contents['images']} == {'2x', '3x'}
svg = read('Resources/Artwork/XiaofeijiCat.svg')
assert 'Original Xiaofeiji settings-row artwork' in svg and 'viewBox="0 0 30 30"' in svg
assert 'rx="8"' in svg
assert 'Images.xcassets/**' in read('submodules/TelegramUI/BUILD')
assert 'push(xiaofeijiSettingsController(context: self.context))' in actions
assert 'ItemListController(context: context, state: signal)' in page
assert 'ItemListCheckboxItem(' in page and 'ItemListSwitchItem(' in page
assert 'HorizonTransferPolicy.set(' in page and 'HorizonTransferPolicy.snapshot()' in page
for obsolete in ['恢复升级前外观', '请求通知权限与注册', '打开系统通知设置', '通知隐藏接收账户名称', '清理旧版空通知占位', '消息通知与声音', '下载：中档', '下载：最大']:
    assert obsolete not in page
for label in ['下载加速', '上传加速', '诊断日志']:
    assert label in page
assert 'value ? .maximum : .none' in page
assert 'horizonDiagnosticReport()' in page
assert 'diagnosticsController(additionalReport:' in page
assert 'registerForNotifications' not in page  # native registration elsewhere is fingerprint-protected below
assert '//PersonalTranslation:ManualAITranslation' in read('submodules/SettingsUI/BUILD')
assert '//submodules/SettingsUI' not in read('submodules/TelegramCore/BUILD')
assert 'horizonButton' not in read('submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift')
wallet = items.split('if WalletConfiguration.with(', 1)[1].split('if !settings.proxySettings', 1)[0]
assert 'balance >= 0' in wallet and 'balance > 10_000_000' not in wallet
assert 'maxDecimalPositions: nil' in wallet
assert 'isAvailable' in wallet
for forbidden in ['deleteMessages', 'clearHistory', 'JSONEncoder', 'JSONDecoder', 'URLSession', 'walletBalance =']:
    assert forbidden not in page, forbidden
# Fixed baseline fingerprints work in CI's intentional depth-1 checkout.
fingerprints = {
    'submodules/TelegramCore/Sources/TelegramEngine/AccountData/RegisterNotificationToken.swift': '65759100342c52ee74fa027d3c1ea6b33922e5ebe80e1fd93cf7f9f4c608896b',
    'Telegram/NotificationService/Sources/NotificationService.swift': '43e3971f420bdb80d427f620d7d2c4e1b5f561ea7302004a565d3bc573eea429',
}
for p, expected_hash in fingerprints.items():
    assert hashlib.sha256((root/p).read_bytes()).hexdigest() == expected_hash, p
print('PASS: native top-level entry, scoped policy, safe diagnostics, dependency direction, wallet display-only boundary, unchanged push transport')
# Execute the actual integer formatter on macOS. The date-format shim supplies only its two read fields.
if shutil.which('swift'):
    source = read('submodules/TelegramStringFormatting/Sources/TonFormat.swift')
    formatter = source.split('public func formatTonAmountText(',1)[1].split('\npublic func formatStarsAmountText',1)[0]
    code = 'import Foundation\npublic struct PresentationDateTimeFormat { let decimalSeparator: String; let groupingSeparator: String }\npublic func formatTonAmountText(' + formatter
    code += '\nlet date = PresentationDateTimeFormat(decimalSeparator: ".", groupingSeparator: "")\n'
    expected = {0:'0.00',1:'0.000000001',9_999_999:'0.009999999',10_000_000:'0.01',10_000_001:'0.010000001',100_000_000:'0.10',1_000_000_001:'1.000000001'}
    # Use the production row padding algorithm, not a floating-point reimplementation.
    code += '''func label(_ balance: Int64?) -> String? {
    guard let balance, balance >= 0 else { return nil }
    var formattedLabel = formatTonAmountText(balance, dateTimeFormat: date, maxDecimalPositions: nil)
    if let decimalRange = formattedLabel.range(of: date.decimalSeparator) {
        let fractionalDigitsCount = formattedLabel[decimalRange.upperBound...].count
        formattedLabel += String(repeating: "0", count: max(0, 2 - fractionalDigitsCount))
    } else { formattedLabel += date.decimalSeparator + "00" }
    return formattedLabel
}
precondition(label(nil) == nil)
precondition(label(-1) == nil)
'''
    for value, text in expected.items():
        code += f'precondition(label({value}) == "{text}")\n'
    with tempfile.TemporaryDirectory() as temp:
        p = Path(temp)/'WalletDisplayTests.swift'
        p.write_text(code)
        subprocess.run(['swift',str(p)],check=True,timeout=120)
    print('PASS: actual production integer formatter, nil/negative/zero and 0.01 Gram boundary')
else:
    print('SKIP locally: Swift unavailable; production formatter executes in macOS CI')
