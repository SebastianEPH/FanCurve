import Foundation

/// What the fan and sensor code needs from the SMC (lets the tests simulate other Macs).
public protocol SMCAccess: AnyObject {
    func read(_ key: String) throws -> SMCReading
    func write(_ key: String, number: Double) throws
    func allKeys() -> [String]
}

public extension SMCAccess {
    func number(_ key: String) -> Double? { (try? read(key))?.number }
    func exists(_ key: String) -> Bool { (try? read(key)) != nil }
}

/// The Mac we are running on.
public struct Machine {
    public let model: String   // "Mac17,6"
    public let chip: String    // "Apple M5 Max"

    public init(model: String, chip: String) {
        self.model = model
        self.chip = chip
    }

    public static var current: Machine {
        Machine(model: sysctl("hw.model"), chip: sysctl("machdep.cpu.brand_string"))
    }

    /// 5 for any "Apple M5 ..." chip; nil when it is not an M-series chip.
    public var generation: Int? {
        guard chip.hasPrefix("Apple M") else { return nil }
        return Int(chip.dropFirst("Apple M".count).prefix { $0.isNumber })
    }

    private static func sysctl(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return "?" }
        return String(cString: buffer)
    }
}

/// Temperature sensors used to drive the curve. The key names change with every chip
/// generation, so M1-M4 use the known die sensors (names from the Stats project) and
/// M5, or any chip whose known keys are missing, uses every key of the usual families.
public struct SensorSet {
    /// Groups are averaged separately and the hottest one wins, so idle efficiency
    /// cores do not hide hot performance cores.
    public let cpuGroups: [[String]]
    public let gpuGroups: [[String]]

    public var cpuKeys: [String] { cpuGroups.flatMap { $0 } }
    public var gpuKeys: [String] { gpuGroups.flatMap { $0 } }
    public var isEmpty: Bool { cpuGroups.isEmpty && gpuGroups.isEmpty }

    private static func keys(_ prefix: String, _ suffixes: String) -> [String] {
        suffixes.split(separator: " ").map { prefix + $0 }
    }

    private static let m3CPU = [keys("Tf", "04 09 0A 0B 0D 0E 44 49 4A 4B 4D 4E"), keys("Te", "05 0L 0P 0S")]
    private static let m3GPU = [keys("Tf", "14 18 19 1A 24 28 29 2A")]

    static func known(generation: Int?) -> (cpu: [[String]], gpu: [[String]]) {
        switch generation {
        case 1: return ([keys("Tp", "01 05 09 0D 0H 0L 0P 0T 0X 0b")], [keys("Tg", "05 0D 0L 0T")])
        case 2: return ([keys("Tp", "01 05 09 0D 0X 0b 0f 0j"), keys("Tp", "1h 1l 1p 1t")], [keys("Tg", "0f 0j")])
        case 3: return (m3CPU, m3GPU)
        case 4: return ([keys("Tp", "01 05 09 0D 0V 0Y 0b 0e"), keys("Te", "05 09 0H 0S")],
                        [keys("Tg", "0G 0H 1U 1k 0K 0L 0d 0e 0j 0k")])
        default: return ([], [])
        }
    }

    /// Keys are chosen by existence and type, never by their current value: the sensors of a
    /// powered-down cluster read 0 and would otherwise be lost until the next restart.
    public static func discover(_ smc: SMCAccess, machine: Machine = .current) -> SensorSet {
        let available = smc.allKeys().filter { key in
            ["Tp", "Te", "Tg", "Tf"].contains { key.hasPrefix($0) } && (try? smc.read(key))?.type == "flt "
        }
        let present = Set(available)
        func existing(_ groups: [[String]]) -> [[String]] {
            groups.map { $0.filter(present.contains) }.filter { !$0.isEmpty }
        }
        func family(_ prefix: String) -> [[String]] {
            let keys = available.filter { $0.hasPrefix(prefix) }
            return keys.isEmpty ? [] : [keys]
        }
        func firstNonEmpty(_ options: [[[String]]]) -> [[String]] { options.first { !$0.isEmpty } ?? [] }

        // "Tf*" also holds constant limits (e.g. Tf06 = 92 °C), so it is never used as a whole family.
        let known = known(generation: machine.generation)
        return SensorSet(
            cpuGroups: firstNonEmpty([existing(known.cpu), family("Tp"), existing(m3CPU), family("Te")]),
            gpuGroups: firstNonEmpty([existing(known.gpu), family("Tg"), existing(m3GPU)]))
    }

