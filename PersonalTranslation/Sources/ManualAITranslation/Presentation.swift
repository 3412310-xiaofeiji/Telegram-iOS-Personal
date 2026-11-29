#if os(iOS)
import SwiftUI
import UIKit

// Adapter boundary: Telegram must supply the real privacy flags; never hardcode them false.
@MainActor public enum ManualTranslationPresentation {
    public static func controller(for selection: TranslationSelection) -> UIViewController? {
        guard (try? selection.validate()) != nil else { return nil }
        return UIHostingController(rootView: ManualTranslationView(selection: selection))
    }
}

public struct ManualTranslationView: View {
    private let selection: TranslationSelection
    @AppStorage("personalAI.enabled") private var enabled = false
    @AppStorage("personalAI.endpoint") private var endpoint = "https://api.openai.com/v1/chat/completions"
    @AppStorage("personalAI.model") private var model = ""
    @AppStorage("personalAI.target") private var target = "简体中文"
    @State private var result = ""
    @State private var status = ""
    @State private var task: Task<Void, Never>?
    @State private var busy = false
    @State private var showConfirmation = false
    @Environment(\.dismiss) private var dismiss
    public init(selection: TranslationSelection) { self.selection = selection }
    public var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Selected text / 选中文本")) { Text(selection.text).textSelection(.enabled) }
                Section(header: Text("External provider / 外部服务")) {
                    Text(endpoint)
                    Text("Model: \(model) · Target: \(target)")
                    Text("Only this text will be sent. No chat history is included. Your provider may retain requests. 每次外发均需确认。")
                    if !enabled { Text("Enable and configure AI translation in Settings first.") }
                    NavigationLink("AI translation settings") { ManualTranslationSettingsView() }
                    Button("Review and send / 确认发送…") { showConfirmation = true }
                        .disabled(!enabled || busy)
                    if busy { Button("Cancel request") { task?.cancel(); task = nil; busy = false } }
                }
                if !status.isEmpty { Section { Text(status) } }
                if !result.isEmpty { Section(header: Text("Translation")) { Text(result).textSelection(.enabled) } }
            }
            .navigationTitle("AI 翻译")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { task?.cancel(); dismiss() } } }
            .alert("Send selected text to this provider?", isPresented: $showConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Send this text") { start() }
            } message: { Text("\(endpoint)\nTarget: \(target)\n\nThe selected text shown on this screen will leave Telegram. Only continue if you consent.") }
        }.onDisappear { task?.cancel() }
    }
    @MainActor private func start() {
        task?.cancel(); result = ""; status = ""; busy = true
        // Capture settings and selection now. No follow-up requests or automatic retries.
        let capturedEndpoint = endpoint, capturedModel = model, capturedTarget = target
        task = Task { @MainActor in
            defer { busy = false }
            do {
                let config = try ProviderConfiguration(endpoint: capturedEndpoint, model: capturedModel, targetLanguage: capturedTarget)
                guard let key = try TranslationKeychain().read() else { throw TranslationFailure.missingKey }
                let translated = try await TranslationProvider().translate(selection, configuration: config, apiKey: key, confirmed: true)
                try Task.checkCancellation()
                result = translated
            } catch is CancellationError { status = "Request cancelled." }
            catch { status = safeMessage(error) }
        }
    }
    private func safeMessage(_ error: Error) -> String {
        switch error as? TranslationFailure {
        case .unauthorized: return "Provider rejected this API key."
        case .rateLimited: return "Provider rate limit reached. No automatic retry."
        case .missingKey: return "Enter your own API key in Settings."
        case .invalidConfiguration: return "Check HTTPS endpoint, model and target language."
        case .responseTooLarge: return "Response exceeded the safety limit."
        case .blocked: return "This content cannot be sent to an external provider."
        case .textTooLong: return "Select less text (maximum 12,000 characters / 48 KB)."
        default: return "Translation failed. Check settings or try again manually."
        }
    }
}

public struct ManualTranslationSettingsView: View {
    @AppStorage("personalAI.enabled") private var enabled = false
    @AppStorage("personalAI.endpoint") private var endpoint = "https://api.openai.com/v1/chat/completions"
    @AppStorage("personalAI.model") private var model = ""
    @AppStorage("personalAI.target") private var target = "简体中文"
    @State private var key = ""
    @State private var status = ""
    public init() {}
    public var body: some View {
        Form {
            Toggle("Enable manual AI translation", isOn: $enabled)
            Section(header: Text("OpenAI-compatible API")) {
                TextField("HTTPS chat/completions endpoint", text: $endpoint).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Model ID", text: $model).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Target language", text: $target)
                SecureField("Your API key (saved only in Keychain)", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Save key on this device") {
                    do { try TranslationKeychain().save(key); key = ""; status = "Key saved in device-only Keychain." }
                    catch { key = ""; status = "Could not save key." }
                }
                Button("Delete saved key", role: .destructive) {
                    do { try TranslationKeychain().clear(); key = ""; status = "Key deleted." }
                    catch { status = "Could not delete key." }
                }
                Text("ChatGPT subscriptions and website logins are not API keys. API charges may apply. No OAuth tokens are extracted. Changing endpoint changes who receives your text and saved key; review it before confirming each request.")
            }
            if !status.isEmpty { Text(status) }
        }.navigationTitle("AI translation").onDisappear { key = "" }
    }
}
#endif
