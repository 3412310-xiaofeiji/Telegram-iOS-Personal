#!/usr/bin/env python3
"""Settings integration and real wallet display regressions; no account/network access."""
from pathlib import Path
import hashlib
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
assert 'push(xiaofeijiSettingsController(context: self.context))' in actions
assert 'ItemListController(context: context, state: signal)' in page
assert 'ItemListCheckboxItem(' in page and 'ItemListSwitchItem(' in page
assert 'HorizonTransferPolicy.set(' in page and 'HorizonTransferPolicy.snapshot()' in page
assert 'horizonRestoreAppearance(accountManager:' in page
assert 'horizonDiagnosticReport()' in page
assert 'DeviceAccess.authorizationStatus(' in page
assert 'applicationBindings.registerForNotifications' in page
assert '不代表远程推送已送达' in page
assert '//PersonalTranslation:ManualAITranslation' in read('submodules/SettingsUI/BUILD')
assert '//submodules/SettingsUI' not in read('submodules/TelegramCore/BUILD')
assert 'horizonButton' not in read('submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift')
wallet = items.split('if WalletConfiguration.with(', 1)[1].split('if !settings.proxySettings', 1)[0]
assert 'balance >= 0' in wallet and 'balance > 10_000_000' not in wallet
assert 'maxDecimalPositions: nil' in wallet
assert 'isAvailable' in wallet
for forbidden in ['deleteMessages', 'clearHistory', 'JSONEncoder', 'JSONDecoder', 'URLSession', 'walletBalance =']:
    assert forbidden not in page, forbidden
# Protect the complete real wallet and push transport implementation from accidental changes.
paths = [
    'submodules/WalletContext/Sources/WalletContext.swift',
    'submodules/TelegramCore/Sources/TelegramEngine/AccountData/RegisterNotificationToken.swift',
    'Telegram/NotificationService/Sources/NotificationService.swift',
]
for p in paths:
    if (root / p).exists():
        baseline = subprocess.check_output(['git', 'show', '05389ebc:' + p], cwd=root)
        assert hashlib.sha256(baseline).digest() == hashlib.sha256((root/p).read_bytes()).digest(), p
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
