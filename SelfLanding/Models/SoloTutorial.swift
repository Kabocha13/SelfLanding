import Foundation
import simd

/// Cockpit panel a tutorial step points at (highlighted while the step is active).
enum TutorialTarget {
    case none
    case throttle
    case yoke
    case instruments
    case map
    case status
    case announce
}

/// Live flight values a step checks itself against.
struct TutorialSnapshot {
    let state: AircraftState
    let controls: ManualFlightControls
    let mission: Mission
    let startThrottle: Double
    let landingAnnouncePending: Bool

    var bearingToAirport: Double {
        Geo.bearing(from: state.position, to: mission.runway.threshold)
    }

    var headingErrorToAirport: Double {
        abs(Geo.angleDiff(state.headingDeg, bearingToAirport))
    }

    var headingErrorToRunway: Double {
        abs(Geo.angleDiff(state.headingDeg, mission.runway.headingDeg))
    }

    var distanceM: Double {
        Geo.distance(state.position, mission.runway.threshold)
    }
}

struct TutorialStep {
    let title: String
    let detail: String
    var target: TutorialTarget = .none
    /// nil means the player taps 次へ to move on.
    var isDone: ((TutorialSnapshot) -> Bool)? = nil
    /// One live line so the player can watch the value they are chasing.
    var progress: ((TutorialSnapshot) -> String)? = nil

    var waitsForTap: Bool { isDone == nil }
}

/// Play-along solo tutorial: every step is cleared by actually flying.
enum SoloTutorial {
    static let steps: [TutorialStep] = [
        TutorialStep(
            title: "ようこそ",
            detail: "飛びながら操作を覚えます。天候は穏やか、他機もいません。"
        ),
        TutorialStep(
            title: "出力レバー",
            detail: "光っているレバー（左から2番目）を上下に動かしてみよう。速度が変わる。",
            target: .throttle,
            isDone: { abs($0.controls.throttle - $0.startThrottle) >= 0.08 },
            progress: { "出力 \(Int(($0.controls.throttle * 100).rounded()))%" }
        ),
        TutorialStep(
            title: "空港へ向ける",
            detail: "ヨークを左右に倒すと旋回する。地図の緑の印が到着空港。",
            target: .yoke,
            isDone: { $0.headingErrorToAirport <= 12 },
            progress: { "空港の方向まで あと \(Int($0.headingErrorToAirport.rounded()))°" }
        ),
        TutorialStep(
            title: "最終進入コース",
            detail: "地図の緑の破線が最終進入。滑走路の向きに合わせて、ここから空港へ入る。",
            target: .map
        ),
        TutorialStep(
            title: "高度を下げる",
            detail: "ヨークを手前（下）に倒して降下。1,200 ft 未満まで下げよう。",
            target: .instruments,
            isDone: { $0.state.altitudeFt < LandingCriteria.maxAltFt },
            progress: { "高度 \(Int($0.state.altitudeFt.rounded())) ft → 1,200 未満" }
        ),
        TutorialStep(
            title: "速度を落とす",
            detail: "出力を下げて 175 kt 未満に。速すぎると着陸できない。",
            target: .throttle,
            isDone: { $0.state.speedKt < LandingCriteria.maxSpeedKt },
            progress: { "速度 \(Int($0.state.speedKt.rounded())) kt → 175 未満" }
        ),
        TutorialStep(
            title: "機内アナウンス",
            detail: "右端のボタンで客室に放送。「まもなく着陸」は60秒以内に着けば +900。押してみよう。",
            target: .announce,
            isDone: { $0.landingAnnouncePending }
        ),
        TutorialStep(
            title: "本番の天候",
            detail: "本番の地図には紫の等高線が出る。濃いところほど雷雲・鳥・強風が起きやすい。",
            target: .map
        ),
        TutorialStep(
            title: "着陸",
            detail: "滑走路の向き ±25° に合わせて、空港の円に入れば成功。",
            target: .status,
            isDone: { _ in false },
            progress: {
                String(
                    format: "距離 %.1f km ／ 針路差 %d°",
                    $0.distanceM / 1000,
                    Int($0.headingErrorToRunway.rounded())
                )
            }
        ),
    ]
}
