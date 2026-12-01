#!/usr/bin/env python3
"""Linux source/fixture gates only; real Swift/XCTest/iOS compilation is mandatory in CI."""
import pathlib,re,base64,zipfile,io,json,unittest
R=pathlib.Path(__file__).resolve().parents[2]
S=R/'PersonalTranslation/Sources/ManualAITranslation'
class ProviderImportSourceTests(unittest.TestCase):
 def test_synthetic_fixture_decodes_actual_kelivo_shape(self):
  f=(R/'PersonalTranslation/Tests/ManualAITranslationTests/SyntheticImportFixtures.swift').read_text()
  raw=base64.b64decode(re.search(r'static let good = "([^"]+)"',f)[1])
  with zipfile.ZipFile(io.BytesIO(raw)) as z:
   self.assertEqual(set(z.namelist()),{'settings.json','manifest.json'})
   root=json.loads(z.read('settings.json')); configs=json.loads(root['provider_configs_v1'])
   self.assertEqual(len(configs),6)
   self.assertTrue(all(v['apiKey'].startswith('synthetic-') for v in configs.values()))
 def test_archive_safety_is_explicit(self):
  s=(S/'BoundedKelivoZIP.swift').read_text()
  for pin in ['2_097_152','0x06054b50','0x02014b50','0x04034b50','result[name] == nil','packed * 100','Z_STREAM_END','stream.total_in','crc32','regions.contains','sorted[0].0 == 0']:
   self.assertIn(pin,s)
 def test_protocol_authority_and_no_fallback(self):
  s=(S/'CodexImportedClient.swift').read_text()
  for pin in ['https://auth.openai.com/oauth/token','/models?client_version=0.99.0','ChatGPT-Account-Id','/responses','"store": false','"stream": p.wire == .codex','inFlight.insert','ResponsesSSE.translation','recordFailure(error)']:
   self.assertIn(pin,s)
  self.assertNotIn('HTTPCookieStorage',s); self.assertNotIn('while ',s)
  p=(S/'ProviderImport.swift').read_text()
  for pin in ['oauth_provenance','oauth != "chatgpt"','try reject(.unknownOAuth)','try reject(.nativeProtocol)','try reject(.customRouting)','maximumBytes: 131072','preview.providers.map(\\.metadata)']:
   self.assertIn(pin,p)
 def test_files_preview_confirmation_and_multiple_persisted_models(self):
  s=(S/'ImportedProvidersView.swift').read_text()
  for pin in ['.fileImporter(', 'securityScoped' if False else 'startAccessingSecurityScopedResource','尚未保存','确认本机保存','store.accept(pending)','ForEach(store.providers)','provider.selectedModel = model','ChatGPTDiagnosticsView','preview = nil']:
   self.assertIn(pin,s)
  p=(S/'Presentation.swift').read_text()
  self.assertIn('guard capturedImportedSelection.isEmpty',p)
  self.assertIn('ForEach(imported.providers)',p)
if __name__=='__main__': unittest.main()
