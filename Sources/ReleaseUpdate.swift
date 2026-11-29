import CryptoKit
import Foundation
import Darwin
import Security

// Only public CI builds participate. The GitHub API authenticates the digest
// over HTTPS independently of the redirected release-asset download.
enum ReleaseUpdate {
    static let repository = "junoh-moon/edge-pip-macos"
    private static let releases = "https://api.github.com/repos/\(repository)/releases"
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
        case invalidPackage, verification, location, differentSigningIdentity
        var errorDescription: String? {
            switch self {
            case .invalidPackage: return "GitHub 업데이트 파일이나 버전 정보를 확인할 수 없습니다."
            case .verification: return "업데이트 파일 검증에 실패했습니다."
            case .location: return "앱을 쓰기 가능한 응용 프로그램 폴더로 옮긴 뒤 다시 시도하세요."
            case .differentSigningIdentity: return "새 버전에서 화면 기록과 손쉬운 사용 권한을 다시 승인해야 할 수 있습니다."
            }
        }
    }

    static func package(in release: Release, installed: String, includePreviews: Bool = false) throws -> Package? {
        guard !release.draft, includePreviews || !release.prerelease else { return nil }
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
        // Older clients do not verify the installed identity before swapping.
        let name = "Edge-PiP-\(version)-macOS-update.zip"
        guard let asset = release.assets.first(where: { $0.name == name }),
              let digest = asset.digest, digest.range(of: "^sha256:[0-9a-f]{64}$", options: .regularExpression) != nil,
              (1...64*1024*1024).contains(asset.size) else { throw Failure.invalidPackage }
        let url = URL(string: "https://github.com/\(repository)/releases/download/v\(version)/\(name)")!
        return Package(version: version, url: url, digest: digest, size: asset.size)
    }

    private static func info(of app: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard let info = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleIdentifier"] as? String == "local.edgepip.companion" else { throw Failure.verification }
        return info
    }

    static func version(of app: URL) throws -> String {
        let info = try info(of: app)
        guard info["EdgePiPReleaseBuild"] as? Bool == true,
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

    static func signingIdentityMatches(_ installed: URL, _ candidate: URL) -> Bool {
        let flags = SecCSFlags(rawValue: UInt32(kSecCSCheckAllArchitectures))
        var current: SecStaticCode?
        var incoming: SecStaticCode?
        var currentRequirement: SecRequirement?
        var incomingRequirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(installed as CFURL, [], &current) == errSecSuccess, let current,
              SecStaticCodeCreateWithPath(candidate as CFURL, [], &incoming) == errSecSuccess, let incoming,
              SecCodeCopyDesignatedRequirement(current, [], &currentRequirement) == errSecSuccess, let currentRequirement,
              SecCodeCopyDesignatedRequirement(incoming, [], &incomingRequirement) == errSecSuccess, let incomingRequirement else {
            return false
        }
        return SecStaticCodeCheckValidity(incoming, flags, currentRequirement) == errSecSuccess
            && SecStaticCodeCheckValidity(current, flags, incomingRequirement) == errSecSuccess
    }

    private static func localRequirement(identifier: String, fingerprint: String) -> String {
        "identifier \"\(identifier)\" and certificate leaf = H\"\(fingerprint)\""
    }

    private static func localIdentity(of installed: URL) throws -> String? {
        guard let identity = try info(of: installed)["EdgePiPLocalSigningSHA1"] as? String else { return nil }
        guard identity.range(of: "^[0-9a-fA-F]{40}$", options: .regularExpression) != nil else { throw Failure.verification }
        let text = localRequirement(identifier: "local.edgepip.companion", fingerprint: identity)
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              SecStaticCodeCreateWithPath(installed as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: UInt32(kSecCSCheckAllArchitectures)),
                                         requirement) == errSecSuccess else { throw Failure.verification }
        return identity
    }

    private static func signLocally(_ app: URL, fingerprint: String) throws {
        let contents = app.appendingPathComponent("Contents")
        try command("/usr/bin/plutil", ["-replace", "EdgePiPLocalSigningSHA1", "-string", fingerprint,
                                        contents.appendingPathComponent("Info.plist").path])
        for (binary, identifier) in [
            (contents.appendingPathComponent("MacOS/EdgePiPRelay"), "local.edgepip.companion.relay"),
            (contents.appendingPathComponent("MacOS/EdgePiPGuard"), "local.edgepip.companion.guard"),
            (app, "local.edgepip.companion"),
        ] {
            let requirement = localRequirement(identifier: identifier, fingerprint: fingerprint)
            try command("/usr/bin/codesign", ["--force", "--sign", fingerprint, "--timestamp=none",
                                             "--identifier", identifier, "--requirements", "=designated => " + requirement,
                                             binary.path])
        }
    }

    static func preserveLocalIdentity(from installed: URL, on candidate: URL) throws {
        guard let fingerprint = try localIdentity(of: installed) else { return }
        try signLocally(candidate, fingerprint: fingerprint)
        try command("/usr/bin/codesign", ["--verify", "--deep", "--strict", candidate.path])
        guard signingIdentityMatches(installed, candidate) else { throw Failure.differentSigningIdentity }
    }

    struct Staged {
        let directory: URL
        let installedVersion: String
        var matchesInstalledIdentity = false
        var app: URL { directory.appendingPathComponent("Edge PiP.app") }
        func discard() { try? FileManager.default.removeItem(at: directory) }
        // Both directories are on the same volume. Match both inodes before
        // undoing a swap, so another installer can safely win the race.
        struct Exchange { let old, new: UInt64 }

        @discardableResult func swap(with installed: URL, acceptingPermissionChange: Bool = false) throws -> Exchange {
            try ReleaseUpdate.withBundleLock(at: installed) {
                guard try ReleaseUpdate.version(of: installed) == installedVersion else { throw Failure.verification }
                guard acceptingPermissionChange || ReleaseUpdate.signingIdentityMatches(installed, app) else {
                    throw Failure.differentSigningIdentity
                }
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
        let identity = try localIdentity(of: installed)
        let suffix = identity == nil ? "/latest" : "?per_page=20"
        let (json, response) = try await URLSession.shared.data(from: URL(string: releases + suffix)!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.invalidPackage }
        let candidate: Package?
        if identity != nil {
            let versions = try JSONDecoder().decode([Release].self, from: json)
            candidate = versions.compactMap { try? package(in: $0, installed: current, includePreviews: true) }
                .max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
        } else {
            let release = try JSONDecoder().decode(Release.self, from: json)
            candidate = try package(in: release, installed: current)
        }
        guard let package = candidate else { return nil }
        let parent = installed.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else { throw Failure.location }
        let (file, download) = try await URLSession.shared.download(from: package.url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (download as? HTTPURLResponse)?.statusCode == 200,
              try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == package.size else { throw Failure.verification }
        try verify(Data(contentsOf: file), package: package)
        let directory = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                    appropriateFor: installed, create: true)
        var staged = Staged(directory: directory, installedVersion: current)
        do {
            try command("/usr/bin/ditto", ["-x", "-k", file.path, directory.path])
            guard try version(of: staged.app) == package.version else { throw Failure.verification }
            try command("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.app.path])
            if identity != nil { try preserveLocalIdentity(from: installed, on: staged.app) }
            staged.matchesInstalledIdentity = signingIdentityMatches(installed, staged.app)
            if identity != nil && !staged.matchesInstalledIdentity { throw Failure.differentSigningIdentity }
            return staged
        } catch {
            staged.discard()
            throw error
        }
    }
}
