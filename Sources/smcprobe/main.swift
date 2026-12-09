// Read-only diagnostic: lists fan keys and temperature sensors exposed by the SMC.
import FanCurveCore
import Foundation

let smc: SMC
do { smc = try SMC() } catch { print("Cannot open SMC: \(error)"); exit(1) }

let keys = smc.allKeys()
print("SMC keys: \(keys.count)")

func show(_ key: String) {
    guard let r = try? smc.read(key) else { return }
    let hex = r.bytes.map { String(format: "%02x", $0) }.joined()
    let num = r.number.map { String(format: "%.2f", $0) } ?? "-"
    print("  \(key) [\(r.type)] \(num)  (\(hex))")
}

print("\nFan keys:")
for key in keys where key.hasPrefix("F") || key.hasPrefix("Ft") { show(key) }

print("\nTemperature keys (flt, 5-130 °C):")
for key in keys where key.hasPrefix("T") {
    guard let r = try? smc.read(key), r.type == "flt ", let v = r.number, v > 5, v < 130 else { continue }
    print("  \(key) \(String(format: "%.1f", v))")
}
