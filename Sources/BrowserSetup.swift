import AppKit

enum BrowserSetup {
    private static let storeID = Bundle.main.object(forInfoDictionaryKey: "EdgePiPChromeStoreID") as? String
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
        let extensionIDs = storeID.flatMap { $0 == bundledID ? nil : [bundledID, $0] } ?? [bundledID]
        return try NativeHostSetup.register(app: Bundle.main.bundleURL, home: FileManager.default.homeDirectoryForCurrentUser,
                                            browser: browser, extensionIDs: extensionIDs)
    }

    static func show() throws {
        let alert = NSAlert()
        alert.messageText = "PiP 브라우저 확장 설치"
        NSApp.activate(ignoringOtherApps: true)
        let browsers = installed
        guard !browsers.isEmpty else {
            alert.informativeText = "Edge, Chrome, Chromium 또는 Brave를 설치한 뒤 메뉴 막대에서 확장 설정을 다시 여십시오."
            alert.runModal()
            return
        }
        let browserPicker = NSPopUpButton()
        browserPicker.addItems(withTitles: browsers.map { $0.browser.name })
        browserPicker.selectItem(at: 0)
        browserPicker.sizeToFit()
        if browsers.count == 1 { alert.messageText = "\(browsers[0].browser.name)에서 PiP 확장 설치" }
        else { alert.accessoryView = browserPicker }
        let store = storeID.flatMap { URL(string: "https://chromewebstore.google.com/detail/\($0)") }
        if store != nil {
            alert.informativeText = "이전에 압축을 풀어 설치한 PiP 확장을 사용 중이면 먼저 끄십시오. 스토어에서 확장 추가를 승인하십시오."
            alert.addButton(withTitle: "스토어에서 열기")
        } else {
            alert.informativeText = """
            브라우저에서 개발자 모드를 켜고 ‘압축 풀린 확장 로드’를 누르십시오.
            폴더 선택 창에서 ⌘⇧G, ⌘V, Return을 차례로 누른 뒤 폴더를 선택하십시오.
            """
            alert.addButton(withTitle: "폴더 경로 복사 및 브라우저 열기")
        }
        alert.addButton(withTitle: "나중에")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let target = browsers[browserPicker.indexOfSelectedItem]
        _ = try register(target.browser)
        if let store {
            open(store, in: target.app)
        } else {
            guard let resources = Bundle.main.resourceURL else { throw CocoaError(.fileNoSuchFile) }
            let folder = resources.appendingPathComponent("EdgePiPControls", isDirectory: true)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(folder.path, forType: .string)
            open(target.browser.extensionsPage, in: target.app)
        }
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
