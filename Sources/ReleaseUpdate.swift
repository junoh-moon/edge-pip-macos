import CryptoKit
import Foundation
import Darwin

// Only public CI builds participate. The GitHub API authenticates the digest
// over HTTPS independently of the redirected release-asset download.
enum ReleaseUpdate {
    static let repository = "junoh-moon/edge-pip-macos"
    static let endpoint = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let digest: String?
            let size: Int
        }
        let tag_name: String
        let draft, prerelease: Bool
        let assets: [Asset]
    }
    struct Package {
        let version: String
        let url: URL
        let digest: String
        let size: Int
    }

    enum Failure: LocalizedError {
        case invalidPackage, verification, location
        var errorDescription: String? {
            switch self {
            case .invalidPackage: return "GitHub 업데이트 파일이나 버전 정보를 확인할 수 없습니다."
            case .verification: return "업데이트 파일 검증에 실패했습니다."
            case .location: return "앱을 쓰기 가능한 응용 프로그램 폴더로 옮긴 뒤 다시 시도하세요."
            }
        }
    }

    static func package(in release: Release, installed: String) throws -> Package? {
        guard !release.draft, !release.prerelease else { return nil }
        let version = String(release.tag_name.dropFirst())
        func components(_ text: String) throws -> [Int] {
            let parts = text.components(separatedBy: ".")
            guard parts.count == 3 else { throw Failure.invalidPackage }
            return try parts.map {
                guard let n = UInt16($0), String(n) == $0 else { throw Failure.invalidPackage }
                return Int(n)
            }
        }
        guard release.tag_name == "v" + version else { throw Failure.invalidPackage }
        guard try components(installed).lexicographicallyPrecedes(components(version)) else { return nil }
        let name = "Edge-PiP-\(version)-macOS.zip"
        guard let asset = release.assets.first(where: { $0.name == name }),
              let digest = asset.digest, digest.range(of: "^sha256:[0-9a-f]{64}$", options: .regularExpression) != nil,
              (1...64*1024*1024).contains(asset.size) else { throw Failure.invalidPackage }
        let url = URL(string: "https://github.com/\(repository)/releases/download/v\(version)/\(name)")!
        return Package(version: version, url: url, digest: digest, size: asset.size)
    }

    static func version(of app: URL) throws -> String {
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == "local.edgepip.companion",
              info["EdgePiPReleaseBuild"] as? Bool == true,
              let version = info["CFBundleShortVersionString"] as? String else { throw Failure.verification }
        return version
    }

    static func verify(_ data: Data, package: Package) throws {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == package.size, "sha256:" + digest == package.digest else { throw Failure.verification }
    }

    static func command(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.verification }
    }

    static func withBundleLock<T>(at installed: URL, _ action: () throws -> T) throws -> T {
        let fd = open(installed.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { throw Failure.location }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Failure.location }
        return try action()
    }

    static func rename(_ source: URL, to target: URL, flags: UInt32) throws {
        guard renamex_np(source.path, target.path, flags) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    static func inode(of url: URL) throws -> UInt64 {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let value = attrs[.systemFileNumber] as? NSNumber else { throw Failure.verification }
        return value.uint64Value
    }

    struct Staged {
        let directory: URL
        let installedVersion: String
        var app: URL { directory.appendingPathComponent("Edge PiP.app") }
        func discard() { try? FileManager.default.removeItem(at: directory) }
        // Both directories are on the same volume. Match both inodes before
        // undoing a swap, so another installer can safely win the race.
        struct Exchange { let old, new: UInt64 }

        @discardableResult func swap(with installed: URL) throws -> Exchange {
            try ReleaseUpdate.withBundleLock(at: installed) {
                guard try ReleaseUpdate.version(of: installed) == installedVersion else { throw Failure.verification }
                let receipt = try Exchange(old: ReleaseUpdate.inode(of: installed), new: ReleaseUpdate.inode(of: app))
                try ReleaseUpdate.rename(app, to: installed, flags: UInt32(RENAME_SWAP))
                return receipt
            }
        }

        func restore(_ receipt: Exchange, at installed: URL) throws {
            try ReleaseUpdate.withBundleLock(at: installed) {
                guard try ReleaseUpdate.inode(of: installed) == receipt.new,
                      try ReleaseUpdate.inode(of: app) == receipt.old else {
                    throw Failure.verification
                }
                try ReleaseUpdate.rename(app, to: installed, flags: UInt32(RENAME_SWAP))
            }
        }

    }

    static func prepare(for installed: URL) async throws -> Staged? {
        let current = try version(of: installed)
        let (json, response) = try await URLSession.shared.data(from: endpoint)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.invalidPackage }
        let release = try JSONDecoder().decode(Release.self, from: json)
        guard let package = try package(in: release, installed: current) else { return nil }
        let parent = installed.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else { throw Failure.location }
        let (file, download) = try await URLSession.shared.download(from: package.url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (download as? HTTPURLResponse)?.statusCode == 200,
              try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == package.size else { throw Failure.verification }
        try verify(Data(contentsOf: file), package: package)
        let directory = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                    appropriateFor: installed, create: true)
        let staged = Staged(directory: directory, installedVersion: current)
        do {
            try command("/usr/bin/ditto", ["-x", "-k", file.path, directory.path])
            guard try version(of: staged.app) == package.version else { throw Failure.verification }
            try command("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.app.path])
            return staged
        } catch {
            staged.discard()
            throw error
        }
    }
}
