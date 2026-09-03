import SwiftUI

// MARK: - Header & warnings

struct CockpitHeaderBar: View {
    let simTime: Double
    let clearedToLand: Bool
    var compact: Bool = false
    var isSolo: Bool = false
    var onGround: Bool = false

    var body: some View {
        Group {
            if compact {
                compactBody
            } else {
                standardBody
            }
        }
    }

    private var standardBody: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 2) {
                Text("飛行時間")
                    .font(Theme.label(8))
                    .foregroundStyle(.white.opacity(0.35))
                Text(formatSimTime(simTime))
                    .font(Theme.instrument(14, weight: .bold))
                    .foregroundStyle(Theme.lcdGreen)
            }

            if isSolo, onGround {
                annunciatorLamp("地上", active: true, color: Theme.cyan)
            }
            if clearedToLand {
                annunciatorLamp("着陸", active: true, color: Theme.accent)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Theme.cockpitDash)
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(Theme.bezel.opacity(0.6), lineWidth: 1)
                )
        )
    }

    private var compactBody: some View {
        HStack {
            if isSolo {
                Text("ソロ")
                    .font(Theme.label(8))
                    .foregroundStyle(Theme.cyan.opacity(0.7))
            }
            Spacer(minLength: 0)
            Text(formatSimTime(simTime))
                .font(Theme.instrument(12, weight: .bold))
                .foregroundStyle(Theme.lcdGreen)
        }
    }
}

struct CockpitAnnunciatorBar: View {
    let warnings: WarningFlags

    var body: some View {
        if warnings.isEmpty {
            EmptyView()
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if warnings.contains(.traffic) { annunciatorLamp("他機接近", active: true, color: Theme.alertRed) }
                    if warnings.contains(.terrain) { annunciatorLamp("山が近い", active: true, color: Theme.amber) }
                    if warnings.contains(.altitude) { annunciatorLamp("最低高度", active: true, color: Theme.alertRed) }
                    if warnings.contains(.gearSpeed) { annunciatorLamp("車輪速度", active: true, color: Theme.alertRed) }
                    if warnings.contains(.storm) { annunciatorLamp("雷雲内", active: true, color: Theme.magenta) }
                    if warnings.contains(.turbulence) { annunciatorLamp("乱気流", active: true, color: Theme.amber) }
                    if warnings.contains(.windShear) { annunciatorLamp("強風", active: true, color: Theme.alertRed) }
                    if warnings.contains(.birdStrike) { annunciatorLamp("バード", active: true, color: Theme.alertRed) }
                    if warnings.contains(.damage) { annunciatorLamp("損傷", active: true, color: Theme.amber) }
                    if warnings.contains(.fuel) { annunciatorLamp("燃料少", active: true, color: Theme.alertRed) }
                }
                .padding(.horizontal, 2)
            }
        }
    }
}

func annunciatorLamp(_ label: String, active: Bool, color: Color) -> some View {
    let lamp = CockpitLampColor.matching(color, active: active)
    return HStack(spacing: 5) {
        CockpitLamp(color: lamp, height: 24)
        Text(label)
            .font(Theme.label(9))
            .tracking(0.5)
            .foregroundStyle(lamp.captionColor)
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 3)
    .background(
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(Color.black.opacity(0.5))
            .overlay(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .stroke(Theme.bezel.opacity(active ? 0.9 : 0.5), lineWidth: 1)
            )
    )
}

// MARK: - Annunciator hardware

/// Lit states available from the annunciator pushbutton artwork.
enum CockpitLampColor: String {
    case red = "CockpitLampRed"
    case green = "CockpitLampGreen"
    case white = "CockpitLampWhite"
    case off = "CockpitLampOff"

    /// Nearest lens for a Theme accent; anything unlit falls through to `.off`.
    static func matching(_ color: Color, active: Bool) -> CockpitLampColor {
        guard active else { return .off }
        switch color {
        case Theme.alertRed, Theme.magenta: return .red
        case Theme.lcdGreen, Theme.accent, Theme.cyan: return .green
        default: return .white
        }
    }

