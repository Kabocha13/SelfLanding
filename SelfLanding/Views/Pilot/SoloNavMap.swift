import SwiftUI
import simd

/// Compact solo navigation map — not a copy of the ATC radar scope.
struct SoloNavMap: View {
    let mission: Mission
    let state: AircraftState
    var damagePct: Double = 0
    var showHazards: Bool = true
    /// Live storm nudge offsets (parallel to mission.storms).
    var stormOffsets: [SIMD2<Double>] = []
    /// When true, drop redundant chrome (readouts live beside the map).
    var compactChrome: Bool = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(red: 0.02, green: 0.04, blue: 0.05))

                Canvas { context, canvasSize in
                    drawMap(context: context, size: canvasSize)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                if compactChrome {
                    VStack {
                        HStack {
                            Text("地図")
                                .font(Theme.label(7))
                                .foregroundStyle(Theme.lcdGreen.opacity(0.5))
                            Spacer(minLength: 0)
                            if showHazards {
                                hazardLegend(compact: true)
                            }
                        }
                        .padding(.horizontal, 5)
                        .padding(.top, 4)
                        Spacer()
                    }
                } else {
                    VStack {
                        HStack {
                            Text("地図")
                                .font(Theme.label(8))
                                .foregroundStyle(Theme.lcdGreen.opacity(0.55))
                            Spacer()
                            Text(altitudeLabel)
                                .font(Theme.instrument(9, weight: .bold))
                                .foregroundStyle(state.altitudeFt < 10 ? Theme.cyan : Theme.lcdGreen)
                            Text("·")
                                .foregroundStyle(.white.opacity(0.25))
                            Text(distanceLabel)
                                .font(Theme.instrument(9, weight: .bold))
                                .foregroundStyle(Theme.lcdAmber)
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, 6)
                        Spacer()
                        HStack {
                            hazardLegend(compact: false)
                            Spacer()
                            if let arr = mission.arrivalAirport {
                                Text(arr.name)
                                    .font(Theme.instrument(8, weight: .bold))
                                    .foregroundStyle(Theme.accent.opacity(0.85))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Theme.bezel.opacity(0.7), lineWidth: 1)
            )
        }
    }

    private var altitudeLabel: String {
        if state.altitudeFt < 10 {
            return "高度 地上"
        }
        return String(format: "高度 %.0f", state.altitudeFt)
    }

    private var distanceLabel: String {
        let m = Geo.distance(state.position, mission.runway.threshold)
        if m >= 1000 {
            return String(format: "距離 %.1f km", m / 1000)
        }
        return String(format: "距離 %.0f m", m)
    }

    private func hazardLegend(compact: Bool) -> some View {
        HStack(spacing: 3) {
            Capsule()
                .fill(Theme.magenta.opacity(0.85))
                .frame(width: compact ? 8 : 10, height: 2)
            Text(compact ? "危険帯" : "発生しやすい帯")
                .font(Theme.label(compact ? 6 : 7))
                .foregroundStyle(Theme.magenta.opacity(0.85))
        }
    }

    private func drawMap(context: GraphicsContext, size: CGSize) {
        let frame = SoloHazardField.fixedMapFrame(mission: mission)
        let mid = frame.mid
        let span = frame.span

        func project(_ p: SIMD2<Double>) -> CGPoint {
            let nx = (p.x - mid.x) / span + 0.5
            let ny = 0.5 - (p.y - mid.y) / span
            return CGPoint(x: nx * size.width, y: ny * size.height)
        }

        let metersToPt = min(size.width, size.height) / span

        if showHazards {
            SoloHazardField.drawCombinedContours(
                context: context,
                mission: mission,
                simTime: state.simTime,
                stormOffsets: stormOffsets,
                mid: mid,
                span: span,
                size: size
            )
        }

        // Final approach stub (arrival runway orientation).
        let finalLenM = 9_000.0
        let finalStart = mission.runway.threshold - mission.runway.direction * finalLenM
        var finalPath = Path()
        finalPath.move(to: project(finalStart))
        finalPath.addLine(to: project(mission.runway.threshold))
        context.stroke(
            finalPath,
            with: .color(Theme.accent.opacity(0.45)),
            style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
        )

        drawRunway(
            context: context,
            project: project,
            runway: mission.runway,
            color: Theme.accent,
            metersToPt: metersToPt
        )

        let capture = project(mission.runway.threshold)
        let captureR = CGFloat(LandingCriteria.captureRadiusM) * metersToPt
        let captureRect = CGRect(
            x: capture.x - captureR,
            y: capture.y - captureR,
            width: captureR * 2,
            height: captureR * 2
        )
        context.stroke(Path(ellipseIn: captureRect), with: .color(Theme.accent.opacity(0.35)), lineWidth: 1)

        // Other traffic (red), ownship last so it stays on top.
        for tr in mission.trafficStates(at: state.simTime) {
            let p = project(tr.position)
            guard p.x > -20, p.x < size.width + 20, p.y > -20, p.y < size.height + 20 else { continue }
            drawAircraft(context: context, at: p, heading: tr.headingDeg, color: Theme.alertRed.opacity(0.92), size: 6.5)
            context.draw(
                Text(verbatim: "\(Int(tr.altitudeFt))")
                    .font(Theme.instrument(7))
                    .foregroundColor(.white.opacity(0.7)),
                at: CGPoint(x: p.x + 7, y: p.y - 4),
                anchor: .leading
            )
        }

        let ship = project(state.position)
        drawAircraft(context: context, at: ship, heading: state.headingDeg, color: Theme.cyan, size: 8)
    }

    private func drawAircraft(
        context: GraphicsContext,
        at p: CGPoint,
        heading: Double,
        color: Color,
        size: CGFloat
    ) {
        var ctx = context
        ctx.translateBy(x: p.x, y: p.y)
        ctx.rotate(by: .degrees(heading))
        var tri = Path()
        tri.move(to: CGPoint(x: 0, y: -size))
        tri.addLine(to: CGPoint(x: size * 0.7, y: size * 0.7))
        tri.addLine(to: CGPoint(x: -size * 0.7, y: size * 0.7))
        tri.closeSubpath()
        ctx.fill(tri, with: .color(color))
        ctx.stroke(tri, with: .color(.white.opacity(0.35)), lineWidth: 0.5)
    }

    private func drawRunway(
        context: GraphicsContext,
        project: (SIMD2<Double>) -> CGPoint,
        runway: Runway,
        color: Color,
        metersToPt: CGFloat
    ) {
        let len = max(runway.lengthM, 2_400)
        let start = runway.threshold
        let end = runway.threshold + runway.direction * len
        var strip = Path()
        strip.move(to: project(start))
        strip.addLine(to: project(end))
        context.stroke(strip, with: .color(color.opacity(0.9)), lineWidth: 2.5)

        // Arrow tip at the far end = takeoff / landing direction.
        let tip = project(end)
        let dir = runway.direction
        let left = CGPoint(
            x: tip.x - CGFloat(dir.x) * 7 - CGFloat(dir.y) * 4,
            y: tip.y + CGFloat(dir.y) * 7 - CGFloat(dir.x) * 4
        )
        let right = CGPoint(
            x: tip.x - CGFloat(dir.x) * 7 + CGFloat(dir.y) * 4,
            y: tip.y + CGFloat(dir.y) * 7 + CGFloat(dir.x) * 4
        )
        var arrow = Path()
        arrow.move(to: tip)
        arrow.addLine(to: left)
        arrow.addLine(to: right)
        arrow.closeSubpath()
        context.fill(arrow, with: .color(color))

        drawDot(context: context, at: project(runway.threshold), color: color, radius: 2.5)
        _ = metersToPt
    }

    private func drawDot(context: GraphicsContext, at point: CGPoint, color: Color, radius: CGFloat) {
        let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: rect), with: .color(color))
    }
}

