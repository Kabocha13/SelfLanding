import SwiftUI
import simd

struct ATCView: View {
    @ObservedObject var game: GameCoordinator

    @Environment(\.coopTutorialTarget) private var coachTarget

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

                ZStack(alignment: .top) {
                    RadarView(
                        mission: mission,
                        snapshot: game.latestSnapshot,
                        trail: game.trail,
                        landingClearanceSent: game.landingClearanceSent
                    )

                    if game.radarContactLost {
                        contactLostBanner
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(
                    game.radarContactLost ? Theme.magenta.opacity(0.65) : Theme.panelBorder,
                    lineWidth: game.radarContactLost ? 2 : 1
                ))
                .tutorialHighlight(coachTarget == .radar)

                statusStrip
                    .tutorialHighlight(coachTarget == .status)

                InstructionComposer(game: game)
                    .frame(height: 210)
                    .tutorialHighlight(coachTarget == .composer)

                ATCLogStrip(log: game.atcLog)
                    .frame(height: 96)
            } else {
                ProgressView().tint(Theme.accent)
            }
        }
        .padding(12)
        .background(Theme.bg)
        .foregroundStyle(.white)
    }

    private var contactLostBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(Theme.title3)
                .foregroundStyle(Theme.magenta)
            VStack(alignment: .leading, spacing: 2) {
                Text("通信途絶 — 雷雲内")
                    .font(Theme.caption.weight(.bold))
                    .foregroundStyle(.white)
                Text("表示は最終受信のまま更新停止 / 指示・通信不可")
                    .font(Theme.caption2)
                    .foregroundStyle(.white.opacity(0.75))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.78))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.magenta.opacity(0.7))
                .frame(height: 2)
        }
    }

    private var header: some View {
        HStack {
            Text(game.mission?.callsign ?? "----")
                .font(Theme.instrument(16, weight: .bold))
                .foregroundStyle(Theme.magenta)
            Spacer()
            if game.nearMissTotal > 0 {
                Text("他機接近 \(game.nearMissTotal)")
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
            if let s = game.latestSnapshot, let mission = game.mission {
                let frozen = game.radarContactLost
                let headingOK = !frozen && abs(Geo.angleDiff(s.headingDeg, mission.runway.headingDeg)) < LandingCriteria.headingToleranceDeg
                let altitudeOK = !frozen && s.altitudeFt < LandingCriteria.maxAltFt
                let speedOK = !frozen && s.speedKt < LandingCriteria.maxSpeedKt
                let distanceM = Geo.distance(s.position, mission.runway.threshold)
                let positionOK = !frozen && distanceM < LandingCriteria.captureRadiusM
                let distanceLabel: String = {
                    if distanceM < 1000 {
                        return "\(Int(distanceM))m"
                    }
                    return String(format: "%.1fkm", distanceM / 1000)
                }()

                HStack(spacing: 8) {
                    mini("針路", headingLabel(s.headingDeg) + "°", ok: headingOK, frozen: frozen)
                    mini("高度", "\(Int(s.altitudeFt))", ok: altitudeOK, frozen: frozen)
                    mini("速度", "\(Int(s.speedKt))", ok: speedOK, frozen: frozen)
                    mini("位置", distanceLabel, ok: positionOK, frozen: frozen)
                    mini("燃料", game.sharedFuelPct.map { "\($0)%" } ?? "未共有", frozen: frozen)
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

    private func mini(_ title: String, _ value: String, ok: Bool = false, frozen: Bool = false) -> some View {
        VStack(spacing: 2) {
            Text(title).font(Theme.instrument(8)).foregroundStyle(.secondary)
            Text(value)
                .font(Theme.instrument(12, weight: .bold))
                .foregroundStyle(ok ? Theme.accent : (frozen ? Theme.amber : .white))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(ok ? Theme.accent.opacity(0.12) : Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    ok ? Theme.accent.opacity(0.55)
                        : (frozen ? Theme.amber.opacity(0.45) : Theme.panelBorder),
                    lineWidth: 1
                )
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

    /// Map half-extent in meters — wide enough to hold the aircraft from the
    /// first snapshot, so the controller never waits for it to fly on screen.
    private var rangeM: Double { mission.radarRangeM }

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
                Text(verbatim: "\(Int(tr.altitudeFt))").font(Theme.instrument(7)).foregroundColor(.white.opacity(0.65)),
                at: CGPoint(x: p.x + 8, y: p.y - 4),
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

    @Environment(\.coopTutorialTarget) private var coachTarget

    private var canTransmit: Bool {
        game.phase == .playing && transmitBlockedReason == nil
    }

    /// Nothing sent while the link is down survives, so the controls say why
    /// rather than swallowing the instruction. The peer link is reported ahead
    /// of the storm blackout: it is the more accurate answer once known.
    private var transmitBlockedReason: String? {
        if game.linkInterrupted { return "再接続中" }
        if game.radarContactLost { return "通信途絶中" }
        return nil
    }

    var body: some View {
        VStack(spacing: 8) {
            if let reason = transmitBlockedReason {
                Text("\(reason) — 指示を送れません")
                    .font(Theme.caption.weight(.bold))
                    .foregroundStyle(game.linkInterrupted ? Theme.amber : Theme.magenta)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Picker("種類", selection: $kind) {
                ForEach(InstructionKind.flightDirectives, id: \.self) { k in
                    Text(k.label).tag(k)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!canTransmit)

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
            .disabled(!canTransmit)
            .opacity(canTransmit ? 1 : 0.45)

            transmitButton(
                mark: "TX",
                title: transmitBlockedReason ?? sendLabel,
                actionLabel: canTransmit ? "送信" : "不可",
                accent: Theme.magenta,
                enabled: canTransmit,
                action: sendDirective
            )

            transmitButton(
                mark: "CLR",
                title: landingClearanceLabel,
                actionLabel: landingClearanceEnabled ? "送信" : (game.landingClearanceSent ? "済" : "不可"),
                accent: Theme.accent,
                enabled: landingClearanceEnabled,
                action: { game.sendInstruction(kind: .clearedToLand, value: 0) }
            )
            .tutorialHighlight(coachTarget == .clearance)
        }
        .padding(10)
        .panelStyle()
        .onAppear { syncFromSnapshot() }
        .onChange(of: game.latestSnapshot == nil) { _, isNil in
            if !isNil { syncFromSnapshot() }
        }
    }

    private var landingClearanceEnabled: Bool {
        canTransmit && !game.landingClearanceSent
    }

    private var landingClearanceLabel: String {
        if game.landingClearanceSent { return "着陸許可 送信済み" }
        if let reason = transmitBlockedReason { return reason }
        return "着陸許可を出す"
    }

    private var sendLabel: String {
        switch kind {
        case .heading: return "針路 \(headingLabel(Double(heading)))° を送信"
        case .altitude: return "高度 \(altitude) ft を送信"
        case .speed: return "速度 \(speed) kt を送信"
        case .clearedToLand: return "着陸許可を送信"
        }
    }

    private func transmitButton(
        mark: String,
        title: String,
        actionLabel: String,
        accent: Color,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(mark)
                    .font(Theme.instrument(11, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(enabled ? .black : .white.opacity(0.35))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(enabled ? accent : Color.white.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                Text(title)
                    .font(Theme.instrument(13, weight: .bold))
                    .foregroundStyle(enabled ? .white : .white.opacity(0.35))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Text(actionLabel)
                    .font(Theme.label(10))
                    .tracking(0.8)
                    .foregroundStyle(enabled ? accent : .white.opacity(0.28))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(enabled ? accent.opacity(0.16) : Color.white.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(enabled ? accent.opacity(0.7) : Theme.panelBorder, lineWidth: 1)
                    )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(enabled ? accent.opacity(0.14) : Theme.instrumentFace)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(enabled ? accent.opacity(0.75) : Theme.panelBorder, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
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
        guard !game.radarContactLost else { return }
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
                    .font(Theme.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 44, height: 36)
                    .background(Theme.instrumentFace)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Theme.panelBorder, lineWidth: 1)
                    )
            }
            Spacer()
            VStack(spacing: 2) {
                Text(title).font(Theme.instrument(9)).foregroundStyle(.secondary)
                Text(value).font(Theme.instrument(18, weight: .bold))
            }
            Spacer()
            Button(action: onPlus) {
                Image(systemName: "plus")
                    .font(Theme.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 44, height: 36)
                    .background(Theme.instrumentFace)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Theme.panelBorder, lineWidth: 1)
                    )
            }
        }
        .buttonStyle(.plain)
    }
}

struct ATCLogStrip: View {
    let log: [ATCLogEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("COM LOG")
                    .font(Theme.label(9))
                    .tracking(1.2)
                    .foregroundStyle(Theme.magenta.opacity(0.75))
                Rectangle()
                    .fill(Theme.panelBorder)
                    .frame(height: 1)
            }

            if log.isEmpty {
                Text("待機中")
                    .font(Theme.instrument(11))
                    .foregroundStyle(.white.opacity(0.28))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView(showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(log.reversed()) { entry in
                            logLine(entry)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.instrumentFace)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Theme.panelBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func logLine(_ entry: ATCLogEntry) -> some View {
        switch entry.kind {
        case .sent(let instruction):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("TX")
                    .font(Theme.instrument(9, weight: .bold))
                    .foregroundStyle(Theme.magenta.opacity(0.65))
                    .frame(width: 20, alignment: .leading)
                Text(instruction.shortText)
                    .font(Theme.instrument(12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer(minLength: 8)
                Text(responseLabel(entry.response))
                    .font(Theme.instrument(10, weight: .bold))
                    .foregroundStyle(responseColor(entry.response))
            }

        case .notice(let text, let isAlert):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(isAlert ? "!!" : "..")
                    .font(Theme.instrument(9, weight: .bold))
                    .foregroundStyle(isAlert ? Theme.alertRed : Theme.amber.opacity(0.8))
                    .frame(width: 20, alignment: .leading)
                Text(text)
                    .font(Theme.instrument(12))
                    .foregroundStyle(isAlert ? Theme.alertRed : .white.opacity(0.7))
                    .lineLimit(2)
            }
        }
    }

    private func responseLabel(_ r: PilotResponse?) -> String {
        switch r {
        case .wilco: return "了解"
        case .unable: return "拒否"
        case nil: return "——"
        }
    }

    private func responseColor(_ r: PilotResponse?) -> Color {
        switch r {
        case .wilco: return Theme.accent
        case .unable: return Theme.alertRed
        case nil: return .white.opacity(0.3)
        }
    }
}