    /// Text colour for a caption sitting next to the lamp.
    var captionColor: Color {
        switch self {
        case .red: return Theme.alertRed
        case .green: return Theme.lcdGreen
        case .white: return .white.opacity(0.9)
        case .off: return .white.opacity(0.35)
        }
    }
}

/// Annunciator pushbutton: lit lens on top, press pad below. Artwork is 0.705:1 (w:h).
struct CockpitLamp: View {
    let color: CockpitLampColor
    var height: CGFloat = 26

    var body: some View {
        Image(color.rawValue)
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .scaledToFit()
            .frame(height: height)
            .accessibilityHidden(true)
    }
}

/// Moulded grip knob shared by the throttle and the systems levers.
/// The artwork is always used upright — grip slots run across the direction of travel
/// whichever way the track points, so it is never rotated.
struct CockpitLeverKnob: View {
    /// Width-to-height ratio of the artwork.
    static let aspect: CGFloat = 1.5

    let width: CGFloat
    let height: CGFloat

    var body: some View {
        Image("CockpitLeverKnob")
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}

// MARK: - Primary flight display cluster

struct CockpitPrimaryFlightDisplay: View {
    let state: AircraftState
    var compact: Bool = false

    var body: some View {
        HStack(spacing: compact ? 4 : 6) {
            CockpitTapeGauge(
                label: "速度",
                value: state.speedKt,
                unit: "kt",
                range: 0...320,
                step: compact ? 20 : 10,
                accent: Theme.lcdGreen
            )
            .frame(width: compact ? 48 : 58)

            CockpitAttitudeIndicator(bankDeg: state.bankDeg, pitchDeg: state.pitchDeg)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: compact ? 4 : 6) {
                CockpitTapeGauge(
                    label: "高度",
                    value: state.altitudeFt,
                    unit: "ft",
                    range: 0...12_000,
                    step: compact ? 500 : 200,
                    accent: Theme.lcdAmber
                )
                CockpitVSIGauge(verticalSpeedFpm: state.verticalSpeedFpm, compact: compact)
                    .frame(height: compact ? 36 : 48)
            }
            .frame(width: compact ? 48 : 58)
        }
        .cockpitBezel(cornerRadius: 8)
    }
}

struct CockpitTapeGauge: View {
    let label: String
    let value: Double
    let unit: String
    let range: ClosedRange<Double>
    let step: Double
    var accent: Color = Theme.lcdGreen

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let pixelsPerUnit = h / (step * 4)
            let centerY = h / 2
            let offset = CGFloat(value) * pixelsPerUnit

            ZStack {
                Theme.instrumentFace

                Canvas { context, size in
                    let midX = size.width / 2
                    let start = value - step * 8
                    let end = value + step * 8
                    var tick = (start / step).rounded(.down) * step
                    while tick <= end {
                        let y = centerY + CGFloat(tick - value) * pixelsPerUnit
                        let major = Int(tick) % Int(step * 5) == 0
                        let half: CGFloat = major ? midX - 6 : midX - 12
                        var path = Path()
                        path.move(to: CGPoint(x: midX - half, y: y))
                        path.addLine(to: CGPoint(x: midX + half, y: y))
                        context.stroke(
                            path,
                            with: .color(.white.opacity(major ? 0.55 : 0.25)),
                            lineWidth: major ? 1.5 : 1
                        )
                        if major {
                            let digits = "\(Int(tick))".count
                            let tickFont: CGFloat = digits >= 5 ? 7 : 8
                            let text = Text("\(Int(tick))")
                                .font(Theme.instrument(tickFont))
                                .foregroundStyle(.white.opacity(0.45))
                            context.draw(text, at: CGPoint(x: 4, y: y), anchor: .leading)
                        }
                        tick += step
                    }
                }

                // Bug window
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(accent.opacity(0.15))
                        .frame(height: 24)
                        .overlay(
                            HStack(spacing: 1) {
                                Text("\(Int(value))")
                                    .font(Theme.instrument(bugFontSize, weight: .bold))
                                    .foregroundStyle(accent)
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.55)
                                Text(unit)
                                    .font(Theme.instrument(7))
                                    .foregroundStyle(accent.opacity(0.6))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            .padding(.horizontal, 2)
                        )
                        .overlay(
                            Rectangle()
                                .stroke(accent.opacity(0.7), lineWidth: 1)
                        )
                }
                .frame(maxHeight: .infinity, alignment: .center)
                .offset(y: -offset * 0) // tape scrolls via canvas; bug stays fixed
            }
            .clipShape(Rectangle())
            .overlay(alignment: .top) {
                Text(label)
                    .font(Theme.label(8))
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.top, 4)
            }
        }
    }

    private var bugFontSize: CGFloat {
        let digits = "\(Int(value))".count
        if digits >= 5 { return 11 }
        if step >= 200 { return 13 }
        return 15
    }
}

