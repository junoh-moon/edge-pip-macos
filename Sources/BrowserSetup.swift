import AppKit

enum BrowserSetup {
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
        guard let file = Bundle.main.url(forResource: "extension-id", withExtension: nil) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let bundledID = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let extensionIDs = stores.allowedIDs(for: browser, bundled: bundledID)
        return try NativeHostSetup.register(app: Bundle.main.bundleURL, home: FileManager.default.homeDirectoryForCurrentUser,
                                            browser: browser, extensionIDs: extensionIDs)
    }

    static func show() throws {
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
            choice.addButton(withTitle: "계속")
            choice.addButton(withTitle: "나중에")
            guard choice.runModal() == .alertFirstButtonReturn else { return }
            target = browsers[picker.indexOfSelectedItem]
        }

        let title = "\(target.browser.name)에서 PiP 확장 설치"
        if let store = stores.page(for: target.browser) {
            let choice = NSAlert()
            choice.messageText = title
            choice.informativeText = "스토어에서 확장 추가를 승인하십시오. 이전에 설치한 Edge PiP Controls가 있으면 한 개만 켜 두십시오."
            choice.addButton(withTitle: "스토어에서 열기")
            choice.addButton(withTitle: "폴더로 설치…")
            choice.addButton(withTitle: "나중에")
            switch choice.runModal() {
            case .alertFirstButtonReturn:
                _ = try register(target.browser)
                open(store, in: target.app)
                return
            case .alertSecondButtonReturn: break
            default: return
            }
        }

        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = """
        1. 개발자 모드(Developer mode)를 켜고 ‘압축 풀린 확장 로드’(Load unpacked)를 누르십시오.
        2. Finder에 표시된 EdgePiPControls 폴더를 폴더 선택 창으로 끌어넣으십시오.
        3. ‘선택’(Select Folder) 또는 ‘열기’(Open)를 누르십시오.
        """
        alert.addButton(withTitle: "폴더 표시 및 브라우저 열기")
        alert.addButton(withTitle: "나중에")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        _ = try register(target.browser)
        guard let resources = Bundle.main.resourceURL else { throw CocoaError(.fileNoSuchFile) }
        let folder = resources.appendingPathComponent("EdgePiPControls", isDirectory: true)
        guard FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("manifest.json").path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
        open(target.browser.extensionsPage, in: target.app)
    }

    private static func open(_ page: URL, in app: URL) {
        NSWorkspace.shared.open([page], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard error != nil else { return }
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = "브라우저에서 다음 주소를 여십시오"
                alert.informativeText = page.absoluteString
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
    }
}
