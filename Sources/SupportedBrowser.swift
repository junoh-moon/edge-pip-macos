import Foundation

enum SupportedBrowser: String, CaseIterable {
    case edge = "com.microsoft.edgemac"
    case chrome = "com.google.Chrome"
    case chromium = "org.chromium.Chromium"
    case brave = "com.brave.Browser"

    static func contains(_ identifier: String?) -> Bool {
        identifier.flatMap(Self.init(rawValue:)) != nil
    }

    var name: String {
        switch self {
        case .edge: return "Microsoft Edge"
        case .chrome: return "Google Chrome"
        case .chromium: return "Chromium"
        case .brave: return "Brave"
        }
    }

    var profileDirectory: String {
        switch self {
        case .edge: return "Microsoft Edge"
        case .chrome: return "Google/Chrome"
        case .chromium: return "Chromium"
        case .brave: return "BraveSoftware/Brave-Browser"
        }
    }

    var extensionsPage: URL {
        let scheme = self == .edge ? "edge" : self == .brave ? "brave" : "chrome"
        return URL(string: "\(scheme)://extensions")!
    }
}

struct ExtensionStores {
    let edgeID: String?
    let chromeID: String?

    func page(for browser: SupportedBrowser) -> URL? {
        if browser == .edge, let edgeID {
            return URL(string: "https://microsoftedge.microsoft.com/addons/detail/edge-pip-controls/\(edgeID)")
        }
        return chromeID.flatMap { URL(string: "https://chromewebstore.google.com/detail/\($0)") }
    }

    func allowedIDs(for browser: SupportedBrowser, bundled: String) -> [String] {
        var ids = [bundled]
        for id in [chromeID, browser == .edge ? edgeID : nil].compactMap({ $0 }) where !ids.contains(id) {
            ids.append(id)
        }
        return ids
    }
}
