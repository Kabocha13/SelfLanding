import SwiftUI

struct PilotView: View {
    @ObservedObject var game: GameCoordinator
    /// The co-op tutorial shows both roles on one device, so it pins the
    /// orientation itself instead of letting the cockpit free it up.
    var managesOrientation = true

    @Environment(\.coopTutorialTarget) private var coachTarget

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height

            if let state = game.pilotState {
                Group {
                    if game.isSolo {
                        soloLandscapeCockpit(
                            state,
                            canvasSize: geo.size,
                            safeLeading: geo.safeAreaInsets.leading,
                            safeTrailing: geo.safeAreaInsets.trailing,
                            safeTop: geo.safeAreaInsets.top,
                            safeBottom: geo.safeAreaInsets.bottom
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
        // Solo fills the landscape canvas, but the cockpit itself is size-capped so controls stay usable.
        .ignoresSafeArea(edges: game.isSolo ? .all : [])
        .onAppear {
            guard managesOrientation else { return }
            if game.isSolo {
                OrientationLock.lockLandscape()
            } else {
                OrientationLock.lockPilotFlight()
            }
        }
        .onDisappear {
            guard managesOrientation else { return }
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
        canvasSize: CGSize,
        safeLeading: CGFloat,
        safeTrailing: CGFloat,
        safeTop: CGFloat,
        safeBottom: CGFloat
    ) -> some View {
        let gap: CGFloat = 5
        // Fixed rails — leftover width goes to attitude / map / yoke / log.
        let fuelRail: CGFloat = 70
        let powerRail: CGFloat = 62
        let statusRail: CGFloat = 104
        let announceRail: CGFloat = 56
        let coach = game.tutorialStep?.target

        // Keep side margins smaller than before, but don't let panels grow past a usable size.
        let availableWidth = max(0, canvasSize.width - max(6, safeLeading) - max(6, safeTrailing))
        let availableHeight = max(0, canvasSize.height - max(2, safeTop) - max(2, safeBottom))
        let contentWidth = min(availableWidth, 780)
        let contentHeight = min(availableHeight, 400)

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
                .tutorialHighlight(coach == .throttle)

                soloAttitudePanel(state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tutorialHighlight(coach == .instruments)

                SoloNavInstruments(mission: game.mission, state: state, stackedCards: true)
                    .frame(width: statusRail)
                    .frame(maxHeight: .infinity)
                    .tutorialHighlight(coach == .status)
            }
            .frame(maxHeight: .infinity)
            .frame(minHeight: 0)

            HStack(spacing: gap) {
                if let mission = game.mission {
                    SoloNavMap(
                        mission: mission,
                        state: state,
                        damagePct: state.damagePct,
                        showHazards: !game.isTutorial,
                        stormOffsets: game.stormOffsets,
                        compactChrome: true
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(minHeight: 0)
                    .cockpitBezel(cornerRadius: 8)
                    .tutorialHighlight(coach == .map)
                }

                CockpitYoke(controls: $game.flightControls)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(minHeight: 0)
                    .tutorialHighlight(coach == .yoke)

                HStack(spacing: gap) {
                    Group {
                        if game.isTutorial {
                            SoloTutorialPanel(game: game)
                        } else {
                            SoloPilotPanel(game: game, state: state, showsMap: false, logsOnly: true)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .frame(minHeight: 0)

                    SoloAnnounceRail(game: game)
                        .frame(width: announceRail)
                        .frame(maxHeight: .infinity)
                        .frame(minHeight: 0)
                        .tutorialHighlight(coach == .announce)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 0)
            }
            .frame(maxHeight: .infinity)
            .frame(minHeight: 0)
        }
        .padding(6)
        .frame(width: contentWidth, height: contentHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.leading, max(6, safeLeading))
        .padding(.trailing, max(6, safeTrailing))
        .padding(.top, max(2, safeTop))
        .padding(.bottom, max(2, safeBottom))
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
                ZStack(alignment: .bottom) {
                    CockpitAttitudeIndicator(bankDeg: state.bankDeg, pitchDeg: state.pitchDeg)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    HStack(spacing: 6) {
                        if let arr = game.mission?.arrivalAirport {
                            Text(arr.name)
                                .font(Theme.instrument(9, weight: .bold))
                                .foregroundStyle(Theme.accent)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Theme.instrumentFace.opacity(0.75))
                                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        }
                        Spacer(minLength: 0)
                        Text(formatSimTime(state.simTime))
                            .font(Theme.instrument(10, weight: .bold))
                            .foregroundStyle(Theme.lcdGreen)
                            .monospacedDigit()
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Theme.instrumentFace.opacity(0.75))
                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                    .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)

                CockpitHeadingStrip(headingDeg: state.headingDeg, accent: headingAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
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
                    .tutorialHighlight(coachTarget == .throttle)

                    CockpitYoke(controls: $game.flightControls)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .tutorialHighlight(coachTarget == .yoke)

                    CockpitSystemsSidebar(
                        systems: $game.aircraftSystems,
                        clearedToLand: game.clearedToLand
                    )
                    .frame(width: sideWidth)
                    .tutorialHighlight(coachTarget == .systems)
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
                    .tutorialHighlight(coachTarget == .fuel)

                    CockpitInfoPanel(game: game)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .tutorialHighlight(coachTarget == .datalink)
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