    /// Average of the valid readings for a group (nil when none is valid).
    private func average(_ keys: [String], _ smc: SMCAccess) -> Double? {
        let values = keys.compactMap { smc.number($0) }.filter { $0 > 5 && $0 < 130 }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    public func read(_ smc: SMCAccess) -> (cpu: Double?, gpu: Double?) {
        (cpuGroups.compactMap { average($0, smc) }.max(), gpuGroups.compactMap { average($0, smc) }.max())
    }
}

/// One fan and the SMC keys that drive it.
public struct Fan {
    public let index: Int
    public let minRPM: Double
    public let maxRPM: Double
    public let modeKey: String   // "F0md" on M5, "F0Md" on M1-M4

    public var actualKey: String { "F\(index)Ac" }
    public var targetKey: String { "F\(index)Tg" }

    public static func discover(_ smc: SMCAccess) -> [Fan] {
        let count = Int(smc.number("FNum") ?? 0)
        return (0..<count).compactMap { i in
            guard let mn = smc.number("F\(i)Mn"), let mx = smc.number("F\(i)Mx"), mx > mn else { return nil }
            guard let modeKey = ["F\(i)md", "F\(i)Md"].first(where: smc.exists) else { return nil }
            return Fan(index: i, minRPM: mn, maxRPM: mx, modeKey: modeKey)
        }
    }

    public func rpm(atFraction f: Double) -> Double {
        minRPM + (maxRPM - minRPM) * min(max(f, 0), 1)
    }
}

/// Manual fan control. Every write needs root.
public enum FanControl {
    /// "Force test" key: while it is 1, macOS stops reclaiming the fans. Missing on M5 and
    /// on some M1/M2, where manual mode is accepted directly.
    static let forceTestKey = "Ftst"

    /// How long macOS may take to let go of the fans (usually 3-6 s on M3/M4).
    public static let engageTimeout: TimeInterval = 20

    public enum Engagement {
        case engaged
        /// Not accepted yet: call again shortly. Carries the last SMC error, if any.
        case waiting(Error?)
    }

    /// One non-blocking attempt to put the fan in manual mode.
    public static func engage(_ fan: Fan, _ smc: SMCAccess) -> Engagement {
        if smc.number(fan.modeKey) == 1 { return .engaged }
        var lastError: Error?
        do {
            try smc.write(fan.modeKey, number: 1)
            if smc.number(fan.modeKey) == 1 { return .engaged }
        } catch { lastError = error }
        if let force = smc.number(forceTestKey), force != 1 {
            do { try smc.write(forceTestKey, number: 1) } catch { lastError = error }
        }
        return .waiting(lastError)
    }

    public static func setTarget(_ fan: Fan, rpm: Double, _ smc: SMCAccess) throws {
        try retrying { try smc.write(fan.targetKey, number: rpm.rounded()) }
    }

    /// Blocking version for one-shot commands: waits until macOS lets go of the fan.
    public static func setManual(_ fan: Fan, rpm: Double, _ smc: SMCAccess) throws {
        let deadline = Date().addingTimeInterval(engageTimeout)
        while case .waiting(let error) = engage(fan, smc) {
            guard Date() < deadline else { throw error ?? SMCError(key: fan.modeKey, code: -1) }
            Thread.sleep(forTimeInterval: 0.2)
        }
        try setTarget(fan, rpm: rpm, smc)
    }

    /// Hands every fan back to macOS's own control.
    public static func restoreAll(_ fans: [Fan], _ smc: SMCAccess) {
        for fan in fans where smc.number(fan.modeKey) != 3 {   // 3 = already managed by macOS
            try? retrying { try smc.write(fan.modeKey, number: 0) }
        }
        if smc.exists(forceTestKey) { try? retrying { try smc.write(forceTestKey, number: 0) } }
    }

    private static func retrying(_ body: () throws -> Void) throws {
        for _ in 0..<4 {
            if (try? body()) != nil { return }
            usleep(50_000)
        }
        try body()
    }
}
