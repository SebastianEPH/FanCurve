import AppKit
import Charts
import FanCurveCore
import SwiftUI

/// Live data for the chart; refreshed by the app's timer (also while the menu is open).
final class ChartModel: ObservableObject {
    @Published var status: Status?
    @Published var config: Config = .default
    @Published var saveError: String?
    /// Called by the on/off switch; the app saves the config.
    var onSetEnabled: ((Bool) -> Void)?
}

/// iOS-style switch drawn in SwiftUI (renders the same in the menu and in --render-chart).
struct PillToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? Color(nsColor: .systemGreen) : Color.primary.opacity(0.35))
                    .frame(width: 44, height: 24)
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                    .frame(width: 20, height: 20)
                    .padding(2)
            }
            .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(configuration.isOn ? "Desactivar FanCurve" : "Activar FanCurve")
    }
}

extension Status {
    /// Who controls the fans right now, in one line.
    var modeText: String {
        switch mode {
        case .curve: return String(format: "Curva activa: %.0f °C → %.0f °C", startCelsius, fullCelsius)
        case .starting: return "Tomando el control de los ventiladores…"
        case .idle: return String(format: "Bajo %.0f °C: macOS controla (silencio)", startCelsius)
        case .disabled: return "Desactivado: macOS controla"
        case .error: return "Error, macOS controla: \(message ?? "desconocido")"
        }
    }
}

/// Live readings (temperatures, fan speeds, mode). Drawn in SwiftUI instead of disabled
/// NSMenuItems, which macOS greys out.
struct StatusRowsView: View {
    @ObservedObject var model: ChartModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let s = model.status {
                HStack(alignment: .top, spacing: 18) {
                    metric("CPU", s.cpuCelsius.map { String(format: "%.0f °C", $0) } ?? "—")
                    metric("GPU", s.gpuCelsius.map { String(format: "%.0f °C", $0) } ?? "—")
                    ForEach(Array(s.fans.enumerated()), id: \.offset) { i, fan in
                        metric("Ventilador \(i + 1)", String(format: "%.0f RPM", fan.actualRPM))
                    }
                }
                Text(s.modeText).font(.system(size: 11, weight: .medium))
            } else {
                Text("El servicio de FanCurve no responde: macOS controla los ventiladores")
                    .font(.system(size: 11, weight: .medium))
            }
            if let error = model.saveError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium))
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(width: 380, alignment: .leading)
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 10, weight: .medium))
            Text(value).font(.system(size: 14, weight: .semibold).monospacedDigit())
        }
    }
}

/// Big on/off switch at the top of the menu.
struct ToggleHeaderView: View {
    @ObservedObject var model: ChartModel

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.config.enabled ? "FanCurve activado" : "FanCurve desactivado")
                    .font(.system(size: 13, weight: .semibold))
                Text(model.config.enabled ? "Tu curva controla los ventiladores"
                                          : "macOS controla los ventiladores, como de fábrica")
                    .font(.system(size: 11))
                    .foregroundStyle(.primary)
            }
            Spacer()
            Toggle("Activar FanCurve", isOn: Binding(
                get: { model.config.enabled },
                set: { model.onSetEnabled?($0) }))
                .toggleStyle(PillToggleStyle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(width: 380)
    }
}

/// Validated categorical pair (blue = FanCurve, orange = macOS), with separate light/dark steps.
private extension Color {
    static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
    static let fanCurve = dynamic(light: NSColor(srgbRed: 0x25 / 255, green: 0x7d / 255, blue: 0xe0 / 255, alpha: 1),
                                  dark: NSColor(srgbRed: 0x33 / 255, green: 0x8c / 255, blue: 0xed / 255, alpha: 1))
    static let stock = dynamic(light: NSColor(srgbRed: 0xf4 / 255, green: 0x72 / 255, blue: 0x30 / 255, alpha: 1),
                               dark: NSColor(srgbRed: 0xe7 / 255, green: 0x66 / 255, blue: 0x24 / 255, alpha: 1))
}

struct CurveChartView: View {
    @ObservedObject var model: ChartModel
    @State private var hoverCelsius: Double?

    private let xRange: ClosedRange<Double> = 30...110

    // Fan 1 limits (from the daemon's status; M5 Max defaults if it is not running).
    private var minRPM: Double { model.status?.fans.first?.minRPM ?? 1350 }
    private var maxRPM: Double { model.status?.fans.first?.maxRPM ?? 5349 }
    private var current: FanCurve { model.config.curve }

    private struct Sample: Identifiable {
        let id = UUID()
        let series: String
        let celsius: Double
        let rpm: Double
    }

    /// Fan speed in RPM at a temperature: off below the start, then min...max along the curve.
    private func rpm(_ curve: FanCurve, at celsius: Double) -> Double {
        celsius < curve.startCelsius ? 0 : minRPM + (maxRPM - minRPM) * curve.fraction(at: celsius)
    }

