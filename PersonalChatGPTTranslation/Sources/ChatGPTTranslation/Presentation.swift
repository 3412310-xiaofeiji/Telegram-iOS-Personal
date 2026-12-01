#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct NativeSignInSheet: UIViewControllerRepresentable {
    let authorization: ChatGPTAuthorization
    let finished: (Result<AccountSummary, Error>) -> Void
    func makeUIViewController(context: Context) -> SignInHost { SignInHost(authorization: authorization, finished: finished) }
    func updateUIViewController(_ uiViewController: SignInHost, context: Context) {}
    static func dismantleUIViewController(_ controller: SignInHost, coordinator: ()) { controller.stop() }
}

private final class SignInHost: UIViewController {
    let driver: ChatGPTSignInController
    let finished: (Result<AccountSummary, Error>) -> Void
    var task: Task<Void, Never>?
    var started = false
    init(authorization: ChatGPTAuthorization, finished: @escaping (Result<AccountSummary, Error>) -> Void) {
        driver = ChatGPTSignInController(authorization: authorization); self.finished = finished
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() { super.viewDidLoad(); view.backgroundColor = .systemBackground }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }; started = true
        task = Task { @MainActor in
            defer { task = nil }
            do { finished(.success(try await driver.signIn(from: self, appName: "小飞机"))) }
            catch { finished(.failure(error)) }
        }
    }
    func stop() { task?.cancel(); driver.cancel() }
}

private func safeSIWCMessage(_ error: Error) -> String {
    if error is SIWCResponseLimitError { return "响应超过安全上限；未采用部分结果。请复制安全诊断查看 HTTP、内容类型与字节计数。" }
    if error is CancellationError { return "请求已取消。" }
    switch error as? SIWCError {
    case .cancelled: return "授权或请求已取消；请在本页安全诊断查看取消阶段。"
    case .backgroundCancelled: return "App 切到后台，已按隐私规则取消当前操作。请保持小飞机前台重新发起，未放宽后台权限。"
    case .authorizationUserCancelled: return "已关闭 Safari 授权页；未继续交换凭据。请重新发起授权。"
    case .denied: return "未授予授权；未发送翻译请求。"
    case .planPermissionRequired: return "此授权未包含 ChatGPT 计划使用权限，请重新授权或在 ChatGPT 设置检查资格。"
    case .http(401): return "授权已失效，请重新登录。"
    case .http(403): return "帐号或工作区不允许此请求，请检查 ChatGPT 权限。"
    case .http(404), .http(405), .http(501): return "此帐号授权的接口不可用或不受支持；不会改用 Cookie 私有接口或付费 API。"
    case .protocolViolation: return "服务器模型/响应结构不受支持，未把 API 模型目录当作 ChatGPT 计划资格。请复制安全诊断排查。"
    case .http(429): return "已达到使用限额；不会自动重试或切换付费 API。"
    case .refreshPolicyUnknown: return "服务器返回的刷新时间格式尚未公开支持；为避免提前刷新，已阻止自动续期。请重新使用 ChatGPT 登录。"
    case .signedOut: return "请先使用 ChatGPT 登录。"
    case .invalidToken, .identityChanged: return "身份验证失败；未保存新凭据，请重新登录。"
    case .keychain: return "无法访问设备钥匙串；请解锁设备后重试。"
    case .invalidModel: return "所选模型当前不可用，请刷新模型列表。"
    case .blockedText: return "受保护、秘密、阅后即焚、空白或过长内容不能外发。"
    case .tooLarge: return "响应超过安全上限；未采用部分结果。"
    case .failed, .incomplete, .interrupted: return "翻译未完整完成；未采用部分结果，也未自动重试。"
    case .loopbackUnavailable: return "设备无法建立本机授权回调；未改用其他授权协议。"
    case .browserUnavailable: return "请回到前台并关闭其他弹窗后重试。"
    default: return "操作失败，请手动重试；不会切换到 API Key 或其他服务。"
    }
}

