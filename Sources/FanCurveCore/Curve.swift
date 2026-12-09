import Foundation

/// A fan curve: temperature (°C) -> fan speed as a fraction of the min..max RPM range.
public struct FanCurve: Equatable {
    public struct Point: Equatable {
        public let celsius: Double
        public let fraction: Double
    }

    public let points: [Point]   // sorted by temperature

    /// Approximation of macOS's stock behaviour on this Mac: the fan starts at ~60 °C
    /// and reaches full speed around 100 °C.
    public static let stock = FanCurve(points: [
        Point(celsius: 60, fraction: 0.00),
        Point(celsius: 80, fraction: 0.20),
        Point(celsius: 90, fraction: 0.50),
        Point(celsius: 100, fraction: 1.00),
    ])

    /// The stock curve moved down by `percent` % of its start temperature, keeping its shape.
    /// 30 % of 60 °C = 18 °C, so the fan starts at 42 °C instead of 60 °C and every
    /// other point comes 18 °C earlier as well.
    public static func stock(aggressiveness percent: Double) -> FanCurve {
        let shift = stock.startCelsius * min(max(percent, 0), 60) / 100
        return FanCurve(points: stock.points.map { Point(celsius: $0.celsius - shift, fraction: $0.fraction) })
    }

    public var startCelsius: Double { points.first!.celsius }
    public var fullCelsius: Double { points.last!.celsius }

    /// Linear interpolation between points; 0 below the first point, 1 above the last.
    public func fraction(at celsius: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if celsius <= first.celsius { return first.fraction }
        if celsius >= last.celsius { return last.fraction }
        for (a, b) in zip(points, points.dropFirst()) where celsius <= b.celsius {
            let t = (celsius - a.celsius) / (b.celsius - a.celsius)
            return a.fraction + (b.fraction - a.fraction) * t
        }
        return last.fraction
    }
}
