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
    public init(authorization: ChatGPTAuthorization) { self.authorization = authorization }
    public func signIn(from presenter: UIViewController, appName: String) async throws -> AccountSummary {
        guard !busy else { throw SIWCError.busy }
        guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil,
              UIApplication.shared.applicationState == .active else { throw SIWCError.browserUnavailable }
        busy = true
        let callback = LoopbackCallback(); listener = callback
        // A suspended iOS app cannot promise its listener will continue running.
        let observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.cancel() } }
        defer {
            NotificationCenter.default.removeObserver(observer)
            callback.cancel(); safari?.dismiss(animated: true); safari = nil; listener = nil; busy = false
        }
        do {
            return try await withTaskCancellationHandler(operation: {
                let redirect = try await callback.start()
                let url = try await authorization.beginAuthorization(redirectURI: redirect, appName: appName)
                try Task.checkCancellation()
                let browser = SFSafariViewController(url: url)
                browser.delegate = self; browser.modalPresentationStyle = .fullScreen
                safari = browser; presenter.present(browser, animated: true)
                let result = try await callback.callback()
                try Task.checkCancellation()
                browser.dismiss(animated: true); safari = nil
                return try await authorization.completeAuthorization(callback: result)
            }, onCancel: { Task { @MainActor in self.cancel() } })
        } catch {
            await authorization.cancelAuthorization()
            throw error
        }
    }
    public func cancel() {
        listener?.cancel(); safari?.dismiss(animated: true)
        Task { await authorization.cancelAuthorization() }
    }
    public func safariViewControllerDidFinish(_ controller: SFSafariViewController) { cancel() }
}
#endif
