// FanCurve menu bar app: shows temperature and fan speed, and lets you switch the
// curve on/off or change how early it starts. The fans are driven by the root daemon
// (fancurved); this app only reads its status file and writes the shared config.
import AppKit
import FanCurveCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private var timer: Timer?
    private let chartModel = ChartModel()
    private let updater = Updater()
    private let updateItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private lazy var headerItem: NSMenuItem = {
        chartModel.onSetEnabled = { [weak self] enabled in self?.update { $0.enabled = enabled } }
        let host = NSHostingView(rootView: ToggleHeaderView(model: chartModel))
        host.frame.size = host.fittingSize
        let item = NSMenuItem()
        item.view = host
        return item
    }()
    private lazy var statusRowsItem: NSMenuItem = {
        let host = NSHostingView(rootView: StatusRowsView(model: chartModel))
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
        updater.onChange = { [weak self] in self?.refreshUpdateItem() }
        refreshUpdateItem()
        updater.checkIfDue()
        refreshTitle()
        // .common mode so the title and the chart keep updating while the menu is open.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshTitle()
                self?.updater.checkIfDue()
            }
        }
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
        case .idle, .disabled, .starting: symbol = "fan"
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
        button.toolTip = status?.modeText ?? "El servicio de FanCurve no responde"
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let config = Config.load() ?? .default
        chartModel.config = config
        menu.addItem(headerItem)
        menu.addItem(.separator())

        chartModel.status = liveStatus
        menu.addItem(statusRowsItem)
        menu.addItem(.separator())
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
        menu.addItem(levelItem)

        menu.addItem(.separator())
        menu.addItem(updateItem)
        let quit = NSMenuItem(title: "Salir de la barra (la curva sigue activa)", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    // MARK: - Updates

    private func refreshUpdateItem() {
        let installed = Updater.installedVersion
        updateItem.target = self
        updateItem.action = #selector(checkForUpdates)
        updateItem.image = nil
        switch updater.state {
        case .idle: updateItem.title = "Buscar actualizaciones (versión \(installed))"
        case .checking: updateItem.title = "Buscando actualizaciones…"; updateItem.action = nil
        case .upToDate: updateItem.title = "Estás al día (versión \(installed)). Buscar de nuevo"
        case .installing: updateItem.title = "Actualizando…"; updateItem.action = nil
        case .failed(let message): updateItem.title = "\(message). Reintentar"
        case .available(let release):
            updateItem.title = "Actualizar a la versión \(release.version)"
            updateItem.action = #selector(installUpdate)
            updateItem.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        }
    }

    @objc private func checkForUpdates() { updater.check() }

    @objc private func installUpdate() {
        if case .available(let release) = updater.state { updater.install(release) }
    }

    private func update(_ change: (inout Config) -> Void) {
        var config = Config.load() ?? .default
        change(&config)
        do {
            try config.save()
            chartModel.saveError = nil
        } catch {
            chartModel.saveError = "No se pudo guardar: \(error.localizedDescription)"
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
    let view = VStack(spacing: 0) {
        ToggleHeaderView(model: model); Divider(); StatusRowsView(model: model); Divider(); CurveChartView(model: model)
    }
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

// Debug: `FanCurve --check-update` downloads and verifies the latest version without installing it.
if CommandLine.arguments.contains("--check-update") {
    Task.detached {
        do {
            let release = try await Updater.latest()
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("FanCurve-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let folder = try await Updater.download(release, into: work)
            let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            print("installed \(await Updater.installedVersion), latest \(release.version), newer: \(await release.isNewer(than: Updater.installedVersion))")
            print("package verified: \(files.joined(separator: ", "))")
        } catch {
            print("failed: \(error.localizedDescription)"); exit(1)
        }
        exit(0)
    }
    dispatchMain()
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu bar only: no Dock icon, no app switcher entry
app.run()
