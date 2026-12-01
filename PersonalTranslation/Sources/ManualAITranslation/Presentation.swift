#if os(iOS)
import SwiftUI
import UIKit
import ChatGPTTranslation

@MainActor public enum ManualTranslationPresentation {
    public static func controller(for selection: TranslationSelection) -> UIViewController? {
        guard (try? selection.validate()) != nil else { return nil }
        return UIHostingController(rootView: ManualTranslationView(selection: selection))
    }
}

@MainActor public struct ManualTranslationView: View {
    @StateObject private var imported = ImportedProviderStore()
    @AppStorage("personalAI.importedSelection") private var importedSelection = ""
    private var chosen: ImportedProvider? { imported.providers.first { $0.id == importedSelection } }
    private var destinationLabel: String { chosen?.endpoint ?? (importedSelection.isEmpty ? endpoint : "所选供应商已移除，请重新选择") }
    private var chosenModel: String { chosen?.selectedModel ?? model }
    private let selection: TranslationSelection
    @AppStorage("personalAI.enabled") private var enabled = false
    @AppStorage("personalAI.endpoint") private var endpoint = "https://api.openai.com/v1/chat/completions"
    @AppStorage("personalAI.baseURL") private var isBaseURL = false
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
                Section(header: Text("选中文本")) { Text(selection.text).textSelection(.enabled) }
                Section(header: Text("外部翻译服务")) {
                    Picker("翻译供应商", selection: $importedSelection) {
                        Text("原有手填 API 配置").tag("")
                        ForEach(imported.providers) { Text($0.name).tag($0.id) }
                    }
                    Text(destinationLabel)
                    Text("模型：\(chosenModel) · 目标语言：\(target)")
                    NavigationLink("供应商授权导入与模型选择") { ImportedProvidersView() }
                    Text("仅发送这段文本，不含聊天历史。第三方可能保存内容，API 可能计费。")
                    if !enabled { Text("请先开启并配置 API 翻译。") }
                    NavigationLink("API 翻译设置") { ManualTranslationSettingsView() }
                    Button("确认发送…") { showConfirmation = true }.disabled(!enabled || busy)
                    if busy { Button("取消请求") { task?.cancel(); task = nil; busy = false } }
                }
                if !status.isEmpty { Section { Text(status) } }
                if !result.isEmpty { Section(header: Text("译文")) { Text(result).textSelection(.enabled) } }
            }
            .navigationTitle("API 翻译")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { task?.cancel(); dismiss() } } }
            .alert("发送给此外部服务？", isPresented: $showConfirmation) {
                Button("取消", role: .cancel) {}
                Button("发送这段文本") { start() }
            } message: { Text("\(destinationLabel)\n目标语言：\(target)\n仅发送上方选中文本，API 可能计费。") }
        }.onAppear { imported.reload() }
        .onDisappear { task?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in task?.cancel() }
    }
    @MainActor private func start() {
        task?.cancel(); result = ""; status = ""; busy = true
        let capturedEndpoint = endpoint, capturedModel = model, capturedTarget = target, capturedBase = isBaseURL
        let capturedProvider = chosen, capturedImportedSelection = importedSelection
        task = Task { @MainActor in
            defer { busy = false }
            do {
                let translated: String
                if let provider = capturedProvider {
                    translated = try await CodexImportedClient.shared.translate(provider, selection: selection, target: capturedTarget, confirmed: true)
                } else {
                    // Deleted/missing imported supplier is never a reason to fall back to another service.
                    guard capturedImportedSelection.isEmpty else { throw TranslationFailure.invalidConfiguration }
                    let config = try ProviderConfiguration(endpoint: capturedEndpoint, model: capturedModel, targetLanguage: capturedTarget, isBaseURL: capturedBase)
                    guard let key = try TranslationKeychain(endpoint: config.endpoint).read() else { throw TranslationFailure.missingKey }
                    translated = try await TranslationProvider().translate(selection, configuration: config, apiKey: key, confirmed: true)
                }
                try Task.checkCancellation(); result = translated
            } catch is CancellationError { status = "请求已取消。" }
            catch {
                if let error = error as? TranslationFailure, [.invalidConfiguration, .missingKey, .keychain].contains(error) {
                    ChatGPTServices.authorization.diagnostics.record(.apiTranslationFailed, apiFailure: error == .missingKey ? .missingKey : .networkOrConfiguration)
                }
                status = safeMessage(error)
            }
        }
    }
    private func safeMessage(_ error: Error) -> String {
        switch error as? TranslationFailure {
        case .unauthorized: return "服务商拒绝了此密钥，请检查密钥和权限。"
        case .rateLimited: return "服务商限流，未自动重试。"
        case .missingKey: return "请在设置中为当前地址重新输入并保存密钥。"
        case .invalidConfiguration: return "请检查 HTTPS 地址、地址类型、模型和目标语言。"
        case .responseTooLarge: return "响应超过安全大小限制。"
        case .invalidResponse: return "响应不是受支持的 OpenAI 兼容格式。"
        case .blocked: return "此内容不允许发送给外部服务。"
        case .textTooLong: return "请选择更少文本，最多 12,000 字符 / 48 KB。"
        case .emptyText: return "请选择需要翻译的文本。"
        case .consentRequired: return "发送文本前需要确认。"
        case .keychain: return "无法访问设备密钥，请解锁后重试。"
        default: return "翻译未完成，请检查设置或查看诊断日志。"
        }
    }
}