public struct ChatGPTTranslationSettingsView: View {
    private let authorization: ChatGPTAuthorization
    @AppStorage("personalSIWC.enabled") private var enabled = false
    @AppStorage("personalSIWC.model") private var model = ""
    @State private var account: AccountSummary?
    @State private var models: [ChatGPTModel] = []
    @State private var showSignIn = false
    @State private var status = ""
    @State private var busy = false
    @State private var modelTask: Task<Void, Never>?
    public init(authorization: ChatGPTAuthorization = ChatGPTServices.authorization) { self.authorization = authorization }
    public var body: some View {
        Form {
            Section(header: Text("ChatGPT 官方授权")) {
                Text(account == nil ? "尚未连接 ChatGPT" : "ChatGPT 帐号已验证（设备本地保存）")
                Button("使用 ChatGPT 继续") { enabled = false; model = ""; models = []; showSignIn = true }.disabled(busy || showSignIn)
                Text("实验性官方 OAuth，供用户主动测试；尚未完成真机登录验证。将在系统 Safari 页面登录并授权，不填写 API Key，不读取网站 Cookie；保持 App 前台，退后台即取消。ChatGPT Plus 不保证具有此接口资格。")
                if let account = account, !account.hasPlanPermission {
                    Text("身份已验证，但授权没有 ChatGPT 计划使用权限。订阅身份不等于拥有此接口资格。")
                }
                Toggle("启用手动 ChatGPT 翻译", isOn: $enabled).disabled(account?.hasPlanPermission != true)
                Button("退出 ChatGPT", role: .destructive) {
                    busy = true; enabled = false
                    Task { @MainActor in
                        defer { busy = false }
                        do {
                            let confirmed = try await authorization.signOut()
                            account = nil; models = []; model = ""
                            status = confirmed ? "已清除本地凭据，并确认会话撤销响应。" : "已清除本地凭据，但远程撤销未确认；请在 ChatGPT 设置中断开此 App。"
                        } catch { status = safeSIWCMessage(error) }
                    }
                }.disabled(busy || account == nil)
            }
            Section(header: Text("ChatGPT 可用模型")) {
                Button("刷新此帐号的模型列表") { modelTask = Task { await refreshModels() } }.disabled(busy || account?.hasPlanPermission != true)
                Picker("翻译模型", selection: $model) {
                    Text("请选择").tag("")
                    ForEach(models, id: \.slug) { Text($0.displayName).tag($0.slug) }
                }
            }
            Section {
                Text("仅在手动选择文本、预览并逐次确认后才外发。请求使用官方 Responses 接口，store=false；这不保证服务端零保留。只使用本帐号允许的模型和额度，可能消耗 ChatGPT 计划/额度。不会静默改走按量收费 API Key。")
                Link("打开 ChatGPT 设置检查权限和用量", destination: URL(string: "https://chatgpt.com/#settings")!)
            }
            Section(header: Text("安全诊断（本机内存）")) {
                NavigationLink("查看 / 复制 / 导出安全诊断") {
                    ChatGPTDiagnosticsView(diagnostics: authorization.diagnostics)
                }
                Text("仅记录阶段、安全错误码、HTTP 状态及模型数量。不会记录授权码、令牌、Cookie、API Key、帐号身份或聊天文本。重启或手动清空即丢弃；导出需您主动操作。")
            }
            if !status.isEmpty { Text(status) }
        }
        .navigationTitle("ChatGPT 翻译")
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            if busy, modelTask != nil {
                authorization.diagnostics.record(.modelsCancelledBackground)
                modelTask?.cancel(); status = "切到后台，已取消模型请求；请保持前台后手动刷新。"
            }
        }
        .onDisappear {
            if modelTask != nil { authorization.diagnostics.record(.modelsCancelledView); modelTask?.cancel() }
        }
        .task { do { account = try await authorization.account() } catch { status = safeSIWCMessage(error) } }
        .sheet(isPresented: $showSignIn) {
            NativeSignInSheet(authorization: authorization) { result in
                showSignIn = false
                switch result {
                case let .success(summary): account = summary; status = summary.hasPlanPermission ? "官方授权验证通过，请选择可用模型。" : "仅身份授权通过；没有计划使用权限。"
                case let .failure(error): status = safeSIWCMessage(error)
                }
            }
        }
    }
    @MainActor private func refreshModels() async {
        guard !busy, UIApplication.shared.applicationState == .active else { return }
        busy = true; defer { busy = false; modelTask = nil }
        do {
            let fetched = try await ChatGPTTranslator(authorization: authorization).models()
            try Task.checkCancellation()
            guard UIApplication.shared.applicationState == .active else { throw SIWCError.backgroundCancelled }
            models = fetched
            if !models.contains(where: { $0.slug == model }) { model = "" }
            status = models.isEmpty ? "此帐号当前没有可显示模型。" : "模型列表已更新。"
        } catch {
            models = []; model = ""; enabled = false
            if UIApplication.shared.applicationState != .active { status = safeSIWCMessage(SIWCError.backgroundCancelled) }
            else { status = safeSIWCMessage(error) }
        }
    }
}

private struct SafeDiagnosticDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(data: configuration.file.regularFileContents ?? Data(), encoding: .utf8) ?? ""
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

