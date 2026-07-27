import SwiftUI
import simd

struct ATCView: View {
    @ObservedObject var game: GameCoordinator

    var body: some View {
        VStack(spacing: 8) {
            header

            if let mission = game.mission {
                HStack(spacing: 8) {
                    Image(systemName: "airplane.arrival")
                        .foregroundStyle(Theme.accent)
                    Text("空港")
                        .font(Theme.caption.weight(.bold))
                    Text(mission.runway.name)
                        .font(Theme.instrument(12, weight: .bold))
                    Spacer()
                    Text("進入方向 \(headingLabel(mission.runway.headingDeg))°")
                        .font(Theme.caption.weight(.bold))
                        .foregroundStyle(Theme.accent)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Theme.accent.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8))

                LandingCriteriaBanner(
                    runwayHeadingDeg: mission.runway.headingDeg,
                    clearanceSent: game.landingClearanceSent,
                    clearanceAcked: game.landingClearanceAcknowledged
                )

                ZStack {
                    RadarView(
                        mission: mission,
                        snapshot: game.radarContactLost ? nil : game.latestSnapshot,
                        trail: game.trail,
                        landingClearanceSent: game.landingClearanceSent
                    )
                    if game.radarContactLost {
                        VStack(spacing: 6) {
                            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                                .font(Theme.title2)
                            Text("レーダー通信途絶")
                                .font(Theme.headline)
                            Text("現在位置・針路・高度・速度は不明")
                                .font(Theme.caption)
                        }
                        .foregroundStyle(Theme.alertRed)
                        .padding(14)
                        .background(Color.black.opacity(0.82))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.panelBorder))

                if let banner = game.banner {
                    Text(banner.text)
                        .font(Theme.caption.weight(.bold))
                        .foregroundStyle(banner.isAlert ? Theme.alertRed : Theme.amber)
                        .frame(maxWidth: .infinity)
                        .padding(8)
                        .background((banner.isAlert ? Theme.alertRed : Theme.amber).opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                statusStrip

                InstructionComposer(game: game)
                    .frame(height: 210)

                ATCLogStrip(log: game.atcLog)
                    .frame(height: 72)
            } else {
                ProgressView().tint(Theme.accent)
            }
        }
        .padding(12)
        .background(Theme.bg)
        .foregroundStyle(.white)
    }

    private var header: some View {
        HStack {
            Text(game.mission?.callsign ?? "----")
                .font(Theme.instrument(16, weight: .bold))
                .foregroundStyle(Theme.magenta)
            Spacer()
            if game.nearMissTotal > 0 {
                Text("ニアミス \(game.nearMissTotal)")
                    .font(Theme.caption.weight(.bold))
                    .foregroundStyle(Theme.alertRed)
            }
            Text("管制官")
                .font(Theme.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var statusStrip: some View {
        Group {
            if game.radarContactLost {
                HStack(spacing: 8) {
                    mini("針路", "不明")
                    mini("高度", "不明")
                    mini("速度", "不明")
                    mini("位置", "不明")
                    mini("燃料", "不明")
                }
            } else if let s = game.latestSnapshot, let mission = game.mission {
                let headingOK = abs(Geo.angleDiff(s.headingDeg, mission.runway.headingDeg)) < LandingCriteria.headingToleranceDeg
                let altitudeOK = s.altitudeFt < LandingCriteria.maxAltFt
                let speedOK = s.speedKt < LandingCriteria.maxSpeedKt
                let distanceM = Geo.distance(s.position, mission.runway.threshold)
                let positionOK = distanceM < LandingCriteria.captureRadiusM
                let distanceLabel: String = {
                    if distanceM < 1000 {
                        return "\(Int(distanceM))m"
                    }
                    return String(format: "%.1fkm", distanceM / 1000)
                }()

                HStack(spacing: 8) {
                    mini("針路", headingLabel(s.headingDeg) + "°", ok: headingOK)
                    mini("高度", "\(Int(s.altitudeFt))", ok: altitudeOK)
                    mini("速度", "\(Int(s.speedKt))", ok: speedOK)
                    mini("位置", distanceLabel, ok: positionOK)
                    mini("燃料", game.sharedFuelPct.map { "\($0)%" } ?? "未共有")
                }
            } else {
                Text("自機データ待機中…")
                    .font(Theme.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(8)
                    .panelStyle()
            }
        }
    }

    private func mini(_ title: String, _ value: String, ok: Bool = false) -> some View {
        VStack(spacing: 2) {
            Text(title).font(Theme.instrument(8)).foregroundStyle(.secondary)
            Text(value)
                .font(Theme.instrument(12, weight: .bold))
                .foregroundStyle(ok ? Theme.accent : .white)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(ok ? Theme.accent.opacity(0.12) : Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(ok ? Theme.accent.opacity(0.55) : Theme.panelBorder, lineWidth: 1)
        )
    }
}

private struct LandingCriteriaBanner: View {
    let runwayHeadingDeg: Double
    let clearanceSent: Bool
    let clearanceAcked: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("着陸成功の条件")
                .font(Theme.caption.weight(.bold))
                .foregroundStyle(Theme.accent)

            Text("着陸許可を出したうえで、次をすべて満たす")
                .font(Theme.caption2)
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                criterion("位置", "円内 1.5km")
                criterion("針路", "\(headingLabel(runwayHeadingDeg))°±25")
                criterion("高度", "<1200ft")
                criterion("速度", "<175kt")
            }

            Text(clearanceStatus)
                .font(Theme.caption2.weight(.bold))
                .foregroundStyle(clearanceAcked ? Theme.accent : (clearanceSent ? Theme.amber : .secondary))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .panelStyle()
    }

    private var clearanceStatus: String {
        if clearanceAcked {
            return "着陸許可: パイロットへ伝達済み"
        }
        if clearanceSent {
            return "着陸許可: 送信中…"
        }
        return "着陸許可: まだ出していません"
    }

    private func criterion(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(title)
                .font(Theme.instrument(8))
                .foregroundStyle(.secondary)
            Text(value)
                .font(Theme.instrument(10, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(Theme.bg.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct RadarView: View {
    let mission: Mission
    let snapshot: AircraftSnapshot?
    let trail: [SIMD2<Double>]
    let landingClearanceSent: Bool

    /// Map half-extent in meters (matches typical useful radar range)
    private let rangeM: Double = 28_000

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { timeline in
            let t = snapshot?.simTime ?? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000)
            Canvas { context, size in
                draw(context: context, size: size, t: t)
            }
            .background(Color(red: 0.02, green: 0.06, blue: 0.05))
        }
    }

    private func project(_ p: SIMD2<Double>, size: CGSize) -> CGPoint {
        let scale = min(size.width, size.height) / (2 * rangeM)
        let cx = size.width / 2
        let cy = size.height / 2
        // +x east right, +y north up → screen y flips
        return CGPoint(x: cx + p.x * scale, y: cy - p.y * scale)
    }

    private func draw(context: GraphicsContext, size: CGSize, t: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2

        // Range rings (nm-ish)
        for i in 1...4 {
            let r = radius * CGFloat(i) / 4
            context.stroke(
                Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                with: .color(Theme.accent.opacity(0.18)),
                lineWidth: 1
            )
        }
        // Crosshair
        var cross = Path()
        cross.move(to: CGPoint(x: center.x - radius, y: center.y))
        cross.addLine(to: CGPoint(x: center.x + radius, y: center.y))
        cross.move(to: CGPoint(x: center.x, y: center.y - radius))
        cross.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        context.stroke(cross, with: .color(Theme.accent.opacity(0.12)), lineWidth: 1)

        // Compass: radar is always north-up.
        context.draw(
            Text(verbatim: "北 ↑")
                .font(Theme.instrument(11, weight: .bold))
                .foregroundColor(Theme.accent),
            at: CGPoint(x: center.x, y: 14),
            anchor: .top
        )

        // Mountains
        for m in mission.mountains {
            let c = project(m.center, size: size)
            let r = m.radiusM / rangeM * radius
            let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            context.fill(Path(ellipseIn: rect), with: .color(Theme.ground.opacity(0.55)))
            context.stroke(Path(ellipseIn: rect), with: .color(Theme.amber.opacity(0.5)), lineWidth: 1)
            context.draw(
                Text(verbatim: "\(Int(m.peakFt))")
                    .font(Theme.instrument(8))
                    .foregroundColor(Theme.amber.opacity(0.8)),
                at: c, anchor: .center
            )
        }

        // Storms (idle events can displace cells; offsets come from the live snapshot)
        for (index, s) in mission.storms.enumerated() {
            let offset = snapshot?.stormOffset(at: index) ?? .zero
            let c = project(s.center(at: t) + offset, size: size)
            let r = s.radiusM / rangeM * radius
            let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            context.fill(Path(ellipseIn: rect), with: .color(Theme.magenta.opacity(0.22)))
            context.stroke(Path(ellipseIn: rect), with: .color(Theme.magenta.opacity(0.7)), lineWidth: 1.5)
        }

        // Airport: only a circle (allowed landing area) and an arrow (required heading).
        let rwy = mission.runway
        let thr = project(rwy.threshold, size: size)

        // Circle = the radius within which landing is permitted.
        let captureR = LandingCriteria.captureRadiusM / rangeM * radius
        context.stroke(
            Path(ellipseIn: CGRect(x: thr.x - captureR, y: thr.y - captureR, width: captureR * 2, height: captureR * 2)),
            with: .color(Theme.accent),
            lineWidth: landingClearanceSent ? 3 : 2
        )

        // Arrow = the heading the aircraft must be flying when it lands.
        let dir = CGPoint(x: rwy.direction.x, y: -rwy.direction.y)
        let shaftLen = captureR * 1.7
        let tail = CGPoint(x: thr.x - dir.x * shaftLen, y: thr.y - dir.y * shaftLen)
        let tip = CGPoint(x: thr.x + dir.x * shaftLen, y: thr.y + dir.y * shaftLen)
        var shaft = Path()
        shaft.move(to: tail)
        shaft.addLine(to: tip)
        context.stroke(shaft, with: .color(Theme.accent), lineWidth: 2.5)

        let headLen = captureR * 0.5
        let perp = CGPoint(x: -dir.y, y: dir.x)
        let headL = CGPoint(x: tip.x - dir.x * headLen + perp.x * headLen * 0.6,
                            y: tip.y - dir.y * headLen + perp.y * headLen * 0.6)
        let headR = CGPoint(x: tip.x - dir.x * headLen - perp.x * headLen * 0.6,
                            y: tip.y - dir.y * headLen - perp.y * headLen * 0.6)
        var head = Path()
        head.move(to: headL)
        head.addLine(to: tip)
        head.addLine(to: headR)
        context.stroke(head, with: .color(Theme.accent), lineWidth: 2.5)

        // Ownship trail
        if trail.count >= 2 {
            var path = Path()
            path.move(to: project(trail[0], size: size))
            for p in trail.dropFirst() {
                path.addLine(to: project(p, size: size))
            }
            context.stroke(path, with: .color(Theme.cyan.opacity(0.45)), lineWidth: 1.5)
        }

        // Traffic
        for tr in mission.trafficStates(at: t) {
            let p = project(tr.position, size: size)
            drawAircraft(context: context, at: p, heading: tr.headingDeg, color: Theme.alertRed.opacity(0.9), size: 7)
            context.draw(
                Text(verbatim: tr.id).font(Theme.instrument(7)).foregroundColor(Theme.alertRed.opacity(0.8)),
                at: CGPoint(x: p.x + 8, y: p.y - 6),
                anchor: .leading
            )
            context.draw(
                Text(verbatim: "\(Int(tr.altitudeFt))").font(Theme.instrument(7)).foregroundColor(.white.opacity(0.5)),
                at: CGPoint(x: p.x + 8, y: p.y + 4),
                anchor: .leading
            )
        }

        // Ownship
        if let s = snapshot {
            let p = project(s.position, size: size)
            drawAircraft(context: context, at: p, heading: s.headingDeg, color: Theme.cyan, size: 10)
            // Warning halo
            if s.warnings.contains(.traffic) || s.warnings.contains(.terrain) || s.warnings.contains(.altitude) {
                context.stroke(
                    Path(ellipseIn: CGRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28)),
                    with: .color(Theme.alertRed.opacity(0.6)),
                    lineWidth: 2
                )
            }
        }
    }

    private func drawAircraft(context: GraphicsContext, at p: CGPoint, heading: Double, color: Color, size: CGFloat) {
        var ctx = context
        ctx.translateBy(x: p.x, y: p.y)
        // Screen: north up, heading 0 points up → rotate clockwise by heading
        ctx.rotate(by: .degrees(heading))
        var tri = Path()
        tri.move(to: CGPoint(x: 0, y: -size))
        tri.addLine(to: CGPoint(x: size * 0.7, y: size * 0.7))
        tri.addLine(to: CGPoint(x: -size * 0.7, y: size * 0.7))
        tri.closeSubpath()
        ctx.fill(tri, with: .color(color))
    }
}

struct InstructionComposer: View {
    @ObservedObject var game: GameCoordinator
    @State private var kind: InstructionKind = .heading
    @State private var heading = 360
    @State private var altitude = 6000
    @State private var speed = 220

    var body: some View {
        VStack(spacing: 8) {
            Picker("種類", selection: $kind) {
                ForEach(InstructionKind.flightDirectives, id: \.self) { k in
                    Text(k.label).tag(k)
                }
            }
            .pickerStyle(.segmented)

            Group {
                switch kind {
                case .heading:
                    stepperRow(title: "針路", value: headingLabel(Double(heading)) + "°") {
                        heading = heading <= 10 ? 360 : heading - 10
                    } onPlus: {
                        heading = heading >= 360 ? 10 : heading + 10
                    }
                case .altitude:
                    stepperRow(title: "高度", value: "\(altitude) ft") {
                        altitude = max(500, altitude - 500)
                    } onPlus: {
                        altitude = min(9000, altitude + 500)
                    }
                case .speed:
                    stepperRow(title: "速度", value: "\(speed) kt") {
                        speed = max(140, speed - 10)
                    } onPlus: {
                        speed = min(280, speed + 10)
                    }
                case .clearedToLand:
                    EmptyView()
                }
            }

            Button {
                sendDirective()
            } label: {
                Text(sendLabel)
                    .font(Theme.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(game.phase == .playing ? Theme.magenta : Theme.panel)
                    .foregroundStyle(game.phase == .playing ? .white : .secondary)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(game.phase != .playing)

            Button {
                game.sendInstruction(kind: .clearedToLand, value: 0)
            } label: {
                Text(game.landingClearanceSent ? "着陸許可 送信済み" : "着陸許可を出す")
                    .font(Theme.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(game.landingClearanceSent ? Theme.panel : Theme.accent.opacity(0.2))
                    .foregroundStyle(game.landingClearanceSent ? .secondary : Theme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(game.phase != .playing || game.landingClearanceSent)
        }
        .padding(10)
        .panelStyle()
        .onAppear { syncFromSnapshot() }
        .onChange(of: game.latestSnapshot == nil) { _, isNil in
            if !isNil { syncFromSnapshot() }
        }
    }

    private var sendLabel: String {
        switch kind {
        case .heading: return "針路 \(headingLabel(Double(heading)))° を送信"
        case .altitude: return "高度 \(altitude) ft を送信"
        case .speed: return "速度 \(speed) kt を送信"
        case .clearedToLand: return "着陸許可を送信"
        }
    }

    private func sendDirective() {
        switch kind {
        case .heading: game.sendInstruction(kind: .heading, value: heading == 360 ? 0 : heading)
        case .altitude: game.sendInstruction(kind: .altitude, value: altitude)
        case .speed: game.sendInstruction(kind: .speed, value: speed)
        case .clearedToLand: break
        }
    }

    private func syncFromSnapshot() {
        if let s = game.latestSnapshot {
            heading = Int(Geo.normalizeDeg(s.headingDeg).rounded(toMultiple: 10))
            if heading == 0 { heading = 360 }
            altitude = Int(s.altitudeFt.rounded(toMultiple: 500))
            speed = Int(s.speedKt.rounded(toMultiple: 10))
        } else if let m = game.mission {
            heading = Int(m.startHeadingDeg.rounded(toMultiple: 10))
            if heading == 0 { heading = 360 }
            altitude = Int(m.startAltitudeFt)
            speed = Int(m.startSpeedKt)
        }
    }

    private func stepperRow(title: String, value: String, onMinus: @escaping () -> Void, onPlus: @escaping () -> Void) -> some View {
        HStack {
            Button(action: onMinus) {
                Image(systemName: "minus")
                    .frame(width: 44, height: 36)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            Spacer()
            VStack(spacing: 2) {
                Text(title).font(Theme.instrument(9)).foregroundStyle(.secondary)
                Text(value).font(Theme.instrument(18, weight: .bold))
            }
            Spacer()
            Button(action: onPlus) {
                Image(systemName: "plus")
                    .frame(width: 44, height: 36)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .buttonStyle(.plain)
    }
}

struct ATCLogStrip: View {
    let log: [ATCLogEntry]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if log.isEmpty {
                    Text("送信ログはここに表示されます")
                        .font(Theme.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                } else {
                    ForEach(log.suffix(12).reversed()) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.instruction.shortText)
                                .font(Theme.instrument(11, weight: .bold))
                            Text(entry.response?.label ?? "…")
                                .font(Theme.instrument(9))
                                .foregroundStyle(responseColor(entry.response))
                        }
                        .padding(8)
                        .panelStyle()
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func responseColor(_ r: PilotResponse?) -> Color {
        switch r {
        case .wilco: return Theme.accent
        case .unable: return Theme.alertRed
        case nil: return .secondary
        }
    }
}
