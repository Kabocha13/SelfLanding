import Foundation
import SwiftUI
import simd

/// Panel a co-op tutorial step points at (highlighted while the step is active).
/// Covers both screens — the tutorial walks the player through each role in turn.
enum CoopTutorialTarget: Equatable {
    case none
    // Pilot cockpit
    case yoke
    case throttle
    case systems
    case fuel
    case datalink
    // ATC console
    case radar
    case composer
    case clearance
    case status
}

/// Live values a co-op tutorial step checks itself against.
/// Both roles run on this device, so pilot and controller state are read together.
struct CoopTutorialSnapshot {
    let state: AircraftState
    let systems: AircraftSystems
    /// Directives the pilot has flown and auto-acknowledged.
    let acknowledgedCount: Int
    /// Heading the oldest pending directive asks for.
    let pendingHeadingDeg: Int?
    let fuelShared: Bool
    let sentCount: Int
    let sentKinds: Set<InstructionKind>
    let clearanceSent: Bool

    var altitudeFt: Double { state.altitudeFt }
    var speedKt: Double { state.speedKt }
    var headingDeg: Double { state.headingDeg }

    /// How far the nose still is from the heading the controller asked for.
    var pendingHeadingError: Double? {
        pendingHeadingDeg.map { abs(Geo.angleDiff(Double($0), state.headingDeg)) }
    }
}

struct CoopTutorialStep {
    /// Screen this step is taught on — the tutorial swaps to it when the step opens.
    let role: Role
    let title: String
    let detail: String
    var target: CoopTutorialTarget = .none
    /// nil means the player taps 次へ to move on.
    var isDone: ((CoopTutorialSnapshot) -> Bool)? = nil
    /// One live line so the player can watch the value they are chasing.
    var progress: ((CoopTutorialSnapshot) -> String)? = nil

    var waitsForTap: Bool { isDone == nil }
}

/// Play-along co-op tutorial: one device runs both roles, and every step is
/// cleared by actually operating the screen it teaches.
enum CoopTutorial {
    static let steps: [CoopTutorialStep] = [
        CoopTutorialStep(
            role: .atc,
            title: "ふたりで1機を降ろす",
            detail: "本番は2台のiPhoneで、片方が管制官・片方がパイロット。ここでは1台で両方を順番に体験します。上のタブでいつでも見比べられます。"
        ),
        CoopTutorialStep(
            role: .atc,
            title: "レーダーの見方",
            detail: "水色がパイロット機。中央の円が着陸できる範囲、矢印が合わせる向き。地図は回らず、上が北。",
            target: .radar
        ),
        CoopTutorialStep(
            role: .atc,
            title: "指示を送る",
            detail: "「針路」を選び ＋ − で数字を決めて TX を押す。空港へ向かう向きを指示しよう。",
            target: .composer,
            isDone: { $0.sentKinds.contains(.heading) },
            progress: { "送信した指示 \($0.sentCount) 件" }
        ),
        CoopTutorialStep(
            role: .pilot,
            title: "パイロットの画面",
            detail: "管制官の指示は右下の DATALINK に届く。指示は針路・高度・速度の3種類。",
            target: .datalink
        ),
        CoopTutorialStep(
            role: .pilot,
            title: "指示に従う",
            detail: "ヨークを左右に倒して旋回。指示された針路に入ると自動で「了解」が返る。",
            target: .yoke,
            isDone: {
                $0.acknowledgedCount > 0 || ($0.pendingHeadingError.map { $0 <= 8 } ?? false)
            },
            progress: { snapshot in
                guard let error = snapshot.pendingHeadingError else {
                    return "現在の針路 \(headingLabel(snapshot.headingDeg))°"
                }
                return "指示の針路まで あと \(Int(error.rounded()))°"
            }
        ),
        CoopTutorialStep(
            role: .pilot,
            title: "燃料を共有する",
            detail: "燃料はパイロットにしか見えない。共有を押すと管制官の画面に残量が出る。",
            target: .fuel,
            isDone: { $0.fuelShared }
        ),
        CoopTutorialStep(
            role: .atc,
            title: "届いた燃料を見る",
            detail: "状態バーの「燃料」に残量が入った。少なければ遠回りさせず、まっすぐ降ろす判断をする。",
            target: .status
        ),
        CoopTutorialStep(
            role: .atc,
            title: "高度と速度も落とさせる",
            detail: "着陸には 高度1,200ft未満・速度175kt未満 が必要。高度か速度の指示を送ろう。",
            target: .composer,
            isDone: { $0.sentKinds.contains(.altitude) || $0.sentKinds.contains(.speed) },
            progress: { "送信した指示 \($0.sentCount) 件" }
        ),
        CoopTutorialStep(
            role: .pilot,
            title: "降下して減速する",
            detail: "ヨークを手前に倒して降下、出力レバーを下げて減速。1,200ft・175kt を下回るまで。",
            target: .throttle,
            isDone: {
                $0.altitudeFt < LandingCriteria.maxAltFt && $0.speedKt < LandingCriteria.maxSpeedKt
            },
            progress: {
                String(
                    format: "高度 %d ft → 1,200未満 ／ 速度 %d kt → 175未満",
                    Int($0.altitudeFt.rounded()),
                    Int($0.speedKt.rounded())
                )
            }
        ),
        CoopTutorialStep(
            role: .pilot,
            title: "車輪とフラップ",
            detail: "着陸前に必ず下ろす。出さないまま滑走路に入ると墜落する。",
            target: .systems,
            isDone: { $0.systems.isLandingConfigured }
        ),
        CoopTutorialStep(
            role: .atc,
            title: "着陸許可を出す",
            detail: "CLR は指示とは別で、1回だけ出せる。許可がないとパイロットは着陸できない。あとは空港の円に入れば着陸成功。",
            target: .clearance,
            isDone: { $0.clearanceSent }
        ),
    ]

