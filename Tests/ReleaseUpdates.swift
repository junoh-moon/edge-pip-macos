import Foundation

@main struct ReleaseUpdates {
    static func main() throws {
        let name = "Edge-PiP-1.5.11-macOS.zip"
        let hash = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        func release(tag: String = "v1.5.11", prerelease: Bool = false,
                     digest: String? = hash) -> ReleaseUpdate.Release {
            ReleaseUpdate.Release(tag_name: tag, draft: false, prerelease: prerelease,
                                  assets: [.init(name: name, digest: digest, size: 3)])
        }
        let pkg = try ReleaseUpdate.package(in: release(), installed: "1.5.9")!
        try ReleaseUpdate.verify(Data("abc".utf8), package: pkg)
        func reject(_ action: () throws -> Void) {
            do { try action(); fatalError("Accepted invalid update") } catch {}
        }
        reject { try ReleaseUpdate.verify(Data("bad".utf8), package: pkg) }
        reject { _ = try ReleaseUpdate.package(in: release(digest: nil), installed: "1.5.8") }
        reject { _ = try ReleaseUpdate.package(in: release(tag: "v../path"), installed: "1.5.8") }
        for version in ["1.5.11", "1.5.12", "1.6.0"] {
            let candidate = try ReleaseUpdate.package(in: release(), installed: version)
            precondition(candidate == nil)
        }
        let preview = try ReleaseUpdate.package(in: release(prerelease: true), installed: "1.5.8")
        precondition(preview == nil)

        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let installed = dir.appendingPathComponent("Installed.app")
        let stage = ReleaseUpdate.Staged(directory: dir.appendingPathComponent("private-stage"), installedVersion: "1.5.9")
        for (path, version) in [(installed, "1.5.9"), (stage.app, "1.5.11")] {
            let contents = path.appendingPathComponent("Contents")
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: [
                "CFBundleIdentifier": "local.edgepip.companion", "EdgePiPReleaseBuild": true,
                "CFBundleShortVersionString": version], format: .binary, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
        }
        let receipt = try stage.swap(with: installed)
        let newVersion = try ReleaseUpdate.version(of: installed)
        let backup = try ReleaseUpdate.version(of: stage.app)
        precondition(newVersion == "1.5.11" && backup == "1.5.9")
        reject { try stage.swap(with: installed) }
        // LaunchServices rejected the candidate. Restore the original bundle.
        try stage.restore(receipt, at: installed)
        let restored = try ReleaseUpdate.version(of: installed)
        precondition(restored == "1.5.9")
        let next = try stage.swap(with: installed)
        let concurrent = dir.appendingPathComponent("Another.app")
        try fm.moveItem(at: installed, to: concurrent)
        try fm.copyItem(at: concurrent, to: installed)
        reject { try stage.restore(next, at: installed) }
        print("PASS release selection, SHA-256, atomic update and stale installer rejection")
    }
}
