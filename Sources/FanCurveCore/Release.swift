import Foundation

/// A published version, as returned by GitHub's "latest release" API.
public struct Release: Decodable, Equatable {
    public struct Asset: Decodable, Equatable {
        public let name: String
        public let browser_download_url: URL
        public let digest: String?   // "sha256:<hex>"
    }

    public let tag_name: String
    public let assets: [Asset]

    public static let latestURL = URL(string: "https://api.github.com/repos/SebastianEPH/FanCurve/releases/latest")!

    public var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
    public var package: Asset? { assets.first { $0.name == "FanCurve.zip" } }

    public func isNewer(than installed: String) -> Bool {
        version.compare(installed, options: .numeric) == .orderedDescending
    }
}