struct CockpitVSIGauge: View {
    let verticalSpeedFpm: Double
    var compact: Bool = false
    var showBezel: Bool = true

    var body: some View {
        GeometryReader { geo in
            let mid = geo.size.width / 2
            let travel = geo.size.height / 2 - 6
            let clamped = clamp(verticalSpeedFpm, -2500, 2500)
            let y = -CGFloat(clamped / 2500) * travel

            ZStack {
                Theme.instrumentFace

                Path { p in
                    p.move(to: CGPoint(x: mid, y: 4))
                    p.addLine(to: CGPoint(x: mid, y: geo.size.height - 4))
                }
                .stroke(Color.white.opacity(0.15), lineWidth: 1)

                ForEach([-2, -1, 1, 2], id: \.self) { mark in
                    let my = geo.size.height / 2 + CGFloat(mark) * travel / 2.5
                    Path { p in
                        p.move(to: CGPoint(x: mid - 6, y: my))
                        p.addLine(to: CGPoint(x: mid + 6, y: my))
                    }
                    .stroke(Color.white.opacity(0.2), lineWidth: 1)
                }

                // Pointer
                Path { p in
                    let cy = geo.size.height / 2 + y
                    p.move(to: CGPoint(x: mid - 10, y: cy))
                    p.addLine(to: CGPoint(x: mid, y: cy - (verticalSpeedFpm >= 0 ? 6 : -6)))
                    p.addLine(to: CGPoint(x: mid + 10, y: cy))
                }
                .fill(verticalSpeedFpm >= 0 ? Theme.lcdGreen : Theme.alertRed)

                Text("昇降")
                    .font(Theme.label(7))
                    .foregroundStyle(.white.opacity(0.35))
                    .position(x: mid, y: 8)
            }
            .modifier(VSIGaugeBezel(show: showBezel))
        }
    }
}

private struct VSIGaugeBezel: ViewModifier {
    let show: Bool

    func body(content: Content) -> some View {
        if show {
            content.cockpitBezel(cornerRadius: 4)
        } else {
            content
        }
    }
}

struct CockpitHeadingStrip: View {
    let headingDeg: Double
    var accent: Color = Theme.amber

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let center = w / 2
            let pxPerDeg = w / 70
            let tickBase = h - max(6, h * 0.22)
            let labelY = max(3, h * 0.12)
            let readoutY = h - max(8, h * 0.28)
            let fontSize = max(9, min(13, h * 0.28))

