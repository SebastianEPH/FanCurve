import XCTest
@testable import FanCurveCore

/// Simulated SMC: float keys, plus the fan-mode rules of each chip generation.
private final class FakeSMC: SMCAccess {
    var values: [String: Double]
    /// Manual mode is rejected until Ftst is 1 and this many attempts have been made (M3/M4).
    var rejections: Int

    init(_ values: [String: Double], rejections: Int = 0) {
        self.values = values
        self.rejections = rejections
    }

    func allKeys() -> [String] { values.keys.sorted() }

    func read(_ key: String) throws -> SMCReading {
        guard let v = values[key] else { throw SMCError(key: key, code: 0x84) }
        let raw = Float(v).bitPattern
        return SMCReading(key: key, type: "flt ", bytes: [0, 8, 16, 24].map { UInt8(raw >> $0 & 0xFF) })
    }

    func write(_ key: String, number: Double) throws {
        guard values[key] != nil else { throw SMCError(key: key, code: 0x84) }
        if key.lowercased().hasSuffix("md"), number == 1, rejections > 0 {
            if values["Ftst"] == 1 { rejections -= 1 }
            throw SMCError(key: key, code: 0x82)
        }
        values[key] = number
    }
}

final class HardwareTests: XCTestCase {
    private func sensors(_ chip: String, _ values: [String: Double]) -> (SensorSet, FakeSMC) {
        let smc = FakeSMC(values)
        return (SensorSet.discover(smc, machine: Machine(model: "Test", chip: chip)), smc)
    }

    func testGeneration() {
        for (chip, n) in [("Apple M1", 1), ("Apple M2 Ultra", 2), ("Apple M3 Pro", 3), ("Apple M4 Max", 4), ("Apple M5 Pro", 5)] {
            XCTAssertEqual(Machine(model: "", chip: chip).generation, n)
        }
        XCTAssertNil(Machine(model: "", chip: "Intel(R) Core(TM) i7").generation)
    }

    func testM3UsesTfSensorsAndIgnoresConstantLimits() {
        let (set, smc) = sensors("Apple M3 Pro", ["Tf04": 70, "Tf09": 80, "Te05": 50, "Tf14": 60, "Tf06": 92])
        XCTAssertEqual(set.read(smc).cpu!, 75, accuracy: 0.01)
        XCTAssertEqual(set.read(smc).gpu!, 60, accuracy: 0.01)
    }

    func testM4HotPerformanceCoresAreNotDilutedByEfficiencyCores() {
        let (set, smc) = sensors("Apple M4", ["Tp01": 90, "Te05": 40, "Tg0G": 50])
        XCTAssertEqual(set.read(smc).cpu!, 90, accuracy: 0.01)
    }

    func testSensorsAsleepAtStartupAreKept() {
        let (set, smc) = sensors("Apple M5 Pro", ["Tp00": 0, "Tp0O": 40, "Tg0U": 0])
        XCTAssertEqual(set.read(smc).cpu!, 40, accuracy: 0.01)
        XCTAssertNil(set.read(smc).gpu)
        smc.values["Tp00"] = 80
        smc.values["Tg0U"] = 65
        XCTAssertEqual(set.read(smc).cpu!, 60, accuracy: 0.01)
        XCTAssertEqual(set.read(smc).gpu!, 65, accuracy: 0.01)
    }

    func testUnknownChipFallsBackToFamilies() {
        let (set, smc) = sensors("Apple M9", ["Tp77": 55, "Tg77": 45])
        XCTAssertEqual(set.read(smc).cpu!, 55, accuracy: 0.01)
        XCTAssertEqual(set.read(smc).gpu!, 45, accuracy: 0.01)
    }

    private func fanKeys(_ modeKey: String, mode: Double, ftst: Bool) -> [String: Double] {
        var v: [String: Double] = ["FNum": 1, "F0Mn": 2317, "F0Mx": 7826, "F0Ac": 0, "F0Tg": 0, modeKey: mode]
        if ftst { v["Ftst"] = 0 }
        return v
    }

    func testM5DirectControl() throws {
        let smc = FakeSMC(fanKeys("F0md", mode: 0, ftst: false))
        let fan = try XCTUnwrap(Fan.discover(smc).first)
        XCTAssertEqual(fan.modeKey, "F0md")
        try FanControl.setManual(fan, rpm: 4000, smc)
        XCTAssertEqual(smc.values["F0Tg"], 4000)
        FanControl.restoreAll([fan], smc)
        XCTAssertEqual(smc.values["F0md"], 0)
    }

    func testM1DirectControlLeavesForceTestAlone() throws {
        let smc = FakeSMC(fanKeys("F0Md", mode: 0, ftst: true))
        try FanControl.setManual(try XCTUnwrap(Fan.discover(smc).first), rpm: 3000, smc)
        XCTAssertEqual(smc.values["Ftst"], 0)
    }

    func testM4UnlocksAfterMacOSLetsGo() throws {
        let smc = FakeSMC(fanKeys("F0Md", mode: 3, ftst: true), rejections: 3)
        let fan = try XCTUnwrap(Fan.discover(smc).first)
        guard case .waiting = FanControl.engage(fan, smc) else { return XCTFail("should wait") }
        XCTAssertEqual(smc.values["Ftst"], 1)
        try FanControl.setManual(fan, rpm: 5000, smc)
        XCTAssertEqual(smc.values["F0Md"], 1)
        XCTAssertEqual(smc.values["F0Tg"], 5000)
        FanControl.restoreAll([fan], smc)
        XCTAssertEqual(smc.values["F0Md"], 0)
        XCTAssertEqual(smc.values["Ftst"], 0)
    }

    func testMacWithoutFans() {
        XCTAssertTrue(Fan.discover(FakeSMC(["Tp01": 40])).isEmpty)
    }
}
