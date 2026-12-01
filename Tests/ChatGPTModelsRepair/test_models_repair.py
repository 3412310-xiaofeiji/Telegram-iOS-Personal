"""Source-level regression gates only; Swift/URLSession behavior needs macOS swift test."""
from pathlib import Path
import unittest
ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / 'PersonalChatGPTTranslation/Sources/ChatGPTTranslation'
TEST = ROOT / 'PersonalChatGPTTranslation/Tests/ChatGPTTranslationTests'

class ModelsRepairGates(unittest.TestCase):
    def test_refresh_policy_does_not_expire_valid_access_token_early(self):
        auth = (SRC / 'Authorization.swift').read_text()
        policy = auth.split('let remaining = old.expiresAt.timeIntervalSinceNow', 1)[1].split('// Only responses', 1)[0]
        self.assertLess(policy.index('if old.refreshBlocked == true'), policy.index('if remaining > 90'))
        self.assertIn('guard remaining > 0 else', policy)
        self.assertIn('return old', policy)
        self.assertNotIn('grant_type', policy)
        self.assertIn('testOpaquePolicyDoesNotInvalidateUnexpiredTokenInsideRefreshWindow', (TEST / 'IntegrationSecurityTests.swift').read_text())
    def test_catalog_cap_raised_only_for_official_catalog_without_schema_or_permission_fallback(self):
        source = (SRC / 'Translation.swift').read_text()
        self.assertIn('url: Wire.models, maximumBytes: 2_097_152', source)
        self.assertIn('object["models"]', source)
        receipt = (SRC / 'Primitives.swift').read_text()
        self.assertIn('request.url?.host == Wire.models.host', receipt)
        self.assertIn('request.url?.path == Wire.models.path ? 2_097_152 : 1_048_576', receipt)
        self.assertIn('models.count <= 1024', source)
        self.assertIn('url: Wire.responses, body: body, maximumBytes: 1_048_576', source)
        self.assertIn('model["visibility"] as? String == "list"', source)
        self.assertNotIn('object["data"]', source)
        self.assertIn('credential.summary.hasPlanPermission', (SRC / 'Authorization.swift').read_text())
    def test_header_observation_precedes_both_limit_checks(self):
        source = (SRC / 'Primitives.swift').read_text()
        real = source.split('let (bytes, response) = try await session.bytes', 1)[1]
        self.assertLess(real.index('observe(SIWCResponseMetadata'), real.index('guard response.expectedContentLength'))
        self.assertIn('guard data.count < maximumBytes', real)
        self.assertIn('received: data.count + 1', real)
        self.assertIn('throw limit(.receivedBytes', real)
        self.assertIn('throw limit(.declaredLength', real)
    def test_finite_metadata_and_terminal_events(self):
        source = (SRC / 'Diagnostics.swift').read_text()
        for field in ['content_type=', 'declared_bytes=', 'received_bytes=', 'cap_bytes=', 'limit_phase=', 'http_phase=']:
            self.assertIn(field, source)
        self.assertIn('static let capacity = 160', source)
        self.assertIn('if error is SIWCResponseLimitError', source)
        for event in ['translationStart', 'translationSucceeded', 'translationFailed', 'refreshPolicyBlocked', 'permissionGranted']:
            self.assertIn(event, source)
        translation = (SRC / 'Translation.swift').read_text()
        self.assertIn('record(.translationFailed, error: error)', translation)
    def test_synthetic_transport_boundary_tests_exist(self):
        tests = (TEST / 'CatalogTransportTests.swift').read_text()
        for name in ['testDeclaredLengthOverCapReportsHeadersWithoutBody', 'testUnknownLengthAtExactCapAcrossUnevenChunksSucceeds', 'testUnknownLengthCapPlusOneFailsBeforeAppendingExtraByte', 'testUntrustedContentTypeCannotEnterDiagnostics']:
            self.assertIn('func ' + name, tests)
        self.assertIn('URLProtocol', tests)
        self.assertNotIn('Authorization', tests)

if __name__ == '__main__':
    unittest.main(verbosity=2)
