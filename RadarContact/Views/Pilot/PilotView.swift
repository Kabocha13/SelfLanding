import SwiftUI

struct PilotView: View {
    @ObservedObject var game: GameCoordinator

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height

            if let state = game.pilotState {
                Group {
                    if isLandscape {
                        landscapeCockpit(state)
                    } else {
                        portraitCockpit(state)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            } else {
                ProgressView().tint(Theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(cockpitBackground)
        .foregroundStyle(.white)
        .onAppear { OrientationLock.lockPilotFlight() }
        .onDisappear { OrientationLock.lockPortrait() }
    }

    private var cockpitBackground: some View {
        ZStack {
            Theme.cockpitDash.ignoresSafeArea()
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.09, blue: 0.12),
                    Theme.cockpitDash,
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }

    // MARK: - Landscape

    private func landscapeCockpit(_ state: AircraftState) -> some View {
        let gaugeWidth: CGFloat = 54
        let systemsWidth: CGFloat = 52
        let yokeWidth: CGFloat = 280

        return VStack(spacing: 4) {
            CockpitHeaderBar(
                simTime: state.simTime,
                clearedToLand: game.clearedToLand,
                compact: true
            )

            HStack(alignment: .top, spacing: 6) {
                CockpitTapeGauge(
                    label: "速度",
                    value: state.speedKt,
                    unit: "kt",
                    range: 0...320,
                    step: 10,
                    accent: Theme.lcdGreen
                )
                .frame(width: gaugeWidth)
                .frame(maxHeight: .infinity)
                .cockpitBezel(cornerRadius: 8)

                VStack(spacing: 4) {
                    CockpitAttitudeIndicator(bankDeg: state.bankDeg, pitchDeg: state.pitchDeg)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    CockpitHeadingStrip(headingDeg: state.headingDeg)
                        .frame(height: 36)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .cockpitBezel(cornerRadius: 8)

                VStack(spacing: 4) {
                    CockpitTapeGauge(
                        label: "高度",
                        value: state.altitudeFt,
                        unit: "ft",
                        range: 0...12_000,
                        step: 200,
                        accent: Theme.lcdAmber
                    )
                    CockpitVSIGauge(verticalSpeedFpm: state.verticalSpeedFpm, compact: true, showBezel: false)
                        .frame(height: 40)
                }
                .frame(width: gaugeWidth)
                .frame(maxHeight: .infinity)
                .cockpitBezel(cornerRadius: 8)

                CockpitSystemsSidebar(
                    systems: $game.aircraftSystems,
                    clearedToLand: game.clearedToLand
                )
                .frame(width: systemsWidth)
            }
            .frame(maxHeight: .infinity)

            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 6) {
                    CockpitFuelPanel(
                        fuelPct: state.fuelPct,
                        lastSharedPct: game.lastSharedFuelPct,
                        canShare: !game.activeWarnings.contains(.storm),
                        onShare: game.shareFuel,
                        compact: true
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    CockpitThrottleQuadrant(controls: $game.flightControls, compact: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                CockpitYoke(controls: $game.flightControls)
                    .frame(width: yokeWidth)
                    .frame(maxHeight: .infinity)

                CockpitInfoPanel(game: game)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: 175)
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    // MARK: - Portrait

    private func portraitCockpit(_ state: AircraftState) -> some View {
        let sideWidth: CGFloat = 52
        let gaugeWidth: CGFloat = 54

        return VStack(spacing: 6) {
            CockpitHeaderBar(
                simTime: state.simTime,
                clearedToLand: game.clearedToLand,
                compact: true
            )

            VStack(spacing: 6) {
                HStack(alignment: .top, spacing: 6) {
                    CockpitTapeGauge(
                        label: "速度",
                        value: state.speedKt,
                        unit: "kt",
                        range: 0...320,
                        step: 20,
                        accent: Theme.lcdGreen
                    )
                    .frame(width: gaugeWidth)
                    .frame(maxHeight: .infinity)
                    .cockpitBezel(cornerRadius: 8)

                    VStack(spacing: 4) {
                        CockpitAttitudeIndicator(bankDeg: state.bankDeg, pitchDeg: state.pitchDeg)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        CockpitHeadingStrip(headingDeg: state.headingDeg)
                            .frame(height: 32)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .cockpitBezel(cornerRadius: 8)

                    CockpitTapeGauge(
                        label: "高度",
                        value: state.altitudeFt,
                        unit: "ft",
                        range: 0...12_000,
                        step: 500,
                        accent: Theme.lcdAmber
                    )
                    .frame(width: gaugeWidth)
                    .frame(maxHeight: .infinity)
                    .cockpitBezel(cornerRadius: 8)
                }
                .frame(maxHeight: .infinity)

                HStack(alignment: .top, spacing: 6) {
                    CockpitThrottleQuadrant(
                        controls: $game.flightControls,
                        compact: true,
                        vertical: true
                    )
                    .frame(width: sideWidth)
                    .frame(maxHeight: .infinity)

                    CockpitYoke(controls: $game.flightControls)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    CockpitSystemsSidebar(
                        systems: $game.aircraftSystems,
                        clearedToLand: game.clearedToLand
                    )
                    .frame(width: sideWidth)
                }
                .frame(maxHeight: .infinity)

                HStack(alignment: .top, spacing: 6) {
                    CockpitFuelPanel(
                        fuelPct: state.fuelPct,
                        lastSharedPct: game.lastSharedFuelPct,
                        canShare: !game.activeWarnings.contains(.storm),
                        onShare: game.shareFuel,
                        compact: true,
                        vertical: true
                    )
                    .frame(width: sideWidth)
                    .frame(maxHeight: .infinity)

                    CockpitInfoPanel(game: game)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }
}

// MARK: - Shared button style

struct PilotChipButton: View {
    let title: String
    var isActive: Bool
    var accent: Color = Theme.cyan
    var isEnabled: Bool = true
    var isAction: Bool = false
    var compact: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font((compact ? Theme.caption2 : Theme.caption).weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, compact ? 5 : 10)
                .foregroundStyle(foregroundColor)
                .background(backgroundColor)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(borderColor, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
    }

    private var foregroundColor: Color {
        guard isEnabled else { return .white.opacity(0.35) }
        if isActive { return .black }
        if isAction { return accent }
        return .white.opacity(0.85)
    }

    private var backgroundColor: Color {
        guard isEnabled else { return Color.white.opacity(0.06) }
        if isActive { return accent }
        return Theme.instrumentFace
    }

    private var borderColor: Color {
        guard isEnabled else { return Theme.bezel.opacity(0.5) }
        if isActive || isAction { return accent.opacity(isActive ? 1 : 0.55) }
        return Theme.bezel
    }
}