            ZStack {
                Theme.instrumentFace

                Canvas { context, size in
                    let start = headingDeg - 50
                    let end = headingDeg + 50
                    var deg = (start / 5).rounded(.down) * 5
                    while deg <= end {
                        let normalized = deg.truncatingRemainder(dividingBy: 360)
                        let display = normalized < 0 ? normalized + 360 : normalized
                        let x = center + CGFloat(deg - headingDeg) * pxPerDeg
                        let major = Int(display) % 10 == 0
                        var tick = Path()
                        let tickH: CGFloat = major ? min(14, h * 0.38) : min(8, h * 0.22)
                        tick.move(to: CGPoint(x: x, y: tickBase - tickH))
                        tick.addLine(to: CGPoint(x: x, y: tickBase))
                        context.stroke(
                            tick,
                            with: .color(.white.opacity(major ? 0.7 : 0.3)),
                            lineWidth: major ? 1.5 : 1
                        )
                        if major {
                            let text = Text(headingLabel(display))
                                .font(Theme.instrument(fontSize - 2, weight: .bold))
                                .foregroundStyle(.white.opacity(0.55))
                            context.draw(text, at: CGPoint(x: x, y: labelY), anchor: .top)
                        }
                        deg += 5
                    }
                }

                // Lubber line + readout
                VStack(spacing: 0) {
                    Triangle()
                        .fill(accent)
                        .frame(width: 10, height: 6)
                    Rectangle()
                        .fill(accent)
                        .frame(width: 2, height: max(8, h - 22))
                }
                .position(x: center, y: h / 2)

                Text("\(headingLabel(headingDeg))°")
                    .font(Theme.instrument(fontSize + 2, weight: .bold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.instrumentFace.opacity(0.9))
                    .overlay(
                        RoundedRectangle(cornerRadius: 2)
                            .stroke(accent.opacity(0.5), lineWidth: 1)
                    )
                    .position(x: center, y: readoutY)
            }
        }
        .cockpitBezel(cornerRadius: 6)
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Attitude indicator

struct CockpitAttitudeIndicator: View {
    let bankDeg: Double
    let pitchDeg: Double

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                Theme.instrumentFace

                Canvas { context, canvasSize in
                    let mid = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                    context.translateBy(x: mid.x, y: mid.y)
                    context.rotate(by: .degrees(bankDeg))
                    let pitchOffset = pitchDeg * 3.8
                    context.translateBy(x: 0, y: pitchOffset)

                    context.fill(
                        Path(CGRect(x: -500, y: -500, width: 1000, height: 500)),
                        with: .color(Theme.sky)
                    )
                    context.fill(
                        Path(CGRect(x: -500, y: 0, width: 1000, height: 500)),
                        with: .color(Theme.ground)
                    )

                    var horizon = Path()
                    horizon.move(to: CGPoint(x: -500, y: 0))
                    horizon.addLine(to: CGPoint(x: 500, y: 0))
                    context.stroke(horizon, with: .color(.white), lineWidth: 2.5)

                    for step in stride(from: -30, through: 30, by: 10) where step != 0 {
                        let y = -Double(step) * 3.8
                        let half: CGFloat = abs(step) <= 10 ? 32 : (abs(step) <= 20 ? 22 : 14)
                        var line = Path()
                        line.move(to: CGPoint(x: -half, y: y))
                        line.addLine(to: CGPoint(x: half, y: y))
                        context.stroke(line, with: .color(.white.opacity(0.75)), lineWidth: 1)
                        let label = Text("\(abs(step))")
                            .font(Theme.instrument(8))
                            .foregroundStyle(.white.opacity(0.6))
                        context.draw(label, at: CGPoint(x: half + 10, y: y), anchor: .leading)
                    }
                }

                // Roll scale arc (fixed)
                rollScale(size: size)

                // Aircraft reference symbol (fixed)
                aircraftSymbol(in: geo.size)

                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: 1.5)
                    .frame(width: size * 0.88, height: size * 0.88)
            }
        }
    }

    private func rollScale(size: CGFloat) -> some View {
        ZStack {
            ForEach([0, 10, 20, 30, 45, 60], id: \.self) { deg in
                ForEach([-1, 1], id: \.self) { sign in
                    RollTick(degrees: Double(sign * deg), radius: size * 0.42)
                }
            }
            RollPointer()
                .rotationEffect(.degrees(bankDeg))
        }
    }

    private func aircraftSymbol(in size: CGSize) -> some View {
        let cx = size.width / 2
        let cy = size.height / 2
        return ZStack {
            Path { p in
                p.move(to: CGPoint(x: cx - 48, y: cy))
                p.addLine(to: CGPoint(x: cx - 14, y: cy))
                p.move(to: CGPoint(x: cx + 14, y: cy))
                p.addLine(to: CGPoint(x: cx + 48, y: cy))
            }
            .stroke(Theme.amber, style: StrokeStyle(lineWidth: 3, lineCap: .round))

            Path { p in
                p.move(to: CGPoint(x: cx, y: cy))
                p.addLine(to: CGPoint(x: cx, y: cy + 16))
            }
            .stroke(Theme.amber, style: StrokeStyle(lineWidth: 3, lineCap: .round))

            Circle()
                .fill(Theme.amber)
                .frame(width: 6, height: 6)
                .position(x: cx, y: cy)
        }
    }
}

