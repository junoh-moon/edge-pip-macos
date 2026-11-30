import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Darwin

struct BrowserExtensionInstaller {
    enum Result {
        case installed
        case existingNeedsAttention
        case chooseFolder
        case manual
    }

    let pid: pid_t
    let page: URL
    let folder: URL
    let extensionIDs: [String]

    func install() -> Result {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let window = wait({ focusedWindow(of: app) }) else { return .manual }
        guard sheet(in: window) == nil else { return .manual }
        if extensionPage(in: window) == nil {
            // Chromium exposes page controls after an accessibility client requests them.
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        func currentPage() -> AXUIElement? {
            guard focusedWindow(of: app) == window else { return nil }
            return extensionPage(in: window)
        }
        guard let initial = wait({ currentPage().flatMap { webArea -> SetupAction? in
            if control(.load, in: webArea) != nil { return .load }
            guard let toggle = control(.developerMode, in: webArea),
                  value(toggle, "AXValue", as: Int.self) == 0 else { return nil }
            return .enableDeveloperMode(toggle)
        } }) else { return .manual }
        if case .enableDeveloperMode(let toggle) = initial {
            guard currentPage() != nil, sheet(in: window) == nil, press(toggle) else { return .manual }
        }
        guard let ready = wait({ currentPage().flatMap { webArea in
            control(.load, in: webArea).map { (webArea, $0) }
        } }) else { return .manual }
        if let existing = existingExtension(in: ready.0) { return existing }
        guard currentPage() != nil, sheet(in: window) == nil, press(ready.1),
              let picker = wait({ isFrontmost ? openPanel(in: window) : nil }) else {
            return .manual
        }

        func pickerIsActive() -> Bool {
            isFrontmost && openPanel(in: window) == picker
        }
        guard chooseFolder(in: picker, app: app, isActive: pickerIsActive) else { return .chooseFolder }
        if let existing = wait({ currentPage().flatMap(existingExtension) }) {
            return existing
        }
        return openPanel(in: window) == picker ? .chooseFolder : .manual
    }

    private enum Control {
        case developerMode, load
    }

    private enum SetupAction {
        case load
        case enableDeveloperMode(AXUIElement)
    }

    private func control(_ control: Control, in webArea: AXUIElement) -> AXUIElement? {
        let roles = control == .developerMode ? ["AXCheckBox", "AXSwitch", "AXToggle"] : ["AXButton"]
        let identifiers = control == .developerMode ? ["devMode", "dev-switch"] : ["loadUnpacked", "load-unpacked"]
        let labels = control == .developerMode ? ["developer mode", "개발자 모드"] :
            ["load unpacked", "압축 풀린 확장 로드", "압축 풀린 확장 프로그램 로드",
             "압축해제된 확장 프로그램을 로드합니다.", "압축 해제된 확장 프로그램을 로드합니다."]
        return find(in: webArea) { element, role in
            guard roles.contains(role) else { return false }
            if let id = value(element, "AXDOMIdentifier", as: String.self), identifiers.contains(id) {
                return true
            }
            return ["AXTitle", "AXDescription"].contains {
                guard let name = value(element, $0, as: String.self) else { return false }
                return labels.contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }
        }
    }

    private func existingExtension(in webArea: AXUIElement) -> Result? {
        let item = find(in: webArea) { element, role in
            if let identifier = value(element, "AXDOMIdentifier", as: String.self), extensionIDs.contains(identifier) {
                return true
            }
            guard role == "AXStaticText" || role == "AXHeading" else { return false }
            return ["AXValue", "AXTitle"].contains {
                guard let text = value(element, $0, as: String.self) else { return false }
                return extensionIDs.contains { id in
                    text.split(whereSeparator: { !$0.isASCII || !$0.isLetter }).contains(Substring(id))
                }
            }
        }
        guard var level = item else { return nil }
        for _ in 0..<6 {
            if let toggle = find(in: level, matching: { element, role in
                guard ["AXCheckBox", "AXSwitch", "AXToggle"].contains(role) else { return false }
                let identifier = value(element, "AXDOMIdentifier", as: String.self)
                if ["enableToggle", "enable-toggle", "enabled-switch"].contains(identifier) { return true }
                return ["AXTitle", "AXDescription"].contains {
                    value(element, $0, as: String.self)?.localizedCaseInsensitiveContains("Edge PiP Controls") == true
                }
            }) {
                return value(toggle, "AXValue", as: Int.self) == 1 ? .installed : .existingNeedsAttention
            }
            guard let parent = value(level, "AXParent", as: AXUIElement.self), parent != webArea,
                  value(parent, "AXRole", as: String.self) != "AXList" else { break }
            level = parent
        }
        return .existingNeedsAttention
    }

    private func focusedWindow(of app: AXUIElement) -> AXUIElement? {
        guard isFrontmost else { return nil }
        return value(app, "AXFocusedWindow", as: AXUIElement.self)
    }

    private var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    }

