#if os(iOS)
import UIKit
import SafariServices

/// System Safari UI kept over the foreground app, with a real loopback listener.
/// Not ASWebAuthenticationSession.Callback.http: Apple exposes no such API.
/// Physical-device validation of Safari's loopback routing is a release gate; see INTEGRATION.md.
@MainActor
public final class ChatGPTSignInController: NSObject, SFSafariViewControllerDelegate {
    private let authorization: ChatGPTAuthorization
    private var listener: LoopbackCallback?
    private var safari: SFSafariViewController?
    private var busy = false
    private var cancelled = false
    private var attemptID = UUID()
    private var exchange: Task<AccountSummary, Error>?
    public init(authorization: ChatGPTAuthorization) { self.authorization = authorization }
    public func signIn(from presenter: UIViewController, appName: String) async throws -> AccountSummary {
        guard !busy else { throw SIWCError.busy }
        guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil,
              UIApplication.shared.applicationState == .active else { throw SIWCError.browserUnavailable }
        busy = true; cancelled = false
        let attempt = UUID(); attemptID = attempt
        let callback = LoopbackCallback(); listener = callback
        // A suspended iOS app cannot promise its listener will continue running.
        let observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main) { [weak self] _ in Task { @MainActor in
                guard self?.attemptID == attempt else { return }; self?.cancel()
            } }
        defer {
            NotificationCenter.default.removeObserver(observer)
            callback.cancel(); safari?.dismiss(animated: true); safari = nil; listener = nil; busy = false
        }
        do {
            return try await withTaskCancellationHandler(operation: {
                let redirect = try await callback.start()
                let url = try await authorization.beginAuthorization(redirectURI: redirect, appName: appName)
                try Task.checkCancellation()
                guard !cancelled, UIApplication.shared.applicationState == .active else { throw SIWCError.cancelled }
                let browser = SFSafariViewController(url: url)
                browser.delegate = self; browser.modalPresentationStyle = .fullScreen
                safari = browser; presenter.present(browser, animated: true)
                let result = try await callback.callback()
                try Task.checkCancellation()
                browser.dismiss(animated: true); safari = nil
                guard !cancelled else { throw SIWCError.cancelled }
                let task = Task { try await authorization.completeAuthorization(callback: result) }
                exchange = task
                defer { exchange = nil }
                return try await task.value
            }, onCancel: { Task { @MainActor in
                guard self.attemptID == attempt else { return }; self.cancel()
            } })
        } catch {
            await authorization.cancelAuthorization()
            throw error
        }
    }
    public func cancel() {
        cancelled = true; exchange?.cancel()
        listener?.cancel(); safari?.dismiss(animated: true)
        // signIn's catch awaits actor cancellation before clearing busy.
        // Never enqueue an untracked actor cancellation that could erase a later attempt.
    }
    public nonisolated func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        let identity = ObjectIdentifier(controller)
        Task { @MainActor [weak self] in
            guard let self = self, let current = self.safari, ObjectIdentifier(current) == identity else { return }
            self.cancel()
        }
    }
}
#endif
