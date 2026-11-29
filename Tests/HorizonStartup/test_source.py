#!/usr/bin/env python3
"""Host-side regression checks; no credentials, iOS SDK or dependencies required."""
import ast
import json
import os
from pathlib import Path
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'build-system/Make/BuildConfiguration.py').read_text()
node = next(n for n in ast.parse(source).body if isinstance(n, ast.ClassDef) and n.name == 'BuildConfiguration')
ns = {'json': json, 'os': os}
exec(compile(ast.Module(body=[node], type_ignores=[]), '<BuildConfiguration>', 'exec'), ns)
Config = ns['BuildConfiguration']
def config(bundle='org.h3412310.horizonchat', group=''):
    return Config(bundle, '0', 'test-placeholder', 'TEST', 'true', 'false', '0', 'horizonchat', '', False, False, group)
with tempfile.TemporaryDirectory() as temp:
    for group in ['', 'group.c62c547e05ec8894.2']:
        path = Path(temp) / 'variables.bzl'
        config(group=group).write_to_variables_file('/test/bazel', False, '', path)
        text = path.read_text()
        line = next(x for x in text.splitlines() if x.startswith('telegram_selfsign_app_group_identifier = '))
        assert json.loads(line.partition(' = ')[2]) == group
for group in ['invalid', 'group.x"\n', 'group.<script>', 'group.']:
    try:
        config(group=group)
        raise AssertionError('invalid configuration accepted')
    except ValueError:
        pass
try:
    config(bundle='ph.telegra.Telegraph', group='group.example')
    raise AssertionError('selfsign enabled for official build')
except ValueError:
    pass
# Exhaustive runtime container-call audit: all Swift requests go through the shared helper.
for directory in ['Telegram', 'submodules']:
    for path in (root / directory).rglob('*.swift'):
        assert 'containerURL(forSecurityApplicationGroupIdentifier:' not in path.read_text(), path
startup = (root / 'submodules/BuildConfig/Sources/HorizonStartup.m').read_text()
assert 'HorizonSelectStorage(pinState, shared != nil)' in startup
assert 'localizedDescription' not in startup
assert 'NSLog(' not in startup
assert 'v1 phase=%ld\\n' in startup
app = (root / 'submodules/TelegramUI/Sources/AppDelegate.swift').read_text()
termination = app.split('func applicationWillTerminate', 1)[1].split('\n    }', 1)[0]
assert 'Logger.sharedIfInitialized?' in termination
assert 'Logger.shared.log(' not in termination
assert 'self.showStartupNotice(fatal: true)' in app
print('PASS: configuration opt-in, invalid input, official-build isolation, all Swift container sites, diagnostics and termination guard')

# V2 is an explicit appearance/diagnostics subset, not a destructive history tool.
import platform
import shutil
import subprocess
horizon = (root / 'submodules/SettingsUI/Sources/Themes/HorizonTools.swift').read_text()
settings = (root / 'submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift').read_text()
assert 'rightNavigationButton: horizonButton' in settings
assert 'HorizonAppGroupIdentifier' in settings and 'HorizonAppGroupIdentifier' in horizon
for color in ['0x168544', '0x95EC69', '0xEDEDED']:
    assert color in horizon
for forbidden in ['deleteMessages', 'clearHistory', 'removeItem', 'apiKey', 'Logger.shared', 'URLSession', '.account.peerId']:
    assert forbidden not in horizon, forbidden
assert 'JSONEncoder().encode(current)' in horizon
assert 'JSONDecoder().decode(PresentationThemeSettings.self' in horizon
assert 'withUpdatedAutomaticThemeSwitchSetting' not in horizon
assert 'withUpdatedFontSize' not in horizon
assert 'size.intValue <= 65536' in horizon
assert '.suffix(256)' in horizon
assert 'horizonSafeStartupPhases(input).map' in horizon
assert 'group-v1:' in startup and 'pin.hasPrefix("group-v1:")' in horizon
assert 'full-history own-message deletion' in horizon
assert 'Manual API-key translation is not OAuth' in horizon
# Run the actual production Swift sanitizer on the macOS CI host, not a Python reimplementation.
start = horizon.index('func horizonSafeStartupPhases(')
end = horizon.index('\nprivate func horizonDiagnosticReport', start)
sanitizer = horizon[start:end]
swift_tests = r'''
let valid = (1...14).map { "v1 phase=\($0)" }.joined(separator: "\n")
precondition(horizonSafeStartupPhases(valid) == Array(1...14))
let invalid = ["v1 phase=0", "v1 phase=15", "v1 phase=-1", "v1 phase=01", "v1 phase=+1", "v1 phase=1=secret", "v1 phase=1 token=secret", "https://private.invalid", "token=secret", "v1 phase=999999999999999999999999", "v1 phase=1\r"]
precondition(horizonSafeStartupPhases(invalid.joined(separator: "\n")).isEmpty)
precondition(horizonSafeStartupPhases("").isEmpty)
precondition(horizonSafeStartupPhases("v1 phase=1\nv1 phase=14") == [1, 14])
precondition(horizonSafeStartupPhases(Array(repeating: "v1 phase=2", count: 1000).joined(separator: "\n")).count == 256)
print("PASS: actual production Swift diagnostic sanitizer, closed vocabulary, injection rejection, bounded output")
'''
if shutil.which('swift'):
    with tempfile.TemporaryDirectory() as temp:
        script = Path(temp) / 'HorizonSanitizerTest.swift'
        script.write_text(sanitizer + swift_tests)
        subprocess.run(['swift', str(script)], check=True, timeout=120)
elif platform.system() == 'Darwin':
    raise AssertionError('CI must execute the production Swift sanitizer')
else:
    print('SKIP locally: Swift unavailable; actual production sanitizer execution is required on macOS CI')
print('PASS: V2 opt-in UI, recoverable appearance, bounded allowlist diagnostics, non-destructive scope')
