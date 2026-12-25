// fancurved: root daemon that applies FanCurve's curve to the fans.
//
//   fancurved run       control loop (what the LaunchDaemon runs)
//   fancurved test      spin the fans at a fixed speed for a few seconds, then restore auto
//   fancurved restore   give the fans back to macOS
//   fancurved doctor    report what this Mac supports; as root, also try to move the fans
//
// Safety: macOS's own control is restored on exit, on sleep, when sensors cannot be read,
// when an SMC write fails, and whenever the temperature drops below the curve's start.
import FanCurveCore
import Foundation
import IOKit.pwr_mgt

setvbuf(stdout, nil, _IOLBF, 0)

func log(_ message: String) {
    let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime])
    print("\(stamp) \(message)")
}

guard let smc = try? SMC() else { log("cannot open AppleSMC"); exit(1) }
let fans = Fan.discover(smc)
let command = CommandLine.arguments.dropFirst().first ?? "run"

// MARK: - One-shot commands

if command == "restore" {
    FanControl.restoreAll(fans, smc)
    log("fans returned to automatic control")
    exit(0)
}

if command == "test" {
    let fraction = Double(CommandLine.arguments.dropFirst(2).first ?? "") ?? 0.4
    guard !fans.isEmpty else { log("no controllable fans found"); exit(1) }
    defer { FanControl.restoreAll(fans, smc) }
    for fan in fans {
        do {
            try FanControl.setManual(fan, rpm: fan.rpm(atFraction: fraction), smc)
        } catch {
            log("fan \(fan.index): write failed: \(error)")
            FanControl.restoreAll(fans, smc)
            exit(1)
        }
    }
    for second in 1...10 {
        Thread.sleep(forTimeInterval: 1)
        let line = fans.map { fan in
            String(format: "fan%d mode=%.0f target=%.0f actual=%.0f", fan.index,
                   smc.number(fan.modeKey) ?? -1, smc.number(fan.targetKey) ?? -1, smc.number(fan.actualKey) ?? -1)
        }.joined(separator: " | ")
        log("t+\(second)s \(line)")
    }
    FanControl.restoreAll(fans, smc)
    log("restored: " + fans.map { "fan\($0.index) mode=\(Int(smc.number($0.modeKey) ?? -1))" }.joined(separator: " "))
    exit(0)
}

// `fancurved set <rpm fan1> <rpm fan2> <seconds>`: hold exact speeds per fan, then restore auto.
// Used to test acoustic beating between the two fans.
if command == "set" {
    let args = CommandLine.arguments.dropFirst(2).compactMap(Double.init)
    guard args.count == fans.count + 1, let seconds = args.last else {
        print("usage: fancurved set <rpm per fan...> <seconds>"); exit(2)
    }
    do {
        for (fan, rpm) in zip(fans, args) {
            try FanControl.setManual(fan, rpm: min(max(rpm, fan.minRPM), fan.maxRPM), smc)
        }
    } catch {
        FanControl.restoreAll(fans, smc)
        log("write failed: \(error)"); exit(1)
    }
    Thread.sleep(forTimeInterval: seconds - 2)
    log("holding: " + fans.map { String(format: "fan%d=%.0f", $0.index, smc.number($0.actualKey) ?? -1) }.joined(separator: " "))
    Thread.sleep(forTimeInterval: 2)
    FanControl.restoreAll(fans, smc)
    exit(0)
}

if command == "doctor" {
    runDoctor(smc: smc, fans: fans)
    exit(0)
}

guard command == "run" else {
    print("usage: fancurved [run|test [fraction]|set <rpm...> <seconds>|restore|doctor]")
    exit(2)
}

// MARK: - Control loop

final class Controller {
    let smc: SMC
    private(set) var fans: [Fan]
    private(set) var sensors: SensorSet

    let interval: TimeInterval = 2
    let hysteresis = 3.0          // °C below the start before handing control back
    let rampUp = 700.0            // max RPM increase per tick
    let rampDown = 200.0          // max RPM decrease per tick