/// Solo side panel: optional nav map + instruments + event tape.
struct SoloPilotPanel: View {
    @ObservedObject var game: GameCoordinator
    let state: AircraftState
    var showsMap: Bool = true
    /// When true, only warnings + flight log (距離などは別枠).
    var logsOnly: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(logsOnly ? "記録" : "情報")
                .font(Theme.label(8))
                .foregroundStyle(.white.opacity(0.4))
                .padding(.bottom, 6)

            if showsMap, let mission = game.mission {
                SoloNavMap(
                    mission: mission,
                    state: state,
                    damagePct: state.damagePct,
                    stormOffsets: game.stormOffsets,
                    compactChrome: true
                )
                .frame(maxWidth: .infinity)
                .frame(height: 110)
                .padding(.bottom, 8)
            }

            if !logsOnly {
                SoloNavInstruments(mission: game.mission, state: state)
                divider
                    .padding(.vertical, 8)
            }

            let warnings = soloWarnings(game.activeWarnings)
            if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(warnings, id: \.self) { message in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Theme.lcdAmber)
                                .frame(width: 5, height: 5)
                            Text(message)
                                .font(Theme.instrument(10, weight: .semibold))
                                .foregroundStyle(Theme.lcdAmber)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                }
                .padding(.bottom, 8)
            }

            if !logsOnly {
                Text("記録")
                    .font(Theme.label(7))
                    .foregroundStyle(.white.opacity(0.3))
                    .padding(.bottom, 4)
            }

            let logs = Array(game.flightLog.reversed())
            if logs.isEmpty {
                Text("—")
                    .font(Theme.instrument(11))
                    .foregroundStyle(.white.opacity(0.2))
                Spacer(minLength: 0)
            } else {
                ScrollView(showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(logs) { entry in
                            logRow(entry)
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.instrumentFace)
        .cockpitBezel(cornerRadius: 8)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 1)
    }

    private func logRow(_ entry: FlightLogEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(formatSimTime(entry.time))
                .font(Theme.instrument(9))
                .foregroundStyle(.white.opacity(0.3))
                .monospacedDigit()
                .frame(width: 36, alignment: .leading)

            Text(entry.title)
                .font(Theme.instrument(10, weight: .semibold))
                .foregroundStyle(toneColor(entry.tone).opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 0)
        }
    }

    private func soloWarnings(_ warnings: WarningFlags) -> [String] {
        var messages: [String] = []
        if warnings.contains(.birdStrike) { messages.append("バードストライク") }
        if warnings.contains(.windShear) { messages.append("強風") }
        if warnings.contains(.traffic) { messages.append("他機接近") }
        if warnings.contains(.gearSpeed) { messages.append("車輪超過") }
        if warnings.contains(.storm) { messages.append("雷雲内") }
        if warnings.contains(.turbulence) { messages.append("乱気流") }
        if warnings.contains(.fuel) { messages.append("燃料少") }
        return messages
    }

    private func toneColor(_ tone: FlightLogTone) -> Color {
        switch tone {
        case .good: return Theme.lcdGreen
        case .warn: return Theme.amber
        case .bad: return Theme.alertRed
        case .neutral: return .white.opacity(0.7)
        }
    }
}

