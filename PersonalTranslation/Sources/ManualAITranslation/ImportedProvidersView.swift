#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import ChatGPTTranslation

@MainActor struct ImportedProvidersView: View {
    @StateObject private var store = ImportedProviderStore()
    @AppStorage("personalAI.importedSelection") private var active = ""
    @State private var pickFile = false
    @State private var preview: ImportPreview?
    @State private var confirm = false
    @State private var status = ""
    var body: some View {
        Form {
            Section(header: Text("本机授权文件导入")) {
                Button("从文件选择 auth.json / Kelivo ZIP") { preview = nil; pickFile = true }
                Text("只在本机解析。导入不等于验证身份或请求可用；未知 OAuth、原生 Anthropic / Gemini / Vertex 不支持。不会上传整个文件或发起测试请求。")
                Text("支持标准 OpenAI Chat Completions、Responses 及固定官方 Codex。自定义请求头/请求体、代理、多密钥配置会明确跳过；启用模型含别名或模型级协议/请求覆盖也跳过，不会静默改写。模型显示名、推理和工具偏好不移植，仅使用原始模型标识和标准翻译请求。")
            }
            if let pending = preview {
                Section(header: Text("导入预览（尚未保存）")) {
                    Text("可导入 \(pending.providers.count) 个供应商、\(pending.modelCount) 个模型")
                    ForEach(pending.providers.map(\.metadata)) { p in
                        Text("\(p.name) · \(p.wire == .codex ? "Codex Responses" : (p.wire == .responses ? "OpenAI Responses" : "OpenAI Chat Completions")) · \(URL(string: p.endpoint)?.host ?? "") · \(p.models.count) 个模型")
                    }
                    ForEach(ImportSkip.allCases, id: \.rawValue) { reason in
                        if let count = pending.skipped[reason] { Text("跳过 \(count)：\(reason.rawValue)") }
                    }
                    Text("文件可能含可直接使用的敏感凭据。请确认上述接收域名可信。确认后只保存必需凭据到设备钥匙串，不保留原文件、邮箱、会话身份或 JWT 声明。")
                    Button("确认保存到本机钥匙串…") { confirm = true }.disabled(pending.providers.isEmpty)
                    Button("丢弃预览", role: .cancel) { preview = nil }
                }
            }
            Section(header: Text("独立供应商与模型")) {
                Picker("当前翻译供应商", selection: $active) {
                    Text("原有手填 API 配置").tag("")
                    ForEach(store.providers) { Text($0.name).tag($0.id) }
                }
                ForEach(store.providers) { p in
                    NavigationLink(p.name) { ImportedProviderDetail(store: store, provider: p) }
                }
                Text("每个供应商分别保存模型选择；不会自动切换、付费兜底、重试或外发聊天历史。API 可能计费，Codex 可能消耗计划额度。")
            }
            Section(header: Text("统一安全诊断")) {
                NavigationLink("查看 / 复制 / 导出诊断日志") { ChatGPTDiagnosticsView(diagnostics: ChatGPTServices.authorization.diagnostics) }
                Text("导入、模型请求、手动刷新、翻译阶段及 HTTP/固定错误码自动记录；无令牌、声明、网址、身份或正文。导入成功从不标记为请求通过。")
            }
            if !status.isEmpty { Text(status) }
        }
        .navigationTitle("供应商授权与模型")
        .fileImporter(isPresented: $pickFile, allowedContentTypes: [.json, .zip], allowsMultipleSelection: false) { result in
            do {
                let urls = try result.get()
                guard let url = urls.first else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= BoundedKelivoZIP.maximum else { throw ImportFailure.schema }
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                preview = try ProviderImport.parse(data, zip: url.pathExtension.lowercased() == "zip")
                ChatGPTServices.authorization.diagnostics.record(.providerImportPreview, accepted: preview?.providers.count, skipped: preview?.skipped.values.reduce(0,+))
                status = "仅完成本机格式预览；未验证凭据或访问任何供应商。"
            } catch {
                preview = nil; status = "未导入：文件格式、大小或归档安全检查失败；不显示原始错误或文件内容。"
                ChatGPTServices.authorization.diagnostics.record(.providerImportRejected)
            }
        }
        .alert("保存这些供应商凭据？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button("确认本机保存") {
                do {
                    guard let pending = preview else { return }
                    try store.accept(pending)
                    ChatGPTServices.authorization.diagnostics.record(.providerImportSaved, accepted: pending.providers.count)
                    status = "已保存到本机钥匙串，尚未验证请求可用。请分别选择模型并逐次确认发送。"; preview = nil
                } catch { status = "保存失败，未添加此次供应商列表。" }
            }
        } message: { Text("不会连接网络。供应商列表只保存模型标识与地址等非凭据配置。原有配置不会被覆盖。") }
        .onDisappear { preview = nil }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in preview = nil }
    }
}