    private var config = Config.default
    private var configStamp: Date?
    private var smoothed: Double?
    private(set) var inControl = false
    private var targets: [Int: Double] = [:]
    private var failures = 0
    private var waitingSince: Date?
    private var pausedUntil = Date.distantPast
    private var lastMode: Status.Mode?

    init(smc: SMC, fans: [Fan]) {
        self.smc = smc
        self.fans = fans
        self.sensors = SensorSet.discover(smc)
    }

    func prepareFiles() {
        let fm = FileManager.default
        let dir = Paths.directory.path
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        chown(dir, 0, 80)        // root:admin
        chmod(dir, 0o775)
        if Config.load() == nil {
            fm.createFile(atPath: Paths.config.path, contents: try? JSONEncoder.pretty.encode(Config.default))
        }
        chown(Paths.config.path, 0, 80)
        chmod(Paths.config.path, 0o664)
    }

    private func reloadConfig() {
        let stamp = (try? FileManager.default.attributesOfItem(atPath: Paths.config.path))?[.modificationDate] as? Date
        guard stamp != configStamp else { return }
        configStamp = stamp
        if let loaded = Config.load(), loaded != config {
            config = loaded
            log("config: enabled=\(config.enabled) aggressiveness=\(Int(config.aggressiveness))% start=\(config.curve.startCelsius)°C full=\(config.curve.fullCelsius)°C")
        }
    }

    /// Hands the fans back to macOS.
    func release() {
        if inControl { FanControl.restoreAll(fans, smc) }
        inControl = false
        waitingSince = nil
        targets.removeAll()
    }

    func tick() {
        reloadConfig()
        let curve = config.curve
        // Not ready yet at boot, or a Mac without fans: keep looking instead of exiting.
        if fans.isEmpty { fans = Fan.discover(smc) }
        if sensors.isEmpty { sensors = SensorSet.discover(smc) }
        let (cpu, gpu) = sensors.read(smc)

        guard let raw = [cpu, gpu].compactMap({ $0 }).max() else {
            release()
            publish(.error, cpu, gpu, nil, curve, "no temperature sensors could be read")
            return
        }
        guard !fans.isEmpty else {
            let count = Int(smc.number("FNum") ?? 0)
            publish(.error, cpu, gpu, raw, curve,
                    count == 0 ? "este Mac no tiene ventiladores" : "ventiladores no compatibles")
            return
        }
        // Follow rises quickly and falls slowly, so short spikes do not make the fans hunt.
        let previous = smoothed ?? raw
        let temp = previous + (raw - previous) * (raw > previous ? 0.6 : 0.2)
        smoothed = temp

        guard config.enabled else {
            release()
            publish(.disabled, cpu, gpu, temp, curve, nil)
            return
        }
        guard Date() >= pausedUntil else {
            publish(.error, cpu, gpu, temp, curve, "paused after repeated SMC errors")
            return
        }

        let shouldControl = inControl ? temp > curve.startCelsius - hysteresis : temp >= curve.startCelsius
        guard shouldControl else {
            release()
            publish(.idle, cpu, gpu, temp, curve, nil)
            return
        }

        let fraction = curve.fraction(at: temp)
        var waiting = false
        var lastError: Error?
        do {
            for fan in fans {
                let wasManual = smc.number(fan.modeKey) == 1
                if !wasManual, case .waiting(let error) = FanControl.engage(fan, smc) {
                    waiting = true
                    lastError = error ?? lastError
                    continue
                }
                let goal = fan.rpm(atFraction: fraction)
                // Start the ramp from the current speed so the takeover is smooth.
                let from = targets[fan.index] ?? smc.number(fan.actualKey) ?? fan.minRPM
                let next = min(max(goal, from - rampDown), from + rampUp)
                let target = min(max(next, fan.minRPM), fan.maxRPM)
                if !inControl || !wasManual || abs(target - (targets[fan.index] ?? -1)) >= 20 {
                    try FanControl.setTarget(fan, rpm: target, smc)
                }
                targets[fan.index] = target
            }
            inControl = true
            if waiting {
                let since = waitingSince ?? Date()
                waitingSince = since
                if Date().timeIntervalSince(since) > FanControl.engageTimeout {
                    failures = 3   // pause before trying again
                    throw lastError ?? SMCError(key: "manual mode", code: -1)
                }
                publish(.starting, cpu, gpu, temp, curve, nil)
                return
            }
            waitingSince = nil
            failures = 0
            publish(.curve, cpu, gpu, temp, curve, nil)
        } catch {
            failures += 1
            inControl = true   // make release() actually restore
            release()
            if failures >= 3 { pausedUntil = Date().addingTimeInterval(60) }
            publish(.error, cpu, gpu, temp, curve, "\(error)")
        }
    }

