"""Fast production UI API regression guard; not a substitute for Bazel typechecking."""
from pathlib import Path
import platform
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]
SCREEN = 'submodules/TelegramUI/Sources/GroupOwnMessageDeletionScreen.swift'

def verify(screen):
    imports = set(re.findall(r'^import (\w+)$', screen, re.M))
    assert {'TelegramCore', 'PresentationDataUtils', 'LocalizedPeerData'} <= imports, 'UI must import the defining modules, not rely on transitive imports'
    assert 'init(context: AccountContext, peerId: EnginePeer.Id)' in screen
    assert 'super.init(navigationBarPresentationData: nil)' in screen
    assert 'GroupOwnMessageDeletionScreen(context: context, peerId: peerId)' in screen
    assert 'PresentationDataUtils.textAlertController(context: context,' in screen, 'Select actual AccountContext overload explicitly'
    assert 'own.compactDisplayTitle, target.compactDisplayTitle' in screen
    assert 'actualEnginePeer.compactDisplayTitle' not in screen, 'compactDisplayTitle extends EnginePeer, not Postbox.Peer'

screen = (ROOT / SCREEN).read_text()
verify(screen)
# Mutation regression: either missing import must be rejected before a full build.
for name in ('TelegramCore', 'PresentationDataUtils', 'LocalizedPeerData'):
    try:
        verify(screen.replace('import ' + name + '\n', ''))
    except AssertionError:
        pass
    else:
        raise AssertionError('Guard accepted missing module ' + name)

alert = (ROOT / 'submodules/PresentationDataUtils/Sources/AlertTheme.swift').read_text()
assert re.search(r'public func textAlertController\(\s*context: AccountContext,', alert)
titles = (ROOT / 'submodules/LocalizedPeerData/Sources/PeerTitle.swift').read_text()
assert re.search(r'public extension EnginePeer\s*\{\s*var compactDisplayTitle: String', titles)
engine_peer = (ROOT / 'submodules/TelegramCore/Sources/TelegramEngine/Peers/Peer.swift').read_text()
assert 'public enum EnginePeer' in engine_peer and 'public typealias Id = PeerId' in engine_peer
assert 'import Postbox' not in screen and '.postbox' not in screen
build = (ROOT / 'submodules/TelegramUI/BUILD').read_text()
for module in ('TelegramCore', 'PresentationDataUtils', 'LocalizedPeerData'):
    assert f'//submodules/{module}:{module}' in build
print('PASS: production group UI defining-module imports, constructor, actual alert/EnginePeer signatures; missing-import mutations rejected')

sources = [SCREEN,
    'submodules/TelegramCore/Sources/TelegramEngine/Messages/GroupOwnMessageDeletion.swift',
    'submodules/TelegramCore/Sources/TelegramEngine/Messages/GroupOwnMessageDeletionPolicy.swift',
    'submodules/TelegramCore/Tests/GroupOwnMessageDeletionPolicyTests.swift']
if platform.system() == 'Darwin':
    for source in sources:
        subprocess.run(['xcrun', 'swiftc', '-frontend', '-parse', str(ROOT / source)], check=True)
    print('PASS: Swift compiler parsed four actual production/integration-test files (syntax only); Bazel TelegramUI compile gate still required')
else:
    print('NOT RUN: Apple Swift parse on non-Darwin; no local UI typecheck claimed')
