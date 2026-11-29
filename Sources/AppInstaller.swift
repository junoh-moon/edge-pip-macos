import AppKit
import Darwin

enum AppInstaller {
    private static let identifier = "local.edgepip.companion"
    private static let appName = "Edge PiP.app"

    enum Failure: LocalizedError {
        case appRunning, destinationOccupied, launchFailed, backupKept(URL)

        var errorDescription: String? {
            switch self {
            case .appRunning: return "메뉴 막대에서 실행 중인 Edge PiP를 종료한 뒤 다시 시도하십시오."
            case .destinationOccupied: return "응용 프로그램 폴더에 같은 이름의 다른 항목이 있습니다."
            case .launchFailed: return "설치한 Edge PiP를 열 수 없습니다."
            case .backupKept(let path): return "기존 앱의 보관 위치입니다.\n\(path.path)"
            }
        }
    }

    static func needsInstallation(_ app: URL) -> Bool {
        (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
            || app.pathComponents.contains("AppTranslocation")
    }

    static func destination(home: URL, shared: URL) throws -> URL {
        let fileManager = FileManager.default
        let personal = home.appendingPathComponent("Applications", isDirectory: true)
        let sharedApp = shared.appendingPathComponent(appName)
        let personalApp = personal.appendingPathComponent(appName)
        if fileManager.fileExists(atPath: sharedApp.path) { return sharedApp }
        if fileManager.fileExists(atPath: personalApp.path) { return personalApp }
        if fileManager.isWritableFile(atPath: shared.path) { return sharedApp }
        try fileManager.createDirectory(at: personal, withIntermediateDirectories: true)
        return personalApp
    }

    struct Installation {
        let app: URL
        let newlyInstalled: Bool
        let backup: (ReleaseUpdate.Staged, ReleaseUpdate.Staged.Exchange)?

        func finish(launched: Bool) throws {
            guard let (staged, receipt) = backup else { return }
            if !launched {
                do { try staged.restore(receipt, at: app) }
                catch { throw Failure.backupKept(staged.app) }
            }
            staged.discard()
        }
    }

    static func install(from original: URL, to target: URL, acceptingPermissionChange: Bool = false,
                        appIsRunning: () -> Bool) throws -> Installation {
        let fileManager = FileManager.default
        let incomingVersion = try ReleaseUpdate.version(of: original)
        let directory = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                            appropriateFor: target.deletingLastPathComponent(), create: true)
        var retainingBackup = false
        defer { if !retainingBackup { try? fileManager.removeItem(at: directory) } }
        let copy = directory.appendingPathComponent(appName)
        try fileManager.copyItem(at: original, to: copy)
        try ReleaseUpdate.command("/usr/bin/codesign", ["--verify", "--deep", "--strict", copy.path])

        return try ReleaseUpdate.withBundleLock(at: target) {
            if fileManager.fileExists(atPath: target.path) {
                let info = target.appendingPathComponent("Contents/Info.plist")
                guard try target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
                      let data = try? Data(contentsOf: info),
                      let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                      plist["CFBundleIdentifier"] as? String == identifier,
                      let existing = plist["CFBundleShortVersionString"] as? String else {
                    throw Failure.destinationOccupied
                }
                if existing.compare(incomingVersion, options: .numeric) != .orderedAscending {
                    try ReleaseUpdate.command("/usr/bin/codesign", ["--verify", "--deep", "--strict", target.path])
                    return Installation(app: target, newlyInstalled: false, backup: nil)
                }
                guard !appIsRunning() else { throw Failure.appRunning }
                try ReleaseUpdate.preserveLocalIdentity(from: target, on: copy)
                guard acceptingPermissionChange || ReleaseUpdate.signingIdentityMatches(target, copy) else {
                    throw ReleaseUpdate.Failure.differentSigningIdentity
                }
                let stage = ReleaseUpdate.Staged(directory: directory, installedVersion: existing)
                let receipt = try ReleaseUpdate.Staged.Exchange(old: ReleaseUpdate.inode(of: target),
                                                                 new: ReleaseUpdate.inode(of: copy))
                try ReleaseUpdate.rename(copy, to: target, flags: UInt32(RENAME_SWAP))
                retainingBackup = true
                return Installation(app: target, newlyInstalled: true, backup: (stage, receipt))
            }
            guard !appIsRunning() else { throw Failure.appRunning }
            try ReleaseUpdate.rename(copy, to: target, flags: UInt32(RENAME_EXCL))
            return Installation(app: target, newlyInstalled: true, backup: nil)
        }
    }

    static func show(from original: URL) {
        let alert = NSAlert()
        alert.messageText = "Edge PiP 설치"
        alert.informativeText = "응용 프로그램 폴더에 설치하고 브라우저 확장 설정을 엽니다."
        alert.addButton(withTitle: "설치")
        alert.addButton(withTitle: "종료")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { NSApp.terminate(nil); return }
        do {
            let target = try destination(home: FileManager.default.homeDirectoryForCurrentUser,
                                         shared: URL(fileURLWithPath: "/Applications"))
            let isRunning = {
                NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                    .contains { $0.processIdentifier != getpid() && !$0.isTerminated }
            }
            let installation: Installation
            do {
                installation = try install(from: original, to: target, appIsRunning: isRunning)
            } catch ReleaseUpdate.Failure.differentSigningIdentity {
                let warning = NSAlert()
                warning.messageText = "기존 Edge PiP 교체"
                warning.informativeText = ReleaseUpdate.Failure.differentSigningIdentity.localizedDescription
                warning.addButton(withTitle: "취소")
                warning.addButton(withTitle: "계속 설치")
                guard warning.runModal() == .alertSecondButtonReturn else { NSApp.terminate(nil); return }
                installation = try install(from: original, to: target, acceptingPermissionChange: true, appIsRunning: isRunning)
            }
            let options = NSWorkspace.OpenConfiguration()
            options.arguments = ["--browser-setup"]
            options.createsNewApplicationInstance = installation.newlyInstalled
            options.allowsRunningApplicationSubstitution = false
            NSWorkspace.shared.openApplication(at: installation.app, configuration: options) { running, error in
                DispatchQueue.main.async {
                    let actualPath = running?.bundleURL?.resolvingSymlinksInPath().path
                    let launched = error == nil && running?.isTerminated == false
                        && actualPath == installation.app.resolvingSymlinksInPath().path
                    do {
                        try installation.finish(launched: launched)
                        if !launched { show(error ?? Failure.launchFailed) }
                    } catch { show(error) }
                    NSApp.terminate(nil)
                }
            }
        } catch {
            show(error)
            NSApp.terminate(nil)
        }
    }

    private static func show(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.messageText = "Edge PiP 설치를 완료할 수 없습니다"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    static func showTranslocationError() {
        let alert = NSAlert()
        alert.messageText = "응용 프로그램 폴더에서 Edge PiP를 여십시오"
        alert.informativeText = "계속 이 메시지가 표시되면 Finder에서 DMG 안의 Edge PiP를 응용 프로그램 폴더로 직접 끌어놓으십시오."
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        NSApp.terminate(nil)
    }
}