/// Solo cabin-announce controls (icon buttons) + live score.
struct SoloAnnounceRail: View {
    @ObservedObject var game: GameCoordinator

    var body: some View {
        VStack(spacing: 3) {
            VStack(spacing: 0) {
                Text("SCORE")
                    .font(Theme.label(5))
                    .foregroundStyle(.white.opacity(0.35))
                Text("\(game.liveSoloScore)")
                    .font(Theme.instrument(11, weight: .bold))
                    .foregroundStyle(Theme.lcdGreen)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.35))
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

            announceIconButton(
                systemName: "fork.knife",
                title: mealTitle,
                active: game.mealJudgmentPending,
                tint: Theme.amber,
                disabled: game.mealAnnounceRemaining <= 0 || game.mealJudgmentPending
            ) {
                game.announceMeal()
            }

            announceIconButton(
                systemName: "person.wave.2.fill",
                title: greetingTitle,
                active: game.greetingPending,
                tint: Theme.lcdGreen,
                disabled: game.greetingAnnounceRemaining <= 0 || game.greetingPending
            ) {
                game.announceGreeting()
            }

            announceIconButton(
                systemName: game.seatbeltFastened ? "figure.seated.seatbelt" : "figure.stand",
                title: game.seatbeltFastened ? "着用指示" : "任意着用",
                active: game.seatbeltFastened,
                tint: game.seatbeltFastened ? Theme.lcdGreen : Theme.alertRed,
                disabled: false
            ) {
                game.toggleSeatbeltAnnounce()
            }

            announceIconButton(
                systemName: game.cabinCallActive ? "bell.fill" : "bell",
                title: cabinCallTitle,
                active: game.cabinCallActive,
                tint: Theme.amber,
                disabled: false
            ) {
                game.answerCabinCall()
            }

            announceIconButton(
                systemName: "airplane.arrival",
                title: landingSoonTitle,
                active: game.landingAnnouncePending,
                tint: Theme.cyan,
                disabled: game.landingAnnounceRemaining <= 0
            ) {
                game.announceLandingSoon()
            }

            Spacer(minLength: 0)
        }
        .padding(4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.instrumentFace)
        .cockpitBezel(cornerRadius: 8)
    }

    private var mealTitle: String {
        if game.mealJudgmentPending {
            return "判定中"
        }
        return "機内食×\(game.mealAnnounceRemaining)"
    }

    /// Net response tally: +1 per answered call, -1 per empty press or ignored
    /// call. Sign matches `GameStats.cabinCallPoints` exactly (both are positive
    /// only above a 50% response rate), so a wasted press is visibly a minus.
    private var cabinCallNet: Int {
        game.cabinCallsAnswered * 2 - game.cabinCallsTotal
    }

    private var cabinCallTitle: String {
        if game.cabinCallActive {
            return "呼び出し中"
        }
        return "客室コール \(cabinCallNet > 0 ? "+" : "")\(cabinCallNet)"
    }

    private var landingSoonTitle: String {
        if game.landingAnnouncePending {
            return "予告中"
        }
        return "まもなく着陸"
    }

    private var greetingTitle: String {
        if game.greetingPending {
            return "挨拶中"
        }
        return "機内挨拶×\(game.greetingAnnounceRemaining)"
    }

    private func announceIconButton(
        systemName: String,
        title: String,
        active: Bool,
        tint: Color,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: systemName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(disabled ? .white.opacity(0.25) : (active ? tint : .white.opacity(0.55)))
                Text(title)
                    .font(Theme.label(5))
                    .foregroundStyle(disabled ? .white.opacity(0.25) : (active ? tint.opacity(0.95) : .white.opacity(0.45)))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.65)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .background(active && !disabled ? tint.opacity(0.18) : Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(active && !disabled ? tint.opacity(0.55) : Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(title)
    }
}