// Shared by both translation packages; keep one sanitized snapshot/Files export implementation.
public struct ChatGPTDiagnosticsView: View {
    let diagnostics: SIWCDiagnostics
    var additionalReport = ""
    public init(diagnostics: SIWCDiagnostics, additionalReport: String = "") {
        self.diagnostics = diagnostics
        self.additionalReport = additionalReport
    }
    private func snapshot() -> String { diagnostics.snapshot() + (additionalReport.isEmpty ? "" : "\n\n" + additionalReport) }
    @State private var text = ""
    @State private var exporting = false
    @State private var document = SafeDiagnosticDocument(text: "")
    @State private var notice = ""
    public var body: some View {
        VStack(alignment: .leading) {
            Text("自动记录本 App 受控模块：最近 160 条事件及 24 条错误摘要，重启即清除。不保证捕获崩溃，不收集原始日志。不自动上传；导出时在“文件”中选择位置。")
            HStack {
                Button("刷新") { text = snapshot() }
                Button("复制") { text = snapshot(); UIPasteboard.general.string = text; notice = "已复制安全诊断（剪贴板可能被其他 App 读取）。" }
                Button("导出到文件") { text = snapshot(); document = SafeDiagnosticDocument(text: text); exporting = true }
                Button("清空", role: .destructive) { diagnostics.clear(); text = snapshot(); notice = "已清空本机内存诊断；已复制或导出的副本需自行删除。" }
            }
            if !notice.isEmpty { Text(notice) }
            ScrollView { Text(text).font(.system(.caption, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .padding()
        .navigationTitle("翻译与本人消息批删诊断")
        .onAppear { text = snapshot() }
        .fileExporter(isPresented: $exporting, document: document, contentType: .plainText,
                      defaultFilename: "current-chat-safe-diagnostics") { result in
            switch result {
            case .success: notice = "安全诊断已导出。"
            case .failure: notice = "导出未完成或已取消；没有自动上传。"
            }
        }
    }
}

private struct ChatGPTDiagnosticsRoot: View {
    var additionalReport = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationView {
            ChatGPTDiagnosticsView(diagnostics: ChatGPTServices.authorization.diagnostics, additionalReport: additionalReport)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
    }
}

private struct ChatGPTSettingsRoot: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationView {
            ChatGPTTranslationSettingsView()
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
    }
}

@MainActor public enum ChatGPTTranslationPresentation {
    public static func diagnosticsController(additionalReport: String = "") -> UIViewController {
        UIHostingController(rootView: ChatGPTDiagnosticsRoot(additionalReport: additionalReport))
    }
    public static func settingsController() -> UIViewController {
        UIHostingController(rootView: ChatGPTSettingsRoot())
    }
    public static func controller(for input: ChatGPTTranslationInput,
                                  authorization: ChatGPTAuthorization = ChatGPTServices.authorization) -> UIViewController? {
        guard (try? input.validate()) != nil else { return nil }
        return UIHostingController(rootView: NavigationView { ChatGPTTranslationView(input: input, authorization: authorization) })
    }
}

private struct ChatGPTTranslationView: View {
    let input: ChatGPTTranslationInput
    let authorization: ChatGPTAuthorization
    @AppStorage("personalSIWC.enabled") private var enabled = false
    @AppStorage("personalSIWC.model") private var model = ""
    @AppStorage("personalSIWC.target") private var target = "zh-Hans"
    @State private var result = ""
    @State private var status = ""
    @State private var task: Task<Void, Never>?
    @State private var showConfirmation = false
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Form {
            Section(header: Text("仅发送此段选中文本")) { Text(input.text).textSelection(.enabled) }
            Section(header: Text("ChatGPT 官方服务")) {
                Text("api.openai.com · \(model.isEmpty ? "请先选择模型" : model)")
                Picker("目标语言", selection: $target) {
                    Text("简体中文").tag("zh-Hans"); Text("繁體中文").tag("zh-Hant")
                    Text("English").tag("en"); Text("日本語").tag("ja"); Text("한국어").tag("ko")
                }
                NavigationLink("ChatGPT 授权与模型设置") { ChatGPTTranslationSettingsView(authorization: authorization) }
                Button("预览并确认发送…") { showConfirmation = true }.disabled(!enabled || model.isEmpty || busy)
                if busy { Button("取消请求") { task?.cancel() } }
            }
            if !status.isEmpty { Text(status) }
            if !result.isEmpty { Section(header: Text("完整翻译")) { Text(result).textSelection(.enabled) } }
        }
        .navigationTitle("ChatGPT 翻译")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { task?.cancel(); dismiss() } } }
        .alert("将选中文本发送给 OpenAI？", isPresented: $showConfirmation) {
            Button("取消", role: .cancel) {}
            Button("发送此段文本") { start() }
        } message: { Text("仅外发本页显示的文本，不含聊天历史。使用 ChatGPT 可用计划/额度；不会转用付费 API Key。服务端隐私政策适用。") }
        .onDisappear { task?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            if busy { authorization.diagnostics.record(.translationCancelledBackground); task?.cancel() }
        }
    }
    @MainActor private func start() {
        guard enabled, !busy, UIApplication.shared.applicationState == .active else { return }
        result = ""; status = ""; busy = true
        let capturedModel = model, capturedTarget = target
        task = Task { @MainActor in
            defer { busy = false; task = nil }
            do {
                let translated = try await ChatGPTTranslator(authorization: authorization).translate(input, targetLanguage: capturedTarget, modelSlug: capturedModel, confirmed: true)
                try Task.checkCancellation(); result = translated
            } catch { status = safeSIWCMessage(error) }
        }
    }
}
#endif
