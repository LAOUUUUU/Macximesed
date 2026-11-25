import AppKit
import MacxCore

/// The last app you were in that isn't Macximesed, so "Why it's slow" doesn't call the game you just left a
/// background hog because you clicked over to look at this window.
@MainActor
final class FrontApp {
    static let shared = FrontApp()
    private(set) var lastPath: String?
    private var observer: NSObjectProtocol?

    private init() {
        note(NSWorkspace.shared.frontmostApplication)
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { FrontApp.shared.note(app) }
        }
    }

    private func note(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != getpid(), let url = app.bundleURL else { return }
        lastPath = url.path
    }

    enum QuitResult { case asked, refused, notRunning }

    /// An ordinary quit (the app can save its work), never a force quit. A helper's own app is asked when the
    /// helper isn't registered as a running app (`SlowdownAdvisor.quitTargets`).
    static func quit(appAt path: String) -> QuitResult {
        let running = NSWorkspace.shared.runningApplications.filter { $0.processIdentifier != getpid() }
        let targets = Set(SlowdownAdvisor.quitTargets(for: path, running: running.compactMap { $0.bundleURL?.path }))
        let apps = running.filter { $0.bundleURL.map { targets.contains($0.path) } ?? false }
        guard !apps.isEmpty else { return .notRunning }
        return apps.map { $0.terminate() }.contains(true) ? .asked : .refused
    }
}
