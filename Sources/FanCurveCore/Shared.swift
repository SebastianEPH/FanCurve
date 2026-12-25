import Foundation

/// Files shared between the root daemon and the menu bar app.
public enum Paths {
    public static let directory = URL(fileURLWithPath: "/Library/Application Support/FanCurve")
    /// Written by the menu bar app (group admin, 0664), read and validated by the daemon.
    public static let config = directory.appendingPathComponent("config.json")
    /// Written by the daemon every tick, read by the menu bar app.
    public static let status = directory.appendingPathComponent("status.json")
}

public struct Config: Codable, Equatable {
    /// false = macOS controls the fans as usual.
    public var enabled: Bool
    /// How much earlier the curve starts, in % of the stock start temperature (0...60).
    public var aggressiveness: Double

    public static let `default` = Config(enabled: true, aggressiveness: 30)

    public var sanitized: Config {
        Config(enabled: enabled, aggressiveness: aggressiveness.isFinite ? min(max(aggressiveness, 0), 60) : 30)
    }

    public var curve: FanCurve { FanCurve.stock(aggressiveness: sanitized.aggressiveness) }

    public static func load() -> Config? {
        guard let data = try? Data(contentsOf: Paths.config) else { return nil }
        return (try? JSONDecoder().decode(Config.self, from: data))?.sanitized
    }

    /// Rewrites the file in place so it keeps its owner and permissions.
    public func save() throws {
        let data = try JSONEncoder.pretty.encode(self)
        let handle = try FileHandle(forWritingTo: Paths.config)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: data)
    }
}

public struct Status: Codable {
    public struct FanStatus: Codable {
        public let actualRPM: Double
        public let targetRPM: Double?
        public let minRPM: Double
        public let maxRPM: Double

        public init(actualRPM: Double, targetRPM: Double?, minRPM: Double, maxRPM: Double) {
            self.actualRPM = actualRPM
            self.targetRPM = targetRPM
            self.minRPM = minRPM
            self.maxRPM = maxRPM
        }
    }

    public enum Mode: String, Codable {
        case curve      // FanCurve is driving the fans
        case starting   // waiting for macOS to let go of the fans (a few seconds on M3/M4)
        case idle       // below the start temperature: macOS in control (fans usually off)
        case disabled   // turned off by the user: macOS in control
        case error      // sensors or SMC writes failed: macOS in control
    }

    public let updated: Date
    public let mode: Mode
    public let cpuCelsius: Double?
    public let gpuCelsius: Double?
    public let controlCelsius: Double?
    public let startCelsius: Double
    public let fullCelsius: Double
    public let aggressiveness: Double
    public let fans: [FanStatus]
    public let message: String?

    public init(updated: Date, mode: Mode, cpuCelsius: Double?, gpuCelsius: Double?, controlCelsius: Double?,
                startCelsius: Double, fullCelsius: Double, aggressiveness: Double, fans: [FanStatus], message: String?) {
        self.updated = updated
        self.mode = mode
        self.cpuCelsius = cpuCelsius
        self.gpuCelsius = gpuCelsius
        self.controlCelsius = controlCelsius
        self.startCelsius = startCelsius
        self.fullCelsius = fullCelsius
        self.aggressiveness = aggressiveness
        self.fans = fans
        self.message = message
    }

    public static func load() -> Status? {
        guard let data = try? Data(contentsOf: Paths.status) else { return nil }
        return try? JSONDecoder.iso.decode(Status.self, from: data)
    }
}

public extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

public extension JSONDecoder {
    static var iso: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