    private func extensionPage(in window: AXUIElement) -> AXUIElement? {
        find(in: window, stopAt: ["AXWebArea", "AXToolbar", "AXTabGroup", "AXSheet"]) { element, role in
            guard role == "AXWebArea", let url = value(element, "AXURL", as: URL.self) else { return false }
            return url.scheme == page.scheme && url.host == page.host && (url.path.isEmpty || url.path == "/") &&
                url.query == nil && url.fragment == nil
        }
    }

    private func sheet(in window: AXUIElement) -> AXUIElement? {
        children(of: window).first { value($0, "AXRole", as: String.self) == "AXSheet" }
    }

    private func openPanel(in window: AXUIElement) -> AXUIElement? {
        guard let panel = sheet(in: window),
              value(panel, "AXIdentifier", as: String.self) == "open-panel" else { return nil }
        return panel
    }

    private func chooseFolder(in picker: AXUIElement, app: AXUIElement, isActive: () -> Bool) -> Bool {
        guard isActive() else { return false }
        AXUIElementPerformAction(picker, "AXRaise" as CFString)
        func focused(_ identifier: String) -> AXUIElement? {
            guard isActive(), let element = value(app, "AXFocusedUIElement", as: AXUIElement.self),
                  value(element, "AXIdentifier", as: String.self) == identifier,
                  belongsToPicker(element, picker: picker) else { return nil }
            return element
        }

        guard let initialList = wait({ focused("ListView") }) else { return false }
        if !showsBundledFolder(picker, list: initialList) {
            guard let service = panelService(for: initialList), focused("ListView") == initialList,
                  sendKey(kVK_ANSI_G, to: service, flags: [.maskCommand, .maskShift]),
                  let field = wait({ focused("PathTextField") }) else { return false }
            defer {
                if focused("PathTextField") == field, serviceMatches(service, field) {
                    _ = sendKey(kVK_Escape, to: service)
                }
            }
            guard AXUIElementSetAttributeValue(field, "AXValue" as CFString, folder.path as CFString) == .success,
                  value(field, "AXValue", as: String.self) == folder.path,
                  focused("PathTextField") == field, serviceMatches(service, field),
                  sendKey(kVK_Return, to: service),
                  wait({ focused("ListView") }) != nil else { return false }
        }

        guard let list = wait({ focused("ListView").flatMap { list in
            showsBundledFolder(picker, list: list) ? list : nil
        } }), let select = children(of: picker).first(where: {
            value($0, "AXIdentifier", as: String.self) == "OKButton"
        }), focused("ListView") == list,
              value(list, "AXSelectedRows", as: [AXUIElement].self)?.isEmpty == true else { return false }
        return press(select)
    }

    private func showsBundledFolder(_ picker: AXUIElement, list: AXUIElement) -> Bool {
        guard let location = find(in: picker, stopAt: ["AXOutline", "AXTable"], matching: { element, role in
            role == "AXPopUpButton" && value(element, "AXIdentifier", as: String.self) == "where popup"
        }), value(location, "AXValue", as: String.self) == folder.lastPathComponent,
              value(list, "AXSelectedRows", as: [AXUIElement].self)?.isEmpty == true,
              let rows = value(list, "AXRows", as: [AXUIElement].self) else { return false }
        let manifest = folder.appendingPathComponent("manifest.json").standardizedFileURL.path
        // With no selected row, Select submits the current directory. Check the
        // location and a direct manifest row to exclude an expanded sibling folder.
        return rows.prefix(50).contains { row in
            value(row, "AXDisclosureLevel", as: Int.self) == 1 &&
                value(row, "AXParent", as: AXUIElement.self) == list &&
                find(in: row, matching: { element, _ in
                    guard let url = value(element, "AXURL", as: URL.self), url.isFileURL else { return false }
                    return url.standardizedFileURL.path == manifest
                }) != nil
        }
    }

