import FanCurveCore
import Foundation

/// Report for Macs where the curve does not work: model, fan keys, sensors and, as root,
/// a real attempt to move each fan. Always ends with macOS in control.
func runDoctor(smc: SMC, fans: [Fan]) {
    let machine = Machine.current
    print("Mac: \(machine.model), \(machine.chip), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")

    print("\nFans: FNum=\(smc.number("FNum").map { "\(Int($0))" } ?? "missing"), controllable=\(fans.count)")
    for key in smc.allKeys() where key == "Ftst" || (key.hasPrefix("F") && ["Mn", "Mx", "Ac", "Tg", "md", "Md"].contains(String(key.suffix(2)))) {
        print("  \(key) = \(smc.number(key).map { String(format: "%.0f", $0) } ?? "unreadable")")
    }

    let sensors = SensorSet.discover(smc)
    for (name, groups) in [("CPU", sensors.cpuGroups), ("GPU", sensors.gpuGroups)] {
        print("\n\(name) sensors: \(groups.flatMap { $0 }.count)")
        for group in groups {
            print("  " + group.map { "\($0)=" + (smc.number($0).map { String(format: "%.0f", $0) } ?? "-") }.joined(separator: " "))
        }
    }
    let (cpu, gpu) = sensors.read(smc)
    print(String(format: "\nControl temperature: CPU %.1f, GPU %.1f (-1 = no reading)", cpu ?? -1, gpu ?? -1))

    if let status = Status.load() {
        let age = Int(Date().timeIntervalSince(status.updated))
        print("Service: mode=\(status.mode.rawValue), updated \(age) s ago\(status.message.map { ", message: \($0)" } ?? "")")
        if age < 10, status.mode == .curve || status.mode == .starting {
            print("\nFan test skipped: the service is driving the fans. Turn FanCurve off in the menu to run it.")
            return
        }
    } else {
        print("Service: no status file (not installed or never started)")
    }
    guard geteuid() == 0 else { print("\nFan test skipped: needs root."); return }
    guard !fans.isEmpty else { print("\nFan test skipped: no controllable fans."); return }

    print("\nFan test (about 10 s):")
    // If the user interrupts the test, macOS still gets the fans back.
    var sources: [DispatchSourceSignal] = []
    for sig in [SIGINT, SIGTERM, SIGHUP] {
        signal(sig, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
        source.setEventHandler { FanControl.restoreAll(fans, smc); exit(1) }
        source.resume()
        sources.append(source)
    }
    defer {
        FanControl.restoreAll(fans, smc)
        sources.forEach { $0.cancel() }
        print("Fans returned to macOS.")
    }
    var goals: [Int: Double] = [:]
    for fan in fans {
        let before = smc.number(fan.actualKey) ?? 0
        // Above the current speed, so a fan that ignores us cannot look like a success.
        let goal = min(max(fan.rpm(atFraction: 0.4), before + 1000), fan.maxRPM)
        let start = Date()
        do {
            try FanControl.setManual(fan, rpm: goal, smc)
            goals[fan.index] = goal
            print(String(format: "  fan%d: manual mode accepted in %.1f s", fan.index, Date().timeIntervalSince(start)))
        } catch {
            print("  fan\(fan.index): REJECTED: \(error)")
        }
    }
    Thread.sleep(forTimeInterval: 8)
    for fan in fans {
        guard let goal = goals[fan.index] else { continue }
        let actual = smc.number(fan.actualKey) ?? 0
        let ok = abs(actual - goal) < goal * 0.15
        print(String(format: "  fan%d: mode=%.0f goal=%.0f actual=%.0f ", fan.index, smc.number(fan.modeKey) ?? -1, goal, actual) + (ok ? "OK" : "NOT FOLLOWING"))
    }
}
