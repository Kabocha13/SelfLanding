import Foundation
import simd
import SwiftUI

/// Solo-only geographic hazard likelihood. Contours use one merged field (magenta).
enum SoloHazardField {
    enum Kind: CaseIterable {
        case storm
        case bird
        case gust
    }

    /// Contour thresholds for the merged field (low → high).
    /// The field peaks around 1.5–2.4, so the top two rings keep the core from
    /// reading as one empty blob.
    static let combinedLevels: [Double] = [0.35, 0.5, 0.65, 0.8, 0.95, 1.15, 1.4]

    static func intensity(
        _ kind: Kind,
        at p: SIMD2<Double>,
        mission: Mission,
        simTime: Double,
        stormOffsets: [SIMD2<Double>]
    ) -> Double {
        switch kind {
        case .storm:
            return stormIntensity(at: p, mission: mission, simTime: simTime, stormOffsets: stormOffsets)
        case .bird:
            return birdIntensity(at: p, mission: mission, simTime: simTime)
        case .gust:
            return gustIntensity(at: p, mission: mission, simTime: simTime)
        }
    }

    /// Single field: storm / bird / gust folded together (no overlapping separate rings).
    static func combinedIntensity(
        at p: SIMD2<Double>,
        mission: Mission,
        simTime: Double,
        stormOffsets: [SIMD2<Double>]
    ) -> Double {
        let storm = stormIntensity(at: p, mission: mission, simTime: simTime, stormOffsets: stormOffsets)
        let bird = birdIntensity(at: p, mission: mission, simTime: simTime)
        let gust = gustIntensity(at: p, mission: mission, simTime: simTime)
        return storm * 0.85 + bird * 0.55 + gust * 0.5
    }

    // MARK: - Fixed map frame (mission geometry only — does not follow the aircraft)

    static func fixedMapFrame(mission: Mission) -> (mid: SIMD2<Double>, span: Double) {
        let start = mission.startPosition
        let arr = mission.runway.threshold
        let final = arr - mission.runway.direction * 10_000
        let lateral = Geo.headingVector(mission.runway.headingDeg + 90) * 8_000
        let pts: [SIMD2<Double>] = [
            start,
            arr,
            final,
            arr + lateral,
            arr - lateral,
            start + lateral * 0.6,
            start - lateral * 0.6,
        ]
        let xs = pts.map(\.x)
        let ys = pts.map(\.y)
        let minX = xs.min()!
        let maxX = xs.max()!
        let minY = ys.min()!
        let maxY = ys.max()!
        let mid = SIMD2((minX + maxX) / 2, (minY + maxY) / 2)
        let span = max(max(maxX - minX, maxY - minY), 18_000) * 1.18
        return (mid, span)
    }

    // MARK: - Fields

    private static func stormIntensity(
        at p: SIMD2<Double>,
        mission: Mission,
        simTime: Double,
        stormOffsets: [SIMD2<Double>]
    ) -> Double {
        var sum = 0.0
        for (index, storm) in mission.storms.enumerated() {
            let offset = index < stormOffsets.count ? stormOffsets[index] : .zero
            let c = storm.center(at: simTime) + offset
            let sigma = storm.radiusM * 0.85
            let d = Geo.distance(p, c)
            sum += exp(-0.5 * (d / max(sigma, 1)) * (d / max(sigma, 1)))
        }
        return sum
    }

    private static func birdIntensity(at p: SIMD2<Double>, mission: Mission, simTime: Double) -> Double {
        var rng = SeededRNG(seed: mission.seed ^ 0xB1D05AFE)
        let start = mission.startPosition
        let arr = mission.runway.threshold
        let mid = (start + arr) / 2
        let lobeBases: [(SIMD2<Double>, Double)] = [
            (mid + SIMD2(rng.double(in: -5_000...5_000), rng.double(in: -5_000...5_000)), rng.double(in: 5_500...7_500)),
            (start + (arr - start) * 0.3 + SIMD2(rng.double(in: -4_000...4_000), rng.double(in: -4_000...4_000)), rng.double(in: 4_800...6_800)),
            (start + (arr - start) * 0.7 + SIMD2(rng.double(in: -4_000...4_000), rng.double(in: -4_000...4_000)), rng.double(in: 4_800...6_800)),
        ]
        var sum = 0.0
        for (c0, sigma) in lobeBases {
            let bearing = rng.double(in: 0...360)
            let speed = rng.double(in: 3.12...9.36)
            let c = c0 + Geo.headingVector(bearing) * speed * simTime
            let d = Geo.distance(p, c)
            sum += exp(-0.5 * (d / sigma) * (d / sigma))
        }
        return sum * 0.85
    }

