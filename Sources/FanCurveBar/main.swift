// FanCurve menu bar app: shows temperature and fan speed, and lets you switch the
// curve on/off or change how early it starts. The fans are driven by the root daemon
// (fancurved); this app only reads its status file and writes the shared config.
import AppKit
import FanCurveCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var timer: Timer?
    private var saveError: String?
    private let chartModel = ChartModel()
    private lazy var headerItem: NSMenuItem = {
        chartModel.onSetEnabled = { [weak self] enabled in self?.update { $0.enabled = enabled } }
        let host = NSHostingView(rootView: ToggleHeaderView(model: chartModel))
        host.frame.size = host.fittingSize
        let item = NSMenuItem()
        item.view = host
        return item
    }()
    private lazy var chartItem: NSMenuItem = {
        let host = NSHostingView(rootView: CurveChartView(model: chartModel))
        host.frame.size = host.fittingSize
        let item = NSMenuItem()
        item.view = host
        return item
    }()

    /// Choices offered in the "Adelanto de la curva" submenu.
    private let levels: [Double] = [0, 10, 20, 30, 40, 50]

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.delegate = self
        item.menu = menu
        item.button?.imagePosition = .imageLeading
        refreshTitle()
        // .common mode so the title and the chart keep updating while the menu is open.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.refreshTitle() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - Status

    /// Status from the daemon, or nil if it is missing or stale (daemon not running).
    private var liveStatus: Status? {
        guard let s = Status.load(), Date().timeIntervalSince(s.updated) < 10 else { return nil }
        return s
    }

    private func refreshTitle() {
        guard let button = item.button else { return }
        let status = liveStatus
        chartModel.status = status
        chartModel.config = Config.load() ?? .default
        let symbol: String
        switch status?.mode {
        case .curve: symbol = "fan.fill"
        case .idle, .disabled: symbol = "fan"
        case .error, .none: symbol = "exclamationmark.triangle"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "FanCurve")
            ?? NSImage(systemSymbolName: "thermometer.medium", accessibilityDescription: "FanCurve")
        image?.isTemplate = true
        button.image = image
        let off = !(chartModel.config.enabled)
        if let t = status?.controlCelsius {
            button.title = String(format: " %.0f°", t) + (off ? " OFF" : "")
        } else {
            button.title = status == nil ? " --" : (off ? " OFF" : "")
        }
        button.toolTip = status.map(modeDescription) ?? "El servicio de FanCurve no responde"
    }

    private func modeDescription(_ s: Status) -> String {
        switch s.mode {
        case .curve: return String(format: "Curva activa (%.0f °C → %.0f °C)", s.startCelsius, s.fullCelsius)
        case .idle: return String(format: "Bajo %.0f °C: macOS controla (silencio)", s.startCelsius)
        case .disabled: return "Curva desactivada: macOS controla"
        case .error: return "Error, macOS controla: \(s.message ?? "desconocido")"
        }
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let config = Config.load() ?? .default
        chartModel.config = config
        menu.addItem(headerItem)
        menu.addItem(.separator())

        if let s = liveStatus {
            let temps = [s.cpuCelsius.map { String(format: "CPU %.0f °C", $0) },
                         s.gpuCelsius.map { String(format: "GPU %.0f °C", $0) }].compactMap { $0 }
            info(temps.joined(separator: "  ·  "))
            for (i, fan) in s.fans.enumerated() {
                var text = String(format: "Ventilador %d: %.0f RPM", i + 1, fan.actualRPM)
                if let target = fan.targetRPM { text += String(format: "  (objetivo %.0f)", target) }
                info(text)
            }
            menu.addItem(.separator())
            info(modeDescription(s))
        } else {
            info("El servicio de FanCurve no responde")
            info("macOS controla los ventiladores")
        }
        if let saveError { info("⚠︎ \(saveError)") }

        menu.addItem(.separator())
        chartModel.status = liveStatus
        menu.addItem(chartItem)
        menu.addItem(.separator())

        let levelItem = NSMenuItem(title: "Adelanto de la curva", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for level in levels {
            let curve = FanCurve.stock(aggressiveness: level)
            let name = level == 0 ? "0 % (como macOS)" : String(format: "%.0f %%", level)
            let entry = NSMenuItem(
                title: String(format: "%@ — arranca a %.0f °C, máximo a %.0f °C", name, curve.startCelsius, curve.fullCelsius),
                action: #selector(setLevel(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = level
            entry.state = abs(config.aggressiveness - level) < 0.5 ? .on : .off
            submenu.addItem(entry)
        }
        levelItem.submenu = submenu
        levelItem.isEnabled = config.enabled
        menu.addItem(levelItem)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Salir de la barra (la curva sigue activa)", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func info(_ text: String) {
        let entry = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        entry.isEnabled = false
        menu.addItem(entry)
    }

    private func update(_ change: (inout Config) -> Void) {
        var config = Config.load() ?? .default
        change(&config)
        do {
            try config.save()
            saveError = nil
        } catch {
            saveError = "No se pudo guardar: \(error.localizedDescription)"
        }
        refreshTitle()
    }

    @objc private func setLevel(_ sender: NSMenuItem) {
        guard let level = sender.representedObject as? Double else { return }
        update { $0.aggressiveness = level }
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

// Debug: `FanCurve --render-chart out.png [dark]` draws the chart with live data to a PNG and exits.
if let i = CommandLine.arguments.firstIndex(of: "--render-chart"), i + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[i + 1]
    let dark = CommandLine.arguments.contains("dark")
    let model = ChartModel()
    model.status = Status.load()
    model.config = Config.load() ?? .default
    if CommandLine.arguments.contains("off") { model.config.enabled = false }
    let view = VStack(spacing: 0) { ToggleHeaderView(model: model); Divider(); CurveChartView(model: model) }
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light)
    NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance { MainActor.assumeIsolated {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            print("render failed"); exit(1)
        }
        try? data.write(to: URL(fileURLWithPath: path))
    } }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu bar only: no Dock icon, no app switcher entry
app.run()