@MainActor private struct ImportedProviderDetail: View {
    @ObservedObject var store: ImportedProviderStore
    @State var provider: ImportedProvider
    @State private var model = ""
    @State private var status = ""
    @State private var operation: Task<Void, Never>?
    @State private var confirmModels = false
    @State private var confirmRefresh = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Form {
            Text(provider.name)
            Text(URL(string: provider.endpoint)?.host ?? "")
            Picker("已导入模型", selection: $model) {
                Text("请手填或选择").tag("")
                ForEach(provider.models, id: \.self) { Text($0).tag($0) }
                if !model.isEmpty && !provider.models.contains(model) { Text(model).tag(model) }
            }
            TextField("手填模型标识", text: $model).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("保存此供应商的模型选择") {
                guard ProviderImport.model(model) else { status = "模型标识不能为空或超过 128 个 ASCII 字节。"; return }
                provider.selectedModel = model; store.update(provider); status = "已保存；未验证模型资格。"
            }
            if provider.wire == .codex {
                Button("请求官方 Codex 模型列表…") { confirmModels = true }.disabled(operation != nil)
                Button("手动刷新 Codex 凭据…") { confirmRefresh = true }.disabled(operation != nil)
                Text("只访问固定官方 Codex 后端；与原有 ChatGPT 登录独立。刷新会向官方授权服务器发送刷新令牌，可能轮换凭据。无自动刷新、401 重放或付费 API 兜底。失败请重新导入，勿连续刷新。")
            }
            if operation != nil { Button("取消当前请求") { operation?.cancel() } }
            Text("未执行真实凭据可用性测试。导入不代表帐号身份、订阅资格或模型权限已验证。")
            Button("删除此供应商及本机凭据", role: .destructive) {
                guard operation == nil else { return }
                do { try store.remove(provider); dismiss() } catch { status = "无法删除设备钥匙串，请解锁后重试。" }
            }.disabled(operation != nil)
            if !status.isEmpty { Text(status) }
        }
        .navigationTitle("供应商模型")
        .onAppear { model = provider.selectedModel }
        .alert("向官方请求模型目录？", isPresented: $confirmModels) {
            Button("取消", role: .cancel) {}
            Button("确认请求") { run(refresh: false) }
        } message: { Text("只发送此供应商的令牌和帐号标识，不发送聊天正文。会连接 chatgpt.com。") }
        .alert("向官方刷新此凭据？", isPresented: $confirmRefresh) {
            Button("取消", role: .cancel) {}
            Button("确认刷新一次") { run(refresh: true) }
        } message: { Text("只连接 auth.openai.com；可能轮换刷新令牌。不会自动重试或发送翻译。") }
        .onDisappear { operation?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in operation?.cancel() }
    }
    private func run(refresh: Bool) {
        operation = Task { @MainActor in
            defer { operation = nil }
            do {
                if refresh {
                    try await CodexImportedClient.shared.refresh(provider, confirmed: true)
                    status = "刷新响应已安全存储；未验证推理可用。"
                } else {
                    let models = try await CodexImportedClient.shared.models(provider, confirmed: true)
                    try Task.checkCancellation(); provider.models = models; store.update(provider)
                    status = "已收到 \(models.count) 个可展示模型；不等于翻译请求已通过。"
                }
            } catch is CancellationError { status = "已取消；不会自动重试。若刷新已在服务器发生，请重新导入最新凭据。" }
            catch { status = "请求未通过，请查看统一安全诊断；不会显示服务端原始错误、自动重试或切换服务。" }
        }
    }
}
#endif