    private func publish(_ mode: Status.Mode, _ cpu: Double?, _ gpu: Double?, _ control: Double?,
                         _ curve: FanCurve, _ message: String?) {
        if mode != lastMode {
            log("mode: \(mode.rawValue)" + (control.map { String(format: " at %.1f°C", $0) } ?? "") + (message.map { " (\($0))" } ?? ""))
            lastMode = mode
        }
        let status = Status(
            updated: Date(), mode: mode, cpuCelsius: cpu, gpuCelsius: gpu, controlCelsius: control,
            startCelsius: curve.startCelsius, fullCelsius: curve.fullCelsius,
            aggressiveness: config.aggressiveness,
            fans: fans.map { fan in
                Status.FanStatus(actualRPM: smc.number(fan.actualKey) ?? 0,
                                 targetRPM: mode == .curve ? targets[fan.index] : nil,
                                 minRPM: fan.minRPM, maxRPM: fan.maxRPM)
            },
            message: message)
        if let data = try? JSONEncoder.pretty.encode(status) {
            try? data.write(to: Paths.status, options: .atomic)
            chmod(Paths.status.path, 0o644)
        }
    }
}

guard geteuid() == 0 else { log("fancurved run must run as root"); exit(1) }

let controller = Controller(smc: smc, fans: fans)
controller.prepareFiles()
FanControl.restoreAll(fans, smc)   // clean state, in case a previous run crashed
let machine = Machine.current
log("started on \(machine.model) (\(machine.chip)): \(fans.count) fans, \(controller.sensors.cpuKeys.count) CPU + \(controller.sensors.gpuKeys.count) GPU sensors")

// Restore automatic control on termination.
var signalSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler {
        controller.release()
        FanControl.restoreAll(controller.fans, smc)
        log("stopped (signal \(sig)), fans returned to macOS")
        exit(0)
    }
    source.resume()
    signalSources.append(source)
}

// Restore automatic control before sleep; the loop takes over again after wake.
final class PowerWatcher {
    // IOKit's kIOMessage* macros are not imported into Swift: iokit_common_msg(0x270 / 0x280).
    static let canSystemSleep: UInt32 = 0xE000_0270
    static let systemWillSleep: UInt32 = 0xE000_0280

    let onSleep: () -> Void
    var rootPort: io_connect_t = 0
    private var notifier: io_object_t = 0
    private var notifyPort: IONotificationPortRef?

    init(onSleep: @escaping () -> Void) {
        self.onSleep = onSleep
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(refcon, &notifyPort, { refcon, _, messageType, argument in
            guard let refcon else { return }
            let watcher = Unmanaged<PowerWatcher>.fromOpaque(refcon).takeUnretainedValue()
            switch messageType {
            case PowerWatcher.systemWillSleep:
                watcher.onSleep()
                IOAllowPowerChange(watcher.rootPort, Int(bitPattern: argument))
            case PowerWatcher.canSystemSleep:
                IOAllowPowerChange(watcher.rootPort, Int(bitPattern: argument))
            default:
                break
            }
        }, &notifier)
        if let notifyPort {
            CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(notifyPort).takeUnretainedValue(), .defaultMode)
        }
    }
}

let powerWatcher = PowerWatcher {
    controller.release()
    FanControl.restoreAll(controller.fans, smc)
    log("sleep: fans returned to macOS")
}

let timer = DispatchSource.makeTimerSource(queue: .main)
timer.schedule(deadline: .now(), repeating: controller.interval)
timer.setEventHandler { controller.tick() }
timer.resume()

RunLoop.main.run()