/// Compact nav readouts for the solo status column.
struct SoloNavInstruments: View {
    let mission: Mission?
    let state: AircraftState
    var stackedCards: Bool = false

    var body: some View {
        VStack(spacing: stackedCards ? 6 : 6) {
            if stackedCards {
                statusCard(label: "距離", value: distanceText, accent: Theme.lcdAmber)
                statusCard(
                    label: "着陸",
                    value: "\(arrivalHeading)°",
                    accent: Theme.accent,
                    sub: mission.map(\.runway.name)
                )
                statusCard(
                    label: "損傷",
                    value: String(format: "%.0f%%", state.damagePct),
                    accent: damageAccent
                )
            } else {
                metric(label: "距離", value: distanceText, accent: Theme.lcdAmber)
                metric(
                    label: "着陸",
                    value: "\(arrivalHeading)°",
                    accent: Theme.accent,
                    sub: mission.map(\.runway.name)
                )
                metric(
                    label: "損傷",
                    value: String(format: "%.0f%%", state.damagePct),
                    accent: damageAccent
                )
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var damageAccent: Color {
        if state.damagePct >= 50 { return Theme.alertRed }
        if state.damagePct >= 15 { return Theme.amber }
        return Theme.lcdGreen
    }

    private var distanceText: String {
        guard let mission else { return "—" }
        let m = Geo.distance(state.position, mission.runway.threshold)
        if m >= 1000 {
            return String(format: "%.1f km", m / 1000)
        }
        return "\(Int(m.rounded())) m"
    }

    private var arrivalHeading: String {
        guard let mission else { return "—" }
        return headingLabel(mission.runway.headingDeg)
    }

    private func statusCard(label: String, value: String, accent: Color, sub: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(Theme.label(8))
                .foregroundStyle(.white.opacity(0.4))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(Theme.instrument(16, weight: .bold))
                    .foregroundStyle(accent)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if let sub {
                    Text(sub)
                        .font(Theme.instrument(9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.4))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.instrumentFace)
        .cockpitBezel(cornerRadius: 8)
    }

    private func metric(label: String, value: String, accent: Color, sub: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(Theme.label(9))
                .foregroundStyle(.white.opacity(0.4))
                .frame(width: 32, alignment: .leading)

            Text(value)
                .font(Theme.instrument(16, weight: .bold))
                .foregroundStyle(accent)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Spacer(minLength: 0)

            if let sub {
                Text(sub)
                    .font(Theme.instrument(10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
            }
        }
    }
}
