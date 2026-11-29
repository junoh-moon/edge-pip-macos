import AppKit

final class AppUpdater: NSObject {
    private let automatic = NSMenuItem()
    private let check = NSMenuItem()
    private var timer: Timer?
    private var checking = false
    private var staged: ReleaseUpdate.Staged?
    private var launchPending: (ReleaseUpdate.Staged, ReleaseUpdate.Staged.Exchange)?
    var relaunching: Bool { launchPending != nil }
    private var suspendLink: (Bool) -> Void = { _ in }
    private var manual = false
    private var idle: () -> Bool = { false }
    private let preference = "automaticReleaseUpdates"

    func start(menu: NSMenu, idle: @escaping () -> Bool, suspendLink: @escaping (Bool) -> Void) {
        guard Bundle.main.object(forInfoDictionaryKey: "EdgePiPReleaseBuild") as? Bool == true else { return }
        self.idle = idle
        self.suspendLink = suspendLink
        UserDefaults.standard.register(defaults: [preference: true])
        automatic.title = "자동 업데이트"
        automatic.state = UserDefaults.standard.bool(forKey: preference) ? .on : .off
        automatic.target = self
        automatic.action = #selector(toggle)
        menu.addItem(automatic)
        check.title = "지금 업데이트 확인…"
        check.target = self
        check.action = #selector(checkNow)
        menu.addItem(check)
        menu.addItem(.separator())
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scheduledCheck() }
        }
        scheduledCheck()
    }

    @objc private func toggle() {
        automatic.state = automatic.state == .on ? .off : .on
        UserDefaults.standard.set(automatic.state == .on, forKey: preference)
        if automatic.state == .off && !manual {
            staged?.discard()
            staged = nil
            check.title = "지금 업데이트 확인…"
        }
        scheduledCheck()
    }

    private func scheduledCheck() {
        if automatic.state == .on { beginCheck() }
    }

    @objc private func checkNow() {
        manual = true
        beginCheck()
    }

    private func beginCheck() {
        if staged != nil { installIfIdle(); return }
        guard !checking, !relaunching else { return }
        checking = true
        check.title = "업데이트 확인 중…"
        check.toolTip = nil
        let installed = Bundle.main.bundleURL
        Task { @MainActor in
            do {
                let result = try await ReleaseUpdate.prepare(for: installed)
                if automatic.state == .off && !manual { result?.discard() }
                else { staged = result }
                check.title = staged == nil ? "최신 버전 · 다시 확인…" : "PiP 종료 후 업데이트 예정"
                installIfIdle()
            } catch { showError(error) }
            checking = false
            if staged == nil { manual = false }
        }
    }

    // Keep the current process and its bundle until LaunchServices accepts the
    // new instance. Release the relay first so the new app can bind its socket.
    func installIfIdle() {
        guard let staged, !relaunching, idle() else { return }
        self.staged = nil
        let app = Bundle.main.bundleURL
        do {
            launchPending = (staged, try staged.swap(with: app))
        } catch {
            staged.discard()
            showError(error)
            manual = false
            return
        }
        suspendLink(true)
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        options.activates = false
        options.allowsRunningApplicationSubstitution = false
        NSWorkspace.shared.openApplication(at: app, configuration: options) { running, error in
            DispatchQueue.main.async {
                guard self.launchPending != nil else { return }
                if running?.isTerminated != false || error != nil {
                    self.recoverLaunch(error ?? ReleaseUpdate.Failure.verification)
                    self.suspendLink(false)
                } else {
                    self.launchPending = nil
                    staged.discard()
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private func recoverLaunch(_ error: Error) {
        guard let (staged, receipt) = launchPending else { return }
        launchPending = nil
        manual = false
        do {
            try staged.restore(receipt, at: Bundle.main.bundleURL)
            staged.discard()
            showError(error)
        } catch {
            // Leave the working backup intact if a concurrent installer changed the target.
            showError(error)
            check.toolTip = "기존 앱 보관 위치: " + staged.app.path
        }
    }

    private func showError(_ error: Error) {
        check.title = "업데이트 실패 · 다시 확인…"
        check.toolTip = error.localizedDescription
    }

    func stop() {
        recoverLaunch(ReleaseUpdate.Failure.verification)
        timer?.invalidate()
        staged?.discard()
        staged = nil
    }
}
