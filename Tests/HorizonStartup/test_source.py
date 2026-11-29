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
