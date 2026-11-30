import AppKit
import ApplicationServices

enum BrowserSetup {
    private static var installing = false
    private static let stores = ExtensionStores(
        edgeID: Bundle.main.object(forInfoDictionaryKey: "EdgePiPEdgeStoreID") as? String,
        chromeID: Bundle.main.object(forInfoDictionaryKey: "EdgePiPChromeStoreID") as? String
    )
    static var installed: [(browser: SupportedBrowser, app: URL)] {
        SupportedBrowser.allCases.compactMap { browser in
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.rawValue) else { return nil }
            return (browser, app)
        }
    }

    static func register(_ browser: SupportedBrowser) throws -> Bool {
        let extensionIDs = stores.allowedIDs(for: browser, bundled: try bundledID())
        return try NativeHostSetup.register(app: Bundle.main.bundleURL, home: FileManager.default.homeDirectoryForCurrentUser,
                                            browser: browser, extensionIDs: extensionIDs)
    }

    private static func bundledID() throws -> String {
        guard let file = Bundle.main.url(forResource: "extension-id", withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func show() throws {
        guard !installing else { return }
        NSApp.activate(ignoringOtherApps: true)
        let browsers = installed
        guard !browsers.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "지원하는 브라우저를 설치하십시오"
            alert.informativeText = "Edge, Chrome, Chromium 또는 Brave를 설치한 뒤 메뉴 막대에서 확장 설정을 다시 여십시오."
            alert.runModal()
            return
        }
        let target: (browser: SupportedBrowser, app: URL)
        if browsers.count == 1 {
            target = browsers[0]
        } else {
            let picker = NSPopUpButton()
            picker.addItems(withTitles: browsers.map { $0.browser.name })
            picker.selectItem(at: 0)
            picker.sizeToFit()
            let choice = NSAlert()
            choice.messageText = "PiP 확장을 설치할 브라우저를 선택하십시오"
            choice.accessoryView = picker
            choice.addButton(withTitle: "설치")
            choice.addButton(withTitle: "나중에")
            guard choice.runModal() == .alertFirstButtonReturn else { return }
            target = browsers[picker.indexOfSelectedItem]
        }

        let title = "\(target.browser.name)에서 PiP 확장 설치"
        let store = stores.page(for: target.browser)
        if browsers.count == 1 || store != nil {
            let choice = NSAlert()
            choice.messageText = title
            choice.informativeText = "브라우저를 열고 앱에 포함된 Edge PiP Controls를 설치합니다."
            choice.addButton(withTitle: "설치")
            if store != nil { choice.addButton(withTitle: "스토어에서 열기") }
            choice.addButton(withTitle: "나중에")
            switch choice.runModal() {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn:
                guard let store else { return }
                _ = try register(target.browser)
                open(store, in: target.app)
                return
            default: return
            }
        }

        _ = try register(target.browser)
        guard let resources = Bundle.main.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        let folder = resources.appendingPathComponent("EdgePiPControls", isDirectory: true)
        guard FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("manifest.json").path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let ids = stores.allowedIDs(for: target.browser, bundled: try bundledID())
        let page = target.browser.extensionsPage
        installing = true
        open(page, in: target.app) { browser in
            guard let browser else { installing = false; return }
            guard browser.bundleIdentifier == target.browser.rawValue else {
                installing = false
                showManualInstructions(folder: folder, title: title)
                return
            }
            guard AXIsProcessTrusted() else {
                installing = false
                showManualInstructions(folder: folder, title: title)
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let result = BrowserExtensionInstaller(pid: browser.processIdentifier, page: page,
                                                       folder: folder, extensionIDs: ids).install()
                DispatchQueue.main.async {
                    installing = false
                    switch result {
                    case .installed:
                        break
                    case .existingNeedsAttention:
                        let alert = NSAlert()
                        alert.messageText = "Edge PiP Controls가 이미 설치되어 있습니다"
                        alert.informativeText = "브라우저의 확장 목록에서 Edge PiP Controls가 꺼져 있으면 켜십시오."
                        NSApp.activate(ignoringOtherApps: true)
                        alert.runModal()
                    case .chooseFolder:
                        showManualInstructions(folder: folder, title: title, pickerOpen: true)
                    case .manual:
                        showManualInstructions(folder: folder, title: title)
                    }
                }
            }
        }
    }

    private static func showManualInstructions(folder: URL, title: String, pickerOpen: Bool = false) {
        let alert = NSAlert()
        alert.messageText = title
        let chooseFolder = "Finder에 표시된 EdgePiPControls 폴더를 브라우저의 선택 창으로 끌어넣고 ‘선택’ 또는 ‘열기’를 누르십시오."
        alert.informativeText = pickerOpen ? chooseFolder :
            "브라우저에서 개발자 모드(Developer mode)를 켜고 ‘압축 풀린 확장 로드’(Load unpacked)를 누르십시오.\n" + chooseFolder
        alert.addButton(withTitle: "폴더 표시")
        alert.addButton(withTitle: "닫기")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
    }

    private static func open(_ page: URL, in app: URL, completion: @escaping (NSRunningApplication?) -> Void = { _ in }) {
        NSWorkspace.shared.open([page], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { browser, error in
            DispatchQueue.main.async {
                guard error != nil || browser == nil else { completion(browser); return }
                completion(nil)
                let alert = NSAlert()
                alert.messageText = "브라우저에서 다음 주소를 여십시오"
                alert.informativeText = page.absoluteString
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
    }
}