private struct RollTick: View {
    let degrees: Double
    let radius: CGFloat

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(abs(degrees) >= 30 ? 0.75 : 0.45))
            .frame(width: abs(degrees) >= 45 ? 3 : 2, height: abs(degrees) >= 30 ? 12 : 8)
            .offset(y: -radius)
            .rotationEffect(.degrees(degrees))
    }
}

private struct RollPointer: View {
    var body: some View {
        Triangle()
            .fill(Theme.amber)
            .frame(width: 14, height: 10)
            .offset(y: -38)
    }
}

// MARK: - Controls

struct CockpitYoke: View {
    @Binding var controls: ManualFlightControls

    var body: some View {
        VStack(spacing: 4) {
            Text("操縦")
                .font(Theme.label(8))
                .foregroundStyle(.white.opacity(0.35))

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let travelX = w * 0.22
                let travelY = h * 0.18
                let ox = controls.roll * travelX
                let oy = -controls.pitch * travelY

                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.yokeFace)

                    Image("CockpitYoke")
                        .resizable()
                        .interpolation(.high)
                        .antialiased(true)
                        .scaledToFit()
                        .frame(maxWidth: w * 0.95, maxHeight: h)
                        .offset(x: ox, y: oy)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let center = CGPoint(x: w / 2, y: h / 2)
                                controls.roll = clamp(Double((value.location.x - center.x) / travelX), -1, 1)
                                controls.pitch = clamp(Double((center.y - value.location.y) / travelY), -1, 1)
                            }
                            .onEnded { _ in
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.75)) {
                                    controls.roll = 0
                                    controls.pitch = 0
                                }
                            }
                    )
            }
        }
        .padding(8)
        .cockpitBezel(cornerRadius: 8, face: Theme.yokeFace)
    }
}

struct CockpitThrottleQuadrant: View {
    @Binding var controls: ManualFlightControls
    var compact: Bool = false
    var vertical: Bool = false

    private let detents: [(label: String, value: Double)] = [
        ("最小", 0),
        ("上昇", 0.45),
        ("巡航", 0.57),
        ("最大", 1),
    ]

    private var trackHeight: CGFloat { compact ? 32 : 40 }
    /// Knob short axis when the quadrant lies flat; the long axis follows the artwork ratio.
    private var handleHeight: CGFloat { trackHeight - 8 }
    private var handleWidth: CGFloat { handleHeight * CockpitLeverKnob.aspect }

    var body: some View {
        Group {
            if vertical {
                verticalBody
            } else {
                horizontalBody
            }
        }
        .padding(compact ? 6 : 8)
        .cockpitBezel(cornerRadius: 8)
    }

