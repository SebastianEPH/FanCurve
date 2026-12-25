import CryptoKit
import FanCurveCore
import Foundation

/// Checks GitHub for a newer version and installs it (macOS asks for the administrator password).
@MainActor
final class Updater {
    enum State: Equatable {
        case idle, checking, upToDate, installing
        case available(Release)
        case failed(String)
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static let installedVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    private(set) var state = State.idle { didSet { onChange?() } }
    var onChange: (() -> Void)?
    private var lastCheck = Date.distantPast

    private var busy: Bool { state == .checking || state == .installing }

    /// At most one automatic check every 6 hours.
    func checkIfDue() {
        if Date().timeIntervalSince(lastCheck) > 6 * 3600 { check(silent: true) }
    }

    /// `silent`: do not report errors (automatic checks, e.g. without network).
    func check(silent: Bool = false) {
        guard !busy else { return }
        lastCheck = Date()
        state = .checking
        Task {
            do {
                let release = try await Self.latest()
                state = release.isNewer(than: Self.installedVersion) ? .available(release) : .upToDate
            } catch {
                state = silent ? .idle : .failed(error.localizedDescription)
            }
        }
    }

    func install(_ release: Release) {
        guard !busy else { return }
        state = .installing
        Task {
            do {
                try await Self.downloadAndInstall(release)
                // Restart this app from the new copy; launchd kills this process here.
                try await Self.run("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/local.fancurve.menubar"])
                state = .idle
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    nonisolated static func latest() async throws -> Release {
        var request = URLRequest(url: Release.latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("GitHub no respondió correctamente") }
        return try JSONDecoder().decode(Release.self, from: data)
    }

    /// Downloads and unpacks the release after checking its SHA-256. Returns the unpacked folder.
    nonisolated static func download(_ release: Release, into work: URL) async throws -> URL {
        guard let package = release.package, let digest = package.digest else { throw Failure("La versión no trae un paquete válido") }
        let (data, response) = try await URLSession.shared.data(from: package.browser_download_url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("No se pudo descargar la actualización") }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == "sha256:" + hash else { throw Failure("La descarga está dañada") }

        let zip = work.appendingPathComponent("FanCurve.zip")
        try data.write(to: zip)
        try await run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        let folder = work.appendingPathComponent("FanCurve")
        try await run("/usr/bin/codesign", ["--verify", "--deep", folder.appendingPathComponent("FanCurve.app").path])
        return folder
    }

    nonisolated private static func downloadAndInstall(_ release: Release) async throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("FanCurve-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: work) }
        let folder = try await download(release, into: work)
        let script = """
        on run argv
            do shell script "/bin/bash " & quoted form of (item 1 of argv) & " " & quoted form of (item 2 of argv) with administrator privileges with prompt "FanCurve necesita permisos de administrador para actualizarse."
        end run
        """
        try await run("/usr/bin/osascript", ["-e", script, folder.appendingPathComponent("install-root.sh").path, folder.path])
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { p in
                if p.terminationStatus == 0 { done.resume() } else {
                    done.resume(throwing: Failure("La actualización se canceló o no se pudo instalar"))
                }
            }
            do { try process.run() } catch { done.resume(throwing: error) }
        }
    }
}