    /// Calm co-op layout: no storms, mountains or traffic, no minimum enroute
    /// altitude, and plenty of fuel — but real co-op rules (landing clearance,
    /// gear and flaps) so what the player learns transfers straight to a match.
    static func makeMission(seed: UInt64 = Mission.newSeed()) -> Mission {
        let arrPos = SIMD2<Double>(0, 0)
        let arrHeading = 90.0
        let arrival = Runway(threshold: arrPos, headingDeg: arrHeading, lengthM: 3_000)

        // 10 km out to the north-west, nose 30° off the airport. Roughly the
        // time the twelve steps take, so the player is never just cruising —
        // and not so close that they overshoot before the clearance step.
        let startPos = arrPos + Geo.headingVector(315) * 10_000
        let startHeading = Geo.normalizeDeg(Geo.bearing(from: startPos, to: arrPos) + 30)
            .rounded(toMultiple: 5)

        return Mission(
            seed: seed,
            difficulty: .easy,
            callsign: "TRN200",
            runway: arrival,
            mountains: [],
            storms: [],
            traffic: [],
            startPosition: startPos,
            startHeadingDeg: startHeading,
            // Low enough that the descent step is a short hold on the yoke,
            // not a minute of pushing — it still has to cross 1,200 ft.
            startAltitudeFt: 2_200,
            startSpeedKt: 220,
            worldRadiusM: 32_000,
            startFuelPct: 100,
            minEnrouteAltitudeFt: 0,
            approachSafeRadiusM: 32_000,
            scenarioID: nil,
            departureRunway: nil,
            departureAirport: nil,
            arrivalAirport: nil,
            requiresLandingClearance: true,
            startOnGround: false,
            birdStrikeZones: [],
            fuelEnduranceSec: 5_400,
            isPractice: true
        )
    }
}

// MARK: - Highlight plumbing

private struct CoopTutorialTargetKey: EnvironmentKey {
    static let defaultValue: CoopTutorialTarget = .none
}

extension EnvironmentValues {
    /// Panel the co-op tutorial is currently pointing at (.none outside the tutorial).
    var coopTutorialTarget: CoopTutorialTarget {
        get { self[CoopTutorialTargetKey.self] }
        set { self[CoopTutorialTargetKey.self] = newValue }
    }
}
