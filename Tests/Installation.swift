import Foundation

@main struct Installation {
    static func main() throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: directory) }
        let app = directory.appendingPathComponent("Edge PiP.app")
        let bin = app.appendingPathComponent("Contents/MacOS")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["EdgePiPRelay", "EdgePiPGuard"] {
            try Data().write(to: bin.appendingPathComponent(name))
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent(name).path)
        }
        let ids = ["icmpiipbipgffidajlhnhpcacphagnko"]
        let edgeStoreID = String(repeating: "b", count: 32)
        let chromeStoreID = String(repeating: "c", count: 32)
        let edgeOnly = ExtensionStores(edgeID: edgeStoreID, chromeID: nil)
        precondition(edgeOnly.page(for: .edge)?.host == "microsoftedge.microsoft.com")
        precondition(edgeOnly.page(for: .edge)?.lastPathComponent == edgeStoreID)
        for browser in [SupportedBrowser.chrome, .chromium, .brave] {
            precondition(edgeOnly.page(for: browser) == nil)
            precondition(edgeOnly.allowedIDs(for: browser, bundled: ids[0]) == ids)
        }
        let both = ExtensionStores(edgeID: edgeStoreID, chromeID: chromeStoreID)
        precondition(both.page(for: .chrome)?.host == "chromewebstore.google.com")
        precondition(both.allowedIDs(for: .edge, bundled: ids[0]) == ids + [chromeStoreID, edgeStoreID])
        precondition(both.allowedIDs(for: .edge, bundled: edgeStoreID) == [edgeStoreID, chromeStoreID])
        let chromeOnly = ExtensionStores(edgeID: nil, chromeID: chromeStoreID)
        precondition(chromeOnly.page(for: .edge)?.lastPathComponent == chromeStoreID)
        let home = directory.appendingPathComponent("home")
        let support = home.appendingPathComponent("Library/Application Support")
        for (browser, profile) in [(SupportedBrowser.edge, "Microsoft Edge"), (.chrome, "Google/Chrome"),
                                    (.chromium, "Chromium"), (.brave, "BraveSoftware/Brave-Browser")] {
            let first = try NativeHostSetup.register(app: app, home: home, browser: browser, extensionIDs: ids)
            precondition(first)
            let control = support.appendingPathComponent("\(profile)/NativeMessagingHosts/local.edgepip.controls.json")
            precondition(fm.fileExists(atPath: control.path) && SupportedBrowser.contains(browser.rawValue))
        }
        precondition(!SupportedBrowser.contains("com.apple.Safari"))
        let titles = try String(contentsOfFile: "Resources/PiPTitles.txt", encoding: .utf8).split(whereSeparator: \.isNewline)
        for title in ["화면 속 화면", "PIP 모드", "Bild im Bild", "ピクチャー イン ピクチャー", "Picture-in-picture"] {
            precondition(titles.contains(Substring(title)))
        }
        let hosts = support.appendingPathComponent("Microsoft Edge/NativeMessagingHosts")
        let controls = hosts.appendingPathComponent("local.edgepip.controls.json")
        let protection = hosts.appendingPathComponent("local.edgepip.protection.json")
        let moved = directory.appendingPathComponent("Copy with spaces.app")
        try fm.moveItem(at: app, to: moved)
        let store = String(repeating: "a", count: 32)
        let repaired = try NativeHostSetup.register(app: moved, home: home, browser: .edge, extensionIDs: ids + [store])
        precondition(!repaired)
        let expected = (ids + [store]).map { "chrome-extension://\($0)/" }
        for (file, executable) in [(controls, "EdgePiPRelay"), (protection, "EdgePiPGuard")] {
            let data = try Data(contentsOf: file)
            let value = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            let binary = moved.resolvingSymlinksInPath().appendingPathComponent("Contents/MacOS/\(executable)")
            precondition(value["path"] as? String == binary.path)
            precondition(value["allowed_origins"] as? [String] == expected)
        }
        _ = try NativeHostSetup.register(app: moved, home: home, browser: .edge, extensionIDs: ids)
        let controlData = try Data(contentsOf: controls)
        let value = try JSONSerialization.jsonObject(with: controlData) as! [String: Any]
        precondition(value["allowed_origins"] as? [String] == ["chrome-extension://\(ids[0])/"])
        let foreign = Data("{}".utf8)
        try foreign.write(to: protection)
        do {
            _ = try NativeHostSetup.register(app: moved, home: home, browser: .edge, extensionIDs: ids + [store])
            preconditionFailure("Overwrote unrecognized manifest")
        } catch {}
        let preserved = try Data(contentsOf: protection)
        let unaffected = try Data(contentsOf: controls)
        precondition(preserved == foreign && unaffected == controlData)
        try testAppInstallation(in: directory)
        print("PASS browser registration, store ID migration, app install and launch rollback")
    }

    static func testAppInstallation(in directory: URL) throws {
        let fm = FileManager.default
        let original = directory.appendingPathComponent("Release.app")
        let app = directory.appendingPathComponent("Edge PiP.app")
        let contents = original.appendingPathComponent("Contents")
        let bin = contents.appendingPathComponent("MacOS")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: bin.appendingPathComponent("EdgePiP"))
        func sign(_ version: String) throws {
            let info: [String: Any] = [
                "CFBundleExecutable": "EdgePiP", "CFBundleIdentifier": "local.edgepip.companion",
                "CFBundlePackageType": "APPL", "CFBundleShortVersionString": version, "EdgePiPReleaseBuild": true
            ]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
            try ReleaseUpdate.command("/usr/bin/codesign", ["--force", "--sign", "-", original.path])
        }
        try sign("1.5.11")
        let initial = try AppInstaller.install(from: original, to: app, appIsRunning: { false })
        precondition(initial.newlyInstalled && initial.backup == nil)
        try initial.finish(launched: true)
        try sign("1.5.12")
        do {
            _ = try AppInstaller.install(from: original, to: app, appIsRunning: { true })
            preconditionFailure("Replaced a running app")
        } catch AppInstaller.Failure.appRunning {}
        do {
            _ = try AppInstaller.install(from: original, to: app, appIsRunning: { false })
            preconditionFailure("Replaced an app with a different signature without approval")
        } catch ReleaseUpdate.Failure.differentSigningIdentity {}
        let upgrade = try AppInstaller.install(from: original, to: app, acceptingPermissionChange: true, appIsRunning: { false })
        let newVersion = try ReleaseUpdate.version(of: app)
        precondition(upgrade.backup != nil && newVersion == "1.5.12")
        try upgrade.finish(launched: false)
        let restored = try ReleaseUpdate.version(of: app)
        precondition(restored == "1.5.11")
    }
}