    private func belongsToPicker(_ element: AXUIElement, picker: AXUIElement) -> Bool {
        var current = element
        for _ in 0..<12 {
            if current == picker { return true }
            guard let parent = value(current, "AXParent", as: AXUIElement.self) else { break }
            current = parent
        }
        return false
    }

    private func panelService(for element: AXUIElement) -> pid_t? {
        let count = proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)
        guard count > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(count) / MemoryLayout<pid_t>.size + 32)
        let bytes = pids.withUnsafeMutableBytes {
            proc_listpids(UInt32(PROC_UID_ONLY), getuid(), $0.baseAddress, Int32($0.count))
        }
        guard bytes > 0 else { return nil }
        let serviceName = "com.apple.appkit.xpc.openAndSavePanelService"
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let matches = pids.prefix(Int(bytes) / MemoryLayout<pid_t>.size).filter { process in
            guard process > 0,
                  proc_pidpath(process, &path, UInt32(path.count)) > 0 else { return false }
            let executable = String(cString: path)
            return executable.hasPrefix("/System/Library/Frameworks/AppKit.framework/") &&
                executable.hasSuffix("/\(serviceName).xpc/Contents/MacOS/\(serviceName)") &&
                serviceMatches(process, element)
        }
        return matches.count == 1 ? matches.first : nil
    }

    private func serviceMatches(_ process: pid_t, _ element: AXUIElement) -> Bool {
        let service = AXUIElementCreateApplication(process)
        AXUIElementSetMessagingTimeout(service, 0.25)
        guard let focus = value(service, "AXFocusedUIElement", as: AXUIElement.self),
              let id = value(element, "AXIdentifier", as: String.self),
              value(focus, "AXIdentifier", as: String.self) == id,
              let position = value(element, "AXPosition", as: AXValue.self),
              let size = value(element, "AXSize", as: AXValue.self) else { return false }
        return value(focus, "AXPosition", as: AXValue.self) == position &&
            value(focus, "AXSize", as: AXValue.self) == size
    }

    private func sendKey(_ key: Int, to destination: pid_t, flags: CGEventFlags = []) -> Bool {
        guard isFrontmost,
              CGPreflightPostEventAccess(),
              let source = CGEventSource(stateID: .combinedSessionState),
              let press = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: true),
              let release = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: false) else { return false }
        press.flags = flags
        release.flags = flags
        press.postToPid(destination)
        Thread.sleep(forTimeInterval: 0.08)
        release.postToPid(destination)
        return true
    }

    private func press(_ element: AXUIElement) -> Bool {
        value(element, "AXEnabled", as: Bool.self) != false &&
            AXUIElementPerformAction(element, "AXPress" as CFString) == .success
    }

    private func wait<T>(_ read: () -> T?) -> T? {
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        repeat {
            if let result = read() { return result }
            Thread.sleep(forTimeInterval: 0.15)
        } while ProcessInfo.processInfo.systemUptime < deadline
        return nil
    }

    private func find(in root: AXUIElement, stopAt: Set<String> = [],
                      matching: (AXUIElement, String) -> Bool) -> AXUIElement? {
        var pending = [root]
        let deadline = ProcessInfo.processInfo.systemUptime + 0.5
        for _ in 0..<300 {
            guard ProcessInfo.processInfo.systemUptime < deadline, let element = pending.popLast() else { return nil }
            let role = value(element, "AXRole", as: String.self) ?? ""
            if matching(element, role) { return element }
            if !stopAt.contains(role) { pending.append(contentsOf: children(of: element).reversed()) }
        }
        return nil
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        value(element, "AXChildren", as: [AXUIElement].self) ?? []
    }

    private func value<T>(_ element: AXUIElement, _ attribute: String, as type: T.Type) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result as? T
    }
}
