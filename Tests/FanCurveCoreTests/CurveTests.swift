import XCTest
@testable import FanCurveCore

final class CurveTests: XCTestCase {
    func testThirtyPercentStartsAt42() {
        let curve = FanCurve.stock(aggressiveness: 30)
        XCTAssertEqual(curve.startCelsius, 42, accuracy: 0.001)   // 60 - 18
        XCTAssertEqual(curve.fullCelsius, 82, accuracy: 0.001)    // 100 - 18
    }

    func testWholeCurveShiftsKeepingShape() {
        let stock = FanCurve.stock
        let shifted = FanCurve.stock(aggressiveness: 30)
        for (a, b) in zip(stock.points, shifted.points) {
            XCTAssertEqual(a.celsius - b.celsius, 18, accuracy: 0.001)
            XCTAssertEqual(a.fraction, b.fraction)
        }
        // Same speed 18 °C earlier.
        XCTAssertEqual(shifted.fraction(at: 67), stock.fraction(at: 85), accuracy: 0.0001)
    }

    func testInterpolationAndClamping() {
        let curve = FanCurve.stock(aggressiveness: 30)
        XCTAssertEqual(curve.fraction(at: 20), 0)
        XCTAssertEqual(curve.fraction(at: 42), 0)
        XCTAssertEqual(curve.fraction(at: 52), 0.10, accuracy: 0.0001)   // halfway 42→62 (0→0.2)
        XCTAssertEqual(curve.fraction(at: 62), 0.20, accuracy: 0.0001)
        XCTAssertEqual(curve.fraction(at: 82), 1)
        XCTAssertEqual(curve.fraction(at: 110), 1)
    }

    func testCurveIsMonotonic() {
        let curve = FanCurve.stock(aggressiveness: 30)
        var last = -1.0
        for t in stride(from: 20.0, through: 110, by: 0.5) {
            let f = curve.fraction(at: t)
            XCTAssertGreaterThanOrEqual(f, last)
            last = f
        }
    }

    func testFanRPMMapping() {
        let fan = Fan(index: 0, minRPM: 1350, maxRPM: 5349, modeKey: "F0md")
        XCTAssertEqual(fan.rpm(atFraction: 0), 1350)
        XCTAssertEqual(fan.rpm(atFraction: 1), 5349)
        XCTAssertEqual(fan.rpm(atFraction: 2), 5349)
        XCTAssertEqual(fan.rpm(atFraction: -1), 1350)
    }

    func testConfigSanitizing() {
        XCTAssertEqual(Config(enabled: true, aggressiveness: 500).sanitized.aggressiveness, 60)
        XCTAssertEqual(Config(enabled: true, aggressiveness: -5).sanitized.aggressiveness, 0)
        XCTAssertEqual(Config(enabled: true, aggressiveness: .nan).sanitized.aggressiveness, 30)
        XCTAssertEqual(Config.default.aggressiveness, 30)
    }

    func testFourCC() {
        XCTAssertEqual(FourCC.string(FourCC.code("F0md")), "F0md")
        XCTAssertEqual(FourCC.code("#KEY"), 0x234B_4559)
    }
}
