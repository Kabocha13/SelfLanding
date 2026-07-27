import Foundation
import simd

enum Geo {
    static let ktToMps = 0.514444
    static let nmToM = 1852.0

    static func normalizeDeg(_ deg: Double) -> Double {
        var d = deg.truncatingRemainder(dividingBy: 360)
        if d < 0 { d += 360 }
        return d
    }

    /// Shortest signed difference a-b, in -180...180
    static func angleDiff(_ a: Double, _ b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    /// Unit vector for a compass heading (0 = north = +y, 90 = east = +x)
    static func headingVector(_ deg: Double) -> SIMD2<Double> {
        let r = deg * .pi / 180
        return SIMD2(sin(r), cos(r))
    }

    static func bearing(from a: SIMD2<Double>, to b: SIMD2<Double>) -> Double {
        let d = b - a
        return normalizeDeg(atan2(d.x, d.y) * 180 / .pi)
    }

    static func distance(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        simd_length(a - b)
    }

    static func distanceToSegment(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let ab = b - a
        let len2 = simd_length_squared(ab)
        guard len2 > 0 else { return simd_length(p - a) }
        let t = clamp(simd_dot(p - a, ab) / len2, 0, 1)
        return simd_length(p - (a + ab * t))
    }
}

func clamp<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T {
    min(max(v, lo), hi)
}

extension Double {
    func rounded(toMultiple m: Double) -> Double {
        (self / m).rounded() * m
    }
}

func formatSimTime(_ t: Double) -> String {
    let s = max(0, Int(t))
    return String(format: "%02d:%02d", s / 60, s % 60)
}

/// Heading value for display: 0 is shown as 360
func headingLabel(_ deg: Double) -> String {
    var v = Int(Geo.normalizeDeg(deg).rounded())
    if v == 0 { v = 360 }
    return String(format: "%03d", v)
}