    private var horizontalBody: some View {
        VStack(spacing: compact ? 4 : 6) {
            HStack {
                Text("出力")
                    .font(Theme.label(8))
                    .foregroundStyle(.white.opacity(0.35))
                Spacer(minLength: 0)
                Text("\(Int(controls.throttle * 100))%")
                    .font(Theme.instrument(compact ? 14 : 18, weight: .bold))
                    .foregroundStyle(Theme.lcdAmber)
            }

            GeometryReader { geo in
                let trackW = geo.size.width
                let travel = max(1, trackW - handleWidth)
                let knobX = controls.throttle * travel

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.black.opacity(0.5))
                        .overlay(
                            Capsule()
                                .stroke(Theme.bezel, lineWidth: 1)
                        )

                    Capsule()
                        .fill(Theme.lcdAmber.opacity(0.28))
                        .frame(width: max(handleWidth * 0.5, knobX + handleWidth * 0.5))

                    if !compact {
                        ForEach(detents, id: \.label) { detent in
                            let x = detent.value * travel + handleWidth * 0.5
                            VStack(spacing: 2) {
                                Text(detent.label)
                                    .font(Theme.label(6))
                                    .foregroundStyle(.white.opacity(0.28))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Rectangle()
                                    .fill(Theme.amber.opacity(0.35))
                                    .frame(width: 1, height: 8)
                            }
                            .offset(x: x - 1)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 2)
                        }
                    }

                    CockpitLeverKnob(width: handleWidth, height: handleHeight)
                        .offset(x: knobX)
                }
                .frame(height: trackHeight)
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let next = Double(value.location.x / travel)
                            controls.throttle = clamp(next, 0, 1)
                        }
                )
            }
            .frame(height: trackHeight)
        }
    }

    private var verticalBody: some View {
        VStack(spacing: compact ? 3 : 6) {
            Text("出力")
                .font(Theme.label(7))
                .foregroundStyle(.white.opacity(0.35))

            Text("\(Int(controls.throttle * 100))%")
                .font(Theme.instrument(compact ? 12 : 16, weight: .bold))
                .foregroundStyle(Theme.lcdAmber)
                .minimumScaleFactor(0.7)
                .lineLimit(1)

            GeometryReader { geo in
                let trackH = geo.size.height
                // Knob spans the rail and stays short along the travel axis.
                let knobW = max(18, geo.size.width - 8)
                let knobH = knobW / CockpitLeverKnob.aspect
                let travel = max(1, trackH - knobH)
                let knobY = (1 - controls.throttle) * travel

                ZStack(alignment: .top) {
                    Capsule()
                        .fill(Color.black.opacity(0.5))
                        .overlay(
                            Capsule()
                                .stroke(Theme.bezel, lineWidth: 1)
                        )

                    Capsule()
                        .fill(Theme.lcdAmber.opacity(0.28))
                        .frame(height: max(knobH * 0.4, CGFloat(controls.throttle) * trackH))
                        .frame(maxHeight: .infinity, alignment: .bottom)

                    CockpitLeverKnob(width: knobW, height: knobH)
                        .offset(y: knobY)
                }
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let next = 1 - Double(value.location.y / travel)
                            controls.throttle = clamp(next, 0, 1)
                        }
                )
            }
            .frame(maxHeight: .infinity)
        }
    }

}

// MARK: - Fuel

struct CockpitFuelPanel: View {
    let fuelPct: Double
    let lastSharedPct: Int?
    let canShare: Bool
    let onShare: () -> Void
    var compact: Bool = false
    var vertical: Bool = false
    var hideShare: Bool = false

    var body: some View {
        Group {
            if vertical {
                verticalBody
            } else if compact {
                compactBody
            } else {
                standardBody
            }
        }
        .cockpitBezel(cornerRadius: compact || vertical ? 6 : 8)
        .accessibilityLabel(hideShare
            ? "燃料 \(Int(fuelPct))パーセント"
            : "燃料 \(Int(fuelPct))パーセント、管制官へ共有")
    }

    private var standardBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("燃料")
                .font(Theme.label(8))
                .foregroundStyle(.white.opacity(0.35))

            HStack(alignment: .lastTextBaseline, spacing: 2) {
                Text("\(Int(fuelPct))")
                    .font(Theme.instrument(22, weight: .bold))
                    .foregroundStyle(fuelPct < 25 ? Theme.alertRed : Theme.lcdAmber)
                Text("%")
                    .font(Theme.instrument(10))
                    .foregroundStyle(Theme.lcdAmber.opacity(0.5))
            }

            fuelBar(height: 8)