    private static func gustIntensity(at p: SIMD2<Double>, mission: Mission, simTime: Double) -> Double {
        var rng = SeededRNG(seed: mission.seed ^ 0x6057A1D)
        let bearing = rng.double(in: 0...360)
        let speed = rng.double(in: 2.5...7.8)
        let shift = Geo.headingVector(bearing) * speed * simTime
        let rwy = mission.runway
        let threshold = rwy.threshold + shift
        let finalStart = threshold - rwy.direction * 12_000
        let distSeg = Geo.distanceToSegment(p, threshold, finalStart)
        let distRwy = Geo.distance(p, threshold)
        let corridor = exp(-0.5 * (distSeg / 3_200) * (distSeg / 3_200))
        let bowl = exp(-0.5 * (distRwy / 9_000) * (distRwy / 9_000))
        return max(corridor * 0.95, bowl * 0.55)
    }

    // MARK: - Contours (merged field)

    static func drawCombinedContours(
        context: GraphicsContext,
        mission: Mission,
        simTime: Double,
        stormOffsets: [SIMD2<Double>],
        mid: SIMD2<Double>,
        span: Double,
        size: CGSize,
        cols: Int = 26,
        rows: Int = 26
    ) {
        drawCombinedContours(
            context: context,
            mission: mission,
            simTime: simTime,
            stormOffsets: stormOffsets,
            mid: mid,
            span: span,
            cols: cols,
            rows: rows
        ) { p in
            let nx = (p.x - mid.x) / span + 0.5
            let ny = 0.5 - (p.y - mid.y) / span
            return CGPoint(x: nx * size.width, y: ny * size.height)
        }
    }

    static func drawCombinedContours(
        context: GraphicsContext,
        mission: Mission,
        simTime: Double,
        stormOffsets: [SIMD2<Double>],
        mid: SIMD2<Double>,
        span: Double,
        cols: Int = 26,
        rows: Int = 26,
        project: (SIMD2<Double>) -> CGPoint
    ) {
        func world(i: Int, j: Int) -> SIMD2<Double> {
            let nx = Double(i) / Double(cols)
            let ny = Double(j) / Double(rows)
            return SIMD2(
                mid.x + (nx - 0.5) * span,
                mid.y + (0.5 - ny) * span
            )
        }

        var grid = Array(repeating: Array(repeating: 0.0, count: cols + 1), count: rows + 1)
        for j in 0...rows {
            for i in 0...cols {
                grid[j][i] = combinedIntensity(
                    at: world(i: i, j: j),
                    mission: mission,
                    simTime: simTime,
                    stormOffsets: stormOffsets
                )
            }
        }

        let color = Theme.magenta
        let levelCount = max(combinedLevels.count, 1)
        for (levelIndex, level) in combinedLevels.enumerated() {
            let t = Double(levelIndex) / Double(levelCount - 1)
            let opacity = 0.22 + t * 0.55
            let lineWidth: CGFloat = 0.85 + CGFloat(t) * 1.0
            var path = Path()
            for j in 0..<rows {
                for i in 0..<cols {
                    let v00 = grid[j][i]
                    let v10 = grid[j][i + 1]
                    let v01 = grid[j + 1][i]
                    let v11 = grid[j + 1][i + 1]
                    let code =
                        (v00 >= level ? 1 : 0)
                        | (v10 >= level ? 2 : 0)
                        | (v11 >= level ? 4 : 0)
                        | (v01 >= level ? 8 : 0)
                    guard code != 0, code != 15 else { continue }

                    let p00 = project(world(i: i, j: j))
                    let p10 = project(world(i: i + 1, j: j))
                    let p01 = project(world(i: i, j: j + 1))
                    let p11 = project(world(i: i + 1, j: j + 1))

                    func lerp(_ a: CGPoint, _ b: CGPoint, _ va: Double, _ vb: Double) -> CGPoint {
                        let t = abs(vb - va) < 1e-9 ? 0.5 : (level - va) / (vb - va)
                        let u = CGFloat(clamp(t, 0, 1))
                        return CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)
                    }

                    let top = lerp(p00, p10, v00, v10)
                    let right = lerp(p10, p11, v10, v11)
                    let bottom = lerp(p01, p11, v01, v11)
                    let left = lerp(p00, p01, v00, v01)

                    func segment(_ a: CGPoint, _ b: CGPoint) {
                        path.move(to: a)
                        path.addLine(to: b)
                    }

                    switch code {
                    case 1, 14: segment(left, top)
                    case 2, 13: segment(top, right)
                    case 3, 12: segment(left, right)
                    case 4, 11: segment(right, bottom)
                    case 5:
                        segment(left, top)
                        segment(right, bottom)
                    case 6, 9: segment(top, bottom)
                    case 7, 8: segment(left, bottom)
                    case 10:
                        segment(top, right)
                        segment(left, bottom)
                    default: break
                    }
                }
            }
            context.stroke(path, with: .color(color.opacity(opacity)), lineWidth: lineWidth)
        }
    }
}
