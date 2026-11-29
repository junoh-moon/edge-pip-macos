import Foundation

enum NativeHostSetup {
    private struct Host: Codable, Equatable {
        let name: String
        let description: String
        let path: String
        let type: String
        let allowed_origins: [String]
    }

    static func register(app: URL, home: URL, browser: SupportedBrowser, extensionIDs: [String]) throws -> Bool {
        let fileManager = FileManager.default
        let profile = home.appendingPathComponent("Library/Application Support/\(browser.profileDirectory)")
        let folder = profile.appendingPathComponent("NativeMessagingHosts")
        let binaries = app.resolvingSymlinksInPath().appendingPathComponent("Contents/MacOS")
        let origins = extensionIDs.map { "chrome-extension://\($0)/" }
        guard let bundledOrigin = origins.first else { throw CocoaError(.fileWriteInvalidFileName) }
        let hosts = [
            ("local.edgepip.controls", "EdgePiPRelay", "Controls for the video opened in Edge picture in picture"),
            ("local.edgepip.protection", "EdgePiPGuard", "Pause local PiP capture during protected playback"),
        ]
        var pending: [(URL, Host)] = []
        var firstSetup = false
        for (name, executable, description) in hosts {
            let binary = binaries.appendingPathComponent(executable)
            guard fileManager.isExecutableFile(atPath: binary.path) else { throw CocoaError(.fileNoSuchFile) }
            let file = folder.appendingPathComponent("\(name).json")
            let host = Host(name: name, description: description, path: binary.path,
                            type: "stdio", allowed_origins: origins)
            if fileManager.fileExists(atPath: file.path) {
                let previous = try JSONDecoder().decode(Host.self, from: Data(contentsOf: file))
                guard previous.name == name, previous.type == "stdio",
                      previous.allowed_origins.contains(bundledOrigin),
                      URL(fileURLWithPath: previous.path).lastPathComponent == executable else {
                    throw CocoaError(.fileWriteFileExists)
                }
                if previous == host { continue }
            } else {
                firstSetup = true
            }
            pending.append((file, host))
        }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        for (file, host) in pending {
            try JSONEncoder().encode(host).write(to: file, options: .atomic)
        }
        return firstSetup
    }
}