    /// Polyline for a curve, with the vertical jump where the fan switches on.
    private func samples(_ curve: FanCurve, series: String) -> [Sample] {
        var points = [Sample(series: series, celsius: xRange.lowerBound, rpm: 0),
                      Sample(series: series, celsius: curve.startCelsius, rpm: 0)]
        points += curve.points.map { Sample(series: series, celsius: $0.celsius, rpm: rpm(curve, at: $0.celsius)) }
        points.append(Sample(series: series, celsius: xRange.upperBound, rpm: maxRPM))
        return points
    }

    private var currentName: String {
        let level = String(format: "FanCurve %.0f %%", model.config.aggressiveness)
        return model.config.enabled ? level : level + " · off"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Ventilador 1").font(.system(size: 12, weight: .semibold))
                Spacer()
                legend
            }

            Chart {
                ForEach(samples(.stock, series: "macOS")) { s in
                    LineMark(x: .value("°C", s.celsius), y: .value("RPM", s.rpm), series: .value("Curva", "macOS"))
                        .foregroundStyle(Color.stock)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 4]))
                }
                ForEach(samples(current, series: "FanCurve")) { s in
                    LineMark(x: .value("°C", s.celsius), y: .value("RPM", s.rpm), series: .value("Curva", "FanCurve"))
                        .foregroundStyle(Color.fanCurve.opacity(model.config.enabled ? 1 : 0.45))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }

                // Where we are right now: measured temperature and real fan speed.
                if let s = model.status, let t = s.controlCelsius, let fan = s.fans.first {
                    RuleMark(x: .value("Ahora", min(max(t, xRange.lowerBound), xRange.upperBound)))
                        .foregroundStyle(Color.secondary.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    PointMark(x: .value("°C", min(max(t, xRange.lowerBound), xRange.upperBound)),
                              y: .value("RPM", fan.actualRPM))
                        .symbol {
                            Circle()
                                .fill(Color.primary)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                        }
                }

                // Hover crosshair.
                if let h = hoverCelsius {
                    RuleMark(x: .value("Cursor", h))
                        .foregroundStyle(Color.secondary.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartXScale(domain: xRange)
            .chartYScale(domain: 0...(ceil(maxRPM / 1000) * 1000))
            .chartXAxis {
                AxisMarks(values: .stride(by: 10)) { value in
                    AxisGridLine().foregroundStyle(Color.secondary.opacity(0.15))
                    AxisValueLabel(anchor: .top) { if let v = value.as(Double.self) { Text("\(Int(v))°").foregroundStyle(Color.primary) } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .stride(by: 1000)) { value in
                    AxisGridLine().foregroundStyle(Color.secondary.opacity(0.15))
                    AxisValueLabel { if let v = value.as(Double.self) { Text(v == 0 ? "0" : "\(Int(v / 1000))k").foregroundStyle(Color.primary) } }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                guard let frame = proxy.plotFrame.map({ geo[$0] }) else { return }
                                let x = location.x - frame.origin.x
                                if let c: Double = proxy.value(atX: x), xRange.contains(c) {
                                    hoverCelsius = c
                                } else {
                                    hoverCelsius = nil
                                }
                            case .ended:
                                hoverCelsius = nil
                            }
                        }
                }
            }
            .chartPlotStyle { plot in
                // Live reading in the plot's top-left corner: the curves never reach it.
                plot.overlay(alignment: .topLeading) {
                    if let s = model.status, let t = s.controlCelsius, let fan = s.fans.first {
                        HStack(spacing: 5) {
                            Circle().fill(Color(nsColor: .labelColor)).frame(width: 8, height: 8)
                            Text(String(format: "Ahora %.0f °C · %.0f RPM", t, fan.actualRPM))
                        }
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        // Explicit label color: inside the plot, .primary resolves to the series color.
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .padding(.leading, 8)
                        .padding(.top, 6)
                    }
                }
            }
            .padding(.top, 6)
            .frame(height: 176)

            readout
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(width: 380)
    }

    private var legend: some View {
        HStack(spacing: 10) {
            legendItem(currentName, color: .fanCurve, dashed: false)
            legendItem("macOS (aprox.)", color: .stock, dashed: true)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.primary)
    }

    private func legendItem(_ name: String, color: Color, dashed: Bool) -> some View {
        HStack(spacing: 4) {
            Path { p in p.move(to: CGPoint(x: 0, y: 1)); p.addLine(to: CGPoint(x: 16, y: 1)) }
                .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: dashed ? [4, 3] : []))
                .frame(width: 16, height: 2)
            Text(name).lineLimit(1).fixedSize()
        }
    }

    /// Text line under the chart: values at the cursor, or a summary of both curves.
    private var readout: some View {
        Group {
            if let h = hoverCelsius {
                Text(String(format: "%.0f °C → FanCurve %@ · macOS %@", h,
                            rpmText(rpm(current, at: h)), rpmText(rpm(.stock, at: h))))
            } else {
                Text(String(format: "Arranca: FanCurve %.0f °C vs macOS %.0f °C · Máximo: %.0f °C vs %.0f °C",
                            current.startCelsius, FanCurve.stock.startCelsius,
                            current.fullCelsius, FanCurve.stock.fullCelsius))
            }
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(.primary)
    }

    private func rpmText(_ rpm: Double) -> String {
        rpm == 0 ? "apagado" : String(format: "%.0f RPM", rpm)
    }
}
