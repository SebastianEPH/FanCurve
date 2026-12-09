import Foundation

/// Temperature sensors used to drive the curve, discovered from the SMC key list.
/// On Apple Silicon: "Tp*" = CPU core die sensors, "Tg*" = GPU die sensors (type "flt ").
public struct SensorSet {
    public let cpuKeys: [String]
    public let gpuKeys: [String]

    public static func discover(_ smc: SMC) -> SensorSet {
        var cpu: [String] = [], gpu: [String] = []
        for key in smc.allKeys() where key.hasPrefix("Tp") || key.hasPrefix("Tg") {
            guard let r = try? smc.read(key), r.type == "flt ", let v = r.number, v > 5, v < 130 else { continue }
            if key.hasPrefix("Tp") { cpu.append(key) } else { gpu.append(key) }
        }
        return SensorSet(cpuKeys: cpu, gpuKeys: gpu)
    }

    /// Average of the valid readings for a group (nil when none is valid).
    public func average(_ keys: [String], _ smc: SMC) -> Double? {
        let values = keys.compactMap { smc.number($0) }.filter { $0 > 5 && $0 < 130 }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    public func read(_ smc: SMC) -> (cpu: Double?, gpu: Double?) {
        (average(cpuKeys, smc), average(gpuKeys, smc))
    }
}

/// One fan and the SMC keys that drive it.
public struct Fan {
    public let index: Int
    public let minRPM: Double
    public let maxRPM: Double
    public let modeKey: String   // "F0md" on M5 ("F0Md" on older chips)

    public var actualKey: String { "F\(index)Ac" }
    public var targetKey: String { "F\(index)Tg" }

    public static func discover(_ smc: SMC) -> [Fan] {
        let count = Int(smc.number("FNum") ?? 0)
        return (0..<count).compactMap { i in
            guard let mn = smc.number("F\(i)Mn"), let mx = smc.number("F\(i)Mx"), mx > mn else { return nil }
            let modeKey = ["F\(i)md", "F\(i)Md"].first { (try? smc.read($0)) != nil }
            guard let modeKey else { return nil }
            return Fan(index: i, minRPM: mn, maxRPM: mx, modeKey: modeKey)
        }
    }

    public func rpm(atFraction f: Double) -> Double {
        minRPM + (maxRPM - minRPM) * min(max(f, 0), 1)
    }
}

/// Manual fan control. Every write needs root.
public enum FanControl {
    /// Older Apple Silicon needs this "test mode" key set before manual mode is accepted.
    static func unlockIfNeeded(_ smc: SMC) {
        if (try? smc.read("Ftst")) != nil { try? smc.write("Ftst", number: 1) }
    }

    public static func setManual(_ fan: Fan, rpm: Double, _ smc: SMC) throws {
        if smc.number(fan.modeKey) != 1 {
            unlockIfNeeded(smc)
            try smc.write(fan.modeKey, number: 1)
        }
        try smc.write(fan.targetKey, number: rpm.rounded())
    }

    /// Hands the fan back to macOS's own control.
    public static func setAutomatic(_ fan: Fan, _ smc: SMC) {
        try? smc.write(fan.modeKey, number: 0)
    }

    public static func restoreAll(_ fans: [Fan], _ smc: SMC) {
        fans.forEach { setAutomatic($0, smc) }
        if (try? smc.read("Ftst")) != nil { try? smc.write("Ftst", number: 0) }
    }
}
