"""Fast production UI API regression guard; not a substitute for Bazel typechecking."""
from pathlib import Path
import platform
import re
import subprocess
import tempfile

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

# Network API ownership and retry semantics must be checked against the actual source.
NETWORK = ROOT / 'submodules/TelegramCore/Sources/Network/Network.swift'
WIRE = ROOT / 'submodules/TelegramCore/Sources/TelegramEngine/Messages/GroupOwnMessageDeletion.swift'
network = NETWORK.read_text()
wire = WIRE.read_text()

def verify_network(n, w):
    match = re.search(r'    func request<T>\((.*?)\) -> Signal<T, MTRpcError> \{', n)
    assert match, 'Network.request must exist and return the unwrapped response/error'
    signature = match.group(1)
    assert 'failOnServerErrors: Bool = false' in signature, 'Existing callers must retain default retry behavior'
    body = n[match.end():n.index('\n    func updateNetworkSpeed', match.end())]
    assert 'failOnServerErrors: failOnServerErrors)' in body, 'Forward the opt-in; do not silently retry destructive server errors'
    members = set(re.findall(r'    func (\w+)(?:<[^>]+>)?\(', n))
    for member in re.findall(r'account\.network\.(\w+)\(', w):
        assert member in members, 'Nonexistent Network member: ' + member
    calls = re.findall(r'request = account\.network\.(\w+)\((Api\.functions\.(?:channels|messages)\.deleteMessages[^\n]+)', w)
    assert len(calls) == 2
    for member, arguments in calls:
        assert member == 'request'
        assert arguments.endswith('automaticFloodWait: false, failOnServerErrors: true)')
        assert '|>' not in arguments, 'No download-worker tuple map/mapError on Network.request'
    deletion = w[w.index('    private func deleteBatch('):]
    assert 'retryRequest' not in deletion and '|> retry' not in deletion
    assert 'try progress.begin(ids)' in deletion
    assert 'possiblyInFlight: inFlight' in w and 'progress.stop()' in w

verify_network(network, wire)
for n, w in (
    (network, wire.replace('account.network.request(', 'account.network.requestWithAdditionalData(')),
    (network, wire.replace('automaticFloodWait: false, failOnServerErrors: true', 'automaticFloodWait: true, failOnServerErrors: true')),
    (network, wire.replace('failOnServerErrors: true', 'failOnServerErrors: false')),
    (network.replace('failOnServerErrors: failOnServerErrors)', 'failOnServerErrors: false)'), wire),
):
    try:
        verify_network(n, w)
    except AssertionError:
        pass
    else:
        raise AssertionError('Network contract accepted unsafe/nonexistent API mutation')
print('PASS: all current-chat Network members exist; destructive RPC labels, response/error type, no outer retry and opt-in propagation; unsafe mutations rejected')

if platform.system() == 'Darwin':
    # Compile/run the actual production error-policy function, not a rewritten policy.
    policy = network[network.index('func networkRequestErrorPolicy('):network.index('\nprivate func networkRequestDependency(')]
    harness = '''struct NetworkEngineErrorContext {
    var floodWaitSeconds: Int = 0
    var floodWaitErrorText: String? = nil
    var internalServerErrorCount: Int = 0
}
''' + policy + '''
let stop = networkRequestErrorPolicy(automaticFloodWait: false, onFloodWaitError: nil, failOnServerErrors: true)
precondition(!stop(NetworkEngineErrorContext(floodWaitSeconds: 30)))
precondition(!stop(NetworkEngineErrorContext(internalServerErrorCount: 1)))
precondition(stop(NetworkEngineErrorContext()))
let original = networkRequestErrorPolicy(automaticFloodWait: true, onFloodWaitError: nil, failOnServerErrors: false)
precondition(original(NetworkEngineErrorContext(floodWaitSeconds: 30)))
precondition(original(NetworkEngineErrorContext(internalServerErrorCount: 1)))
print("PASS: actual Network error policy stops destructive flood/server errors; default callers unchanged")
'''
    with tempfile.TemporaryDirectory(prefix='network-policy-contract-') as temporary:
        source = Path(temporary) / 'policy.swift'
        binary = Path(temporary) / 'policy'
        source.write_text(harness)
        subprocess.run(['xcrun', 'swiftc', str(source), '-o', str(binary)], check=True)
        subprocess.run([str(binary)], check=True)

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