            if !hideShare {
                Text(lastSharedPct.map { "共有済 \($0)%" } ?? "未共有")
                    .font(Theme.caption2)
                    .foregroundStyle(.white.opacity(0.35))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                fuelShareButton(compact: false)
            }
        }
        .padding(10)
    }

    private var compactBody: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("燃料")
                    .font(Theme.label(7))
                    .foregroundStyle(.white.opacity(0.35))
                Spacer(minLength: 0)
                Text("\(Int(fuelPct))")
                    .font(Theme.instrument(14, weight: .bold))
                    .foregroundStyle(fuelPct < 25 ? Theme.alertRed : Theme.lcdAmber)
                Text("%")
                    .font(Theme.instrument(8))
                    .foregroundStyle(Theme.lcdAmber.opacity(0.5))
            }

            fuelBar(height: 4)

            if !hideShare {
                Text(lastSharedPct.map { "済\($0)%" } ?? "未")
                    .font(Theme.label(7))
                    .foregroundStyle(.white.opacity(0.32))
                    .lineLimit(1)

                fuelShareButton(compact: true)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
    }

    private var verticalBody: some View {
        VStack(spacing: 4) {
            Text("燃料")
                .font(Theme.label(7))
                .foregroundStyle(.white.opacity(0.35))

            Text("\(Int(fuelPct))%")
                .font(Theme.instrument(12, weight: .bold))
                .foregroundStyle(fuelPct < 25 ? Theme.alertRed : Theme.lcdAmber)
                .minimumScaleFactor(0.7)
                .lineLimit(1)

            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color.black.opacity(0.4))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: fuelPct < 25
                                    ? [Theme.alertRed, Theme.alertRed.opacity(0.6)]
                                    : [Theme.lcdAmber, Theme.amber.opacity(0.7)],
                                startPoint: .bottom,
                                endPoint: .top
                            )
                        )
                        .frame(height: max(3, geo.size.height * fuelPct / 100))
                }
            }
            .frame(maxHeight: .infinity)

            if !hideShare {
                Text(lastSharedPct.map { "済\($0)%" } ?? "未")
                    .font(Theme.label(7))
                    .foregroundStyle(.white.opacity(0.32))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                fuelShareButton(compact: true)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 6)
    }

    private func fuelShareButton(compact: Bool) -> some View {
        PilotChipButton(
            title: canShare ? (lastSharedPct == nil ? "共有" : "再共有") : "不可",
            isActive: false,
            accent: Theme.lcdAmber,
            isEnabled: canShare,
            isAction: true,
            compact: compact,
            action: onShare
        )
    }

    private func fuelBar(height: CGFloat) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.black.opacity(0.4))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: fuelPct < 25
                                ? [Theme.alertRed, Theme.alertRed.opacity(0.6)]
                                : [Theme.lcdAmber, Theme.amber.opacity(0.7)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(3, geo.size.width * fuelPct / 100))
            }
        }
        .frame(height: height)
    }
}

// MARK: - Info panel