@MainActor public struct ManualTranslationSettingsView: View {
    @AppStorage("personalAI.enabled") private var enabled = false
    @AppStorage("personalAI.endpoint") private var endpoint = "https://api.openai.com/v1/chat/completions"
    @AppStorage("personalAI.baseURL") private var isBaseURL = false
    @AppStorage("personalAI.model") private var model = ""
    @AppStorage("personalAI.target") private var target = "简体中文"
    @State private var key = ""
    @State private var status = ""
    @State private var confirmSave = false
    @State private var pendingEndpoint: URL?
    public init() {}
    public var body: some View {
        Form {
            Toggle("开启手动外部翻译", isOn: $enabled)
            Section(header: Text("多个供应商与独立模型")) {
                NavigationLink("导入授权文件 / 供应商与模型") { ImportedProvidersView() }
            }
            Section(header: Text("OpenAI 兼容协议")) {
                Picker("地址类型", selection: $isBaseURL) {
                    Text("完整接口地址").tag(false)
                    Text("基础地址（Base URL）").tag(true)
                }
                TextField("HTTPS 地址", text: $endpoint).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("模型标识（Model ID）", text: $model).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("目标语言", text: $target)
                SecureField("API 密钥（仅存设备钥匙串）", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("保存并绑定当前地址…") {
                    do {
                        pendingEndpoint = try ProviderConfiguration(endpoint: endpoint, model: model, targetLanguage: target, isBaseURL: isBaseURL).endpoint
                        guard !key.isEmpty else { throw TranslationFailure.missingKey }
                        confirmSave = true
                    } catch { status = "请检查 HTTPS 地址、模型、目标语言和密钥。" }
                }
                Button("删除当前地址的密钥", role: .destructive) {
                    do {
                        let config = try ProviderConfiguration(endpoint: endpoint, model: model, targetLanguage: target, isBaseURL: isBaseURL)
                        try TranslationKeychain(endpoint: config.endpoint).clear(); key = ""; status = "当前地址的密钥已删除。"
                    } catch { status = "删除失败，请检查地址。" }
                }
                Text("支持 OpenAI Chat Completions 兼容服务和第三方中转。可手填模型标识，无需先获取模型列表。")
                Text("示例：OpenAI、DeepSeek、通义千问及 Gemini 的 OpenAI 兼容地址；不支持其非兼容原生接口。具体服务可用性需自行验证。")
                Text("基础地址会追加 /chat/completions（空路径先补 /v1）。完整接口地址不追加路径。")
                Text("修改地址不会沿用旧密钥，需重新输入并明确保存。旧版未绑定地址的密钥也需重新保存。ChatGPT 登录与此独立，不会自动切换到付费 API。")
            }
            if !status.isEmpty { Text(status) }
        }
        .navigationTitle("API 翻译设置")
        .alert("将密钥绑定到此接口？", isPresented: $confirmSave) {
            Button("取消", role: .cancel) { pendingEndpoint = nil }
            Button("保存") {
                do {
                    guard let pendingEndpoint else { throw TranslationFailure.invalidConfiguration }
                    try TranslationKeychain(endpoint: pendingEndpoint).save(key)
                    key = ""; status = "已保存到设备钥匙串，仅用于确认过的接口。"
                } catch { key = ""; status = "保存密钥失败。" }
                pendingEndpoint = nil
            }
        } message: { Text("\(pendingEndpoint?.absoluteString ?? "")\n逐次确认发送文本后，此服务会收到您的文本及密钥，API 可能计费。") }
        .onChange(of: endpoint) { _ in key = ""; pendingEndpoint = nil; status = "地址已变更，请重新输入并保存密钥。" }
        .onChange(of: isBaseURL) { _ in key = ""; pendingEndpoint = nil; status = "地址类型已变更，请重新输入并保存密钥。" }
        .onDisappear { key = ""; pendingEndpoint = nil }
    }
}
#endif
