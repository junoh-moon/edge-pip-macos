import AppKit

final class AppUpdater: NSObject {
    private let automatic = NSMenuItem()
    private let check = NSMenuItem()
    private var timer: Timer?
    private var checking = false
    private var staged: ReleaseUpdate.Staged?
    private var approvedIdentityChange: URL?
    private var launchPending: (ReleaseUpdate.Staged, ReleaseUpdate.Staged.Exchange)?
    var relaunching: Bool { launchPending != nil }
    private var suspendLink: (Bool) -> Void = { _ in }
    private var manual = false
    private var showCheckResult = false
    private var idle: () -> Bool = { false }
    private let preference = "automaticReleaseUpdates"
    var isAvailable: Bool { Bundle.main.object(forInfoDictionaryKey: "EdgePiPReleaseBuild") as? Bool == true }

    func start(menu: NSMenu, idle: @escaping () -> Bool, suspendLink: @escaping (Bool) -> Void) {
        guard isAvailable else { return }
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
        guard automatic.state == .on, !checking else { return }
        if let staged, requiresApproval(staged) {
            staged.discard()
            self.staged = nil
        }
        beginCheck()
    }

    @objc private func checkNow() {
        guard !relaunching else { return }
        manual = true
        if let staged, requiresApproval(staged) {
            confirmIdentityChange(for: staged)
            return
        }
        beginCheck()
    }

    func checkFromAbout() {
        guard !relaunching else { return }
        showCheckResult = true
        checkNow()
    }

    private func beginCheck() {
        if staged != nil {
            installIfIdle()
            if staged != nil { reportCheck("PiP가 종료되면 업데이트합니다.") }
            if relaunching { showCheckResult = false }
            return
        }
        guard !checking, !relaunching else { return }
        checking = true
        check.title = "업데이트 확인 중…"
        check.toolTip = nil
        let installed = Bundle.main.bundleURL
        Task { @MainActor in
            defer {
                checking = false
                if staged == nil { manual = false }
            }
            do {
                let result = try await ReleaseUpdate.prepare(for: installed)
                if automatic.state == .off && !manual { result?.discard() }
                else { staged = result }
                if let staged, requiresApproval(staged) {
                    check.title = "권한 재승인이 필요한 업데이트…"
                    if manual { confirmIdentityChange(for: staged) }
                    return
                }
                check.title = staged == nil ? "최신 버전 · 다시 확인…" : "PiP 종료 후 업데이트 예정"
                if staged == nil { reportCheck("현재 최신 버전을 사용 중입니다.") }
                installIfIdle()
                if staged != nil { reportCheck("PiP가 종료되면 업데이트합니다.") }
                if relaunching { showCheckResult = false }
            } catch { showError(error) }
        }
    }

    private func requiresApproval(_ staged: ReleaseUpdate.Staged) -> Bool {
        !staged.matchesInstalledIdentity && approvedIdentityChange != staged.directory
    }

    private func confirmIdentityChange(for staged: ReleaseUpdate.Staged) {
        showCheckResult = false
        let alert = NSAlert()
        alert.messageText = "Edge PiP 업데이트 설치"
        alert.informativeText = ReleaseUpdate.Failure.differentSigningIdentity.localizedDescription
        alert.addButton(withTitle: "나중에")
        alert.addButton(withTitle: "업데이트 설치")
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        guard self.staged?.directory == staged.directory else { return }
        guard response == .alertSecondButtonReturn else {
            staged.discard()
            self.staged = nil
            manual = false
            check.title = "지금 업데이트 확인…"
            return
        }
        approvedIdentityChange = staged.directory
        check.title = "PiP 종료 후 업데이트 예정"
        installIfIdle()
    }

    // Keep the current process and its bundle until LaunchServices accepts the
    // new instance. Release the relay first so the new app can bind its socket.
    func installIfIdle() {
        guard let staged, !relaunching, !requiresApproval(staged), idle() else { return }
        self.staged = nil
        let acceptingPermissionChange = approvedIdentityChange == staged.directory
        approvedIdentityChange = nil
        let app = Bundle.main.bundleURL
        do {
            launchPending = (staged, try staged.swap(with: app, acceptingPermissionChange: acceptingPermissionChange))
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
        reportCheck(error.localizedDescription)
    }

    private func reportCheck(_ text: String) {
        guard showCheckResult else { return }
        showCheckResult = false
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = "Edge PiP 업데이트"
            alert.informativeText = text
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    func stop() {
        recoverLaunch(ReleaseUpdate.Failure.verification)
        timer?.invalidate()
        staged?.discard()
        staged = nil
    }
}