struct CockpitInfoPanel: View {
    @ObservedObject var game: GameCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("DATALINK")
                    .font(Theme.label(9))
                    .tracking(1.4)
                    .foregroundStyle(Theme.lcdGreen.opacity(0.55))
                Rectangle()
                    .fill(Theme.lcdGreen.opacity(0.18))
                    .frame(height: 1)
            }
            .padding(.bottom, 10)

            ScrollView(showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let displayed = displayedInstruction {
                        instructionBlock(displayed.instruction, status: displayed.status)
                    }

                    if game.clearedToLand {
                        tapeLine(
                            mark: "OK",
                            markColor: Theme.lcdGreen,
                            title: "着陸許可",
                            detail: game.aircraftSystems.isLandingConfigured
                                ? "着陸条件を確認"
                                : "車輪とフラップを展開",
                            titleColor: Theme.lcdGreen
                        )
                    }

                    let warnings = activeWarningMessages(game.activeWarnings)
                    ForEach(warnings, id: \.self) { message in
                        tapeLine(
                            mark: "WRN",
                            markColor: Theme.lcdAmber,
                            title: message,
                            detail: nil,
                            titleColor: Theme.lcdAmber
                        )
                    }

                    let logs = Array(game.flightLog.reversed())
                    ForEach(logs) { entry in
                        tapeLine(
                            mark: toneMark(entry.tone),
                            markColor: toneColor(entry.tone).opacity(0.7),
                            title: entry.title,
                            detail: entry.detail,
                            titleColor: .white.opacity(0.72)
                        )
                    }

                    if displayedInstruction == nil && warnings.isEmpty && logs.isEmpty && !game.clearedToLand {
                        Text("NO MSG")
                            .font(Theme.instrument(12))
                            .foregroundStyle(Theme.lcdGreen.opacity(0.28))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 16)
                    }
                }
            }

            if game.inbox.first != nil {
                PilotChipButton(
                    title: "指示を拒否",
                    isActive: false,
                    accent: Theme.alertRed,
                    // A refusal the ATC never receives would leave the two
                    // sides disagreeing about the instruction.
                    isEnabled: !game.activeWarnings.contains(.storm) && !game.linkInterrupted,
                    isAction: true,
                    action: {
                        if let current = game.inbox.first {
                            game.rejectInstruction(current)
                        }
                    }
                )
                .padding(.top, 10)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.instrumentFace)
        .cockpitBezel(cornerRadius: 8)
    }

    private var displayedInstruction: (instruction: Instruction, status: InstructionDisplayStatus)? {
        if let current = game.inbox.first {
            return (current, .pending)
        }
        if let last = game.lastResponse {
            let status: InstructionDisplayStatus = last.response == .wilco ? .acknowledged : .rejected
            return (last.instruction, status)
        }
        return nil
    }

    private func instructionBlock(_ instruction: Instruction, status: InstructionDisplayStatus) -> some View {
        let color = status.color
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(status.mark)
                    .font(Theme.instrument(9, weight: .bold))
                    .foregroundStyle(color)
                    .frame(width: 28, alignment: .leading)
                Text(instruction.text)
                    .font(Theme.instrument(15, weight: .bold))
                    .foregroundStyle(color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if status == .pending, game.inbox.count > 1 {
                Text("  +\(game.inbox.count - 1) QUEUED")
                    .font(Theme.instrument(10))
                    .foregroundStyle(color.opacity(0.55))
            }

            Rectangle()
                .fill(color.opacity(0.25))
                .frame(height: 1)
                .padding(.top, 6)
                .padding(.bottom, 4)
        }
        .padding(.bottom, 4)
    }

    private func tapeLine(
        mark: String,
        markColor: Color,
        title: String,
        detail: String?,
        titleColor: Color
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(mark)
                .font(Theme.instrument(9, weight: .bold))
                .foregroundStyle(markColor)
                .frame(width: 28, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(Theme.instrument(12, weight: .semibold))
                    .foregroundStyle(titleColor)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(Theme.instrument(10))
                        .foregroundStyle(.white.opacity(0.4))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private enum InstructionDisplayStatus {
        case pending
        case acknowledged
        case rejected

        var color: Color {
            switch self {
            case .pending: return Theme.lcdAmber
            case .acknowledged: return Theme.lcdGreen
            case .rejected: return Theme.alertRed
            }
        }

        var mark: String {
            switch self {
            case .pending: return "ATC"
            case .acknowledged: return "ACK"
            case .rejected: return "UNB"
            }
        }
    }

    private func toneMark(_ tone: FlightLogTone) -> String {
        switch tone {
        case .good: return "OK"
        case .warn: return "WRN"
        case .bad: return "BAD"
        case .neutral: return "MSG"
        }
    }

    private func toneColor(_ tone: FlightLogTone) -> Color {
        switch tone {
        case .good: return Theme.lcdGreen
        case .warn: return Theme.amber
        case .bad: return Theme.alertRed
        case .neutral: return Theme.cyan
        }
    }

    private func activeWarningMessages(_ warnings: WarningFlags) -> [String] {
        var messages: [String] = []
        if warnings.contains(.traffic) { messages.append("他機が接近しています") }
        if warnings.contains(.terrain) { messages.append("山が近い") }
        if warnings.contains(.altitude) { messages.append("最低高度を下回っています") }
        if warnings.contains(.gearSpeed) { messages.append("車輪の速度制限を超過") }
        if warnings.contains(.storm) { messages.append("雷雲内 — 通信途絶") }
        if warnings.contains(.turbulence) { messages.append("乱気流 — 機体が揺れています") }
        if warnings.contains(.windShear) { messages.append("強風") }
        if warnings.contains(.birdStrike) { messages.append("バードストライク影響中") }
        if warnings.contains(.damage) { messages.append("機体損傷 — 操作性が低下") }
        if warnings.contains(.fuel) { messages.append("燃料が少ない") }
        return messages
    }
}

// Legacy alias
typealias CockpitCDU = CockpitInfoPanel
