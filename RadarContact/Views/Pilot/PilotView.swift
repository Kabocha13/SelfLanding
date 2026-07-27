import SwiftUI

struct PilotView: View {
    @ObservedObject var game: GameCoordinator

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height

            if let state = game.pilotState {
                Group {
                    if game.isSolo {
                        soloLandscapeCockpit(
                            state,
                            safeLeading: geo.safeAreaInsets.leading,
                            safeTrailing: geo.safeAreaInsets.trailing
                        )
                    } else if isLandscape {
                        coopLandscapeCockpit(state)
                    } else {
                        portraitCockpit(state)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            } else {
                ProgressView().tint(Theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(cockpitBackground)
        .foregroundStyle(.white)
        .onAppear {
            if game.isSolo {
                OrientationLock.lockLandscape()
            } else {
                OrientationLock.lockPilotFlight()
            }
        }
        .onDisappear {
            if !game.isSolo {
                OrientationLock.lockPortrait()
            }
        }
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

    // MARK: - Solo (landscape-only)
    //
    // Sketch:
    //   [燃料][出力][  姿勢  ][距離/着陸/損傷]
    //   [マップ][ 操縦 ][ 記録 ][アナウンス]

    private func soloLandscapeCockpit(
        _ state: AircraftState,
        safeLeading: CGFloat,
        safeTrailing: CGFloat
    ) -> some View {
        let gap: CGFloat = 6
        let fuelRail: CGFloat = 72
        let powerRail: CGFloat = 64
        let statusRail: CGFloat = 110

        return VStack(spacing: gap) {
            HStack(spacing: gap) {
                CockpitFuelPanel(
                    fuelPct: state.fuelPct,
                    lastSharedPct: nil,
                    canShare: false,
                    onShare: {},
                    vertical: true,
                    hideShare: true
                )
                .frame(width: fuelRail)
                .frame(maxHeight: .infinity)

                CockpitThrottleQuadrant(
                    controls: $game.flightControls,
                    compact: true,
                    vertical: true
                )
                .frame(width: powerRail)
                .frame(maxHeight: .infinity)

                soloAttitudePanel(state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                SoloNavInstruments(mission: game.mission, state: state, stackedCards: true)
                    .frame(width: statusRail)
                    .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
            .frame(minHeight: 0)

            HStack(spacing: gap) {
                if let mission = game.mission {
                    SoloNavMap(
                        mission: mission,
                        state: state,
                        damagePct: state.damagePct,
                        stormOffsets: game.stormOffsets,
                        compactChrome: true
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(minHeight: 0)
                    .cockpitBezel(cornerRadius: 8)
                }

                CockpitYoke(controls: $game.flightControls)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(minHeight: 0)

                HStack(spacing: gap) {
                    SoloPilotPanel(game: game, state: state, showsMap: false, logsOnly: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .frame(minHeight: 0)

                    SoloAnnounceRail(game: game)
                        .frame(width: 58)
                        .frame(maxHeight: .infinity)
                        .frame(minHeight: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 0)
            }
            .frame(maxHeight: .infinity)
            .frame(minHeight: 0)
        }
        .padding(.leading, max(4, safeLeading))
        .padding(.trailing, max(4, safeTrailing))
        .padding(.top, 2)
        .padding(.bottom, 2)
    }

    /// Center top: speed / attitude / altitude.
    /// Speed, heading, altitude stay red until each landing criterion is met.
    private func soloAttitudePanel(_ state: AircraftState) -> some View {
        let speedWidth: CGFloat = 52
        let altWidth: CGFloat = 68
        let runwayHeading = game.mission?.runway.headingDeg ?? 0
        let speedOK = state.speedKt < LandingCriteria.maxSpeedKt
        let headingOK = abs(Geo.angleDiff(state.headingDeg, runwayHeading)) < LandingCriteria.headingToleranceDeg
        let altitudeOK = state.altitudeFt < LandingCriteria.maxAltFt
        let speedAccent = speedOK ? Theme.lcdGreen : Theme.alertRed
        let headingAccent = headingOK ? Theme.lcdGreen : Theme.alertRed
        let altitudeAccent = altitudeOK ? Theme.lcdGreen : Theme.alertRed

        return HStack(spacing: 4) {
            CockpitTapeGauge(
                label: "速度",
                value: state.speedKt,
                unit: "kt",
                range: 0...320,
                step: 10,
                accent: speedAccent
            )
            .frame(width: speedWidth)
            .frame(maxHeight: .infinity)

            VStack(spacing: 4) {
                CockpitAttitudeIndicator(bankDeg: state.bankDeg, pitchDeg: state.pitchDeg)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 8) {
                    if let arr = game.mission?.arrivalAirport {
                        Text(arr.name)
                            .font(Theme.instrument(10, weight: .bold))
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    CockpitHeadingStrip(headingDeg: state.headingDeg, accent: headingAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                    Text(formatSimTime(state.simTime))
                        .font(Theme.instrument(11, weight: .bold))
                        .foregroundStyle(Theme.lcdGreen)
                        .monospacedDigit()
                }
            }

            VStack(spacing: 4) {
                CockpitTapeGauge(
                    label: "高度",
                    value: state.altitudeFt,
                    unit: "ft",
                    range: 0...12_000,
                    step: 200,
                    accent: altitudeAccent
                )
                CockpitVSIGauge(
                    verticalSpeedFpm: state.verticalSpeedFpm,
                    compact: true,
                    showBezel: false
                )
                .frame(height: 32)
            }
            .frame(width: altWidth)
            .frame(maxHeight: .infinity)
        }
        .padding(6)
        .cockpitBezel(cornerRadius: 8)
    }

    // MARK: - Co-op landscape

    private func coopLandscapeCockpit(_ state: AircraftState) -> some View {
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

    // MARK: - Co-op portrait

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
