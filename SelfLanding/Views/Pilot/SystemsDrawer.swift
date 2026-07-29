import SwiftUI

/// Right-edge drawer with pull-out levers for gear, flaps, and landing lights.
struct SystemsDrawerOverlay: View {
    @Binding var systems: AircraftSystems
    var clearedToLand: Bool
    @Binding var isOpen: Bool

    var body: some View {
        ZStack(alignment: .trailing) {
            if isOpen {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                            isOpen = false
                        }
                    }
            }

            HStack(spacing: 0) {
                edgeTab

                if isOpen {
                    drawerPanel
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.86), value: isOpen)
    }

    private var edgeTab: some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                isOpen.toggle()
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "chevron.left")
                    .font(Theme.caption.weight(.bold))
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                Text("機体")
                    .font(Theme.label(8))
                    .tracking(0.5)
                statusDots
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(.vertical, 12)
            .padding(.horizontal, 7)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Theme.instrumentFace)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(
                                clearedToLand && !systems.isLandingConfigured
                                    ? Theme.amber
                                    : Theme.bezel,
                                lineWidth: clearedToLand && !systems.isLandingConfigured ? 2 : 1
                            )
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var statusDots: some View {
        VStack(spacing: 4) {
            statusLED("輪", on: systems.gearDown)
            statusLED("翼", on: systems.flapsLanding)
            statusLED("灯", on: systems.landingLights)
        }
    }

    private func statusLED(_ label: String, on: Bool) -> some View {
        Text(label)
            .font(Theme.label(7))
            .foregroundStyle(on ? .black : .white.opacity(0.35))
            .frame(width: 14, height: 14)
            .background(
                RoundedRectangle(cornerRadius: 2)
                    .fill(on ? Theme.lcdGreen : Color.white.opacity(0.08))
            )
    }

    private var drawerPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("機体操作")
                .font(Theme.label(10))
                .tracking(0.5)
                .foregroundStyle(.white.opacity(0.5))
            Text("ハンドルを右へ引き出してセット")
                .font(Theme.caption2)
                .foregroundStyle(.white.opacity(0.35))

            AircraftSystemsLevers(systems: $systems, clearedToLand: clearedToLand)

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(width: 250)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.cockpitDash.opacity(0.98))
        .overlay(Rectangle().fill(Theme.bezel).frame(width: 2), alignment: .leading)
    }
}

struct CockpitOverheadPanel: View {
    @Binding var systems: AircraftSystems
    var clearedToLand: Bool
    var gearLockedDown: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("機体")
                .font(Theme.label(9))
                .tracking(0.5)
                .foregroundStyle(.white.opacity(0.4))

            if clearedToLand && !systems.isLandingConfigured {
                Text("着陸前に車輪とフラップを展開")
                    .font(Theme.caption2.weight(.bold))
                    .foregroundStyle(Theme.lcdAmber)
            } else if gearLockedDown {
                Text("離陸まで車輪ロック")
                    .font(Theme.caption2.weight(.bold))
                    .foregroundStyle(Theme.cyan.opacity(0.8))
            }

            HStack(spacing: 10) {
                CockpitToggleSwitch(
                    label: "車輪",
                    sublabel: systems.gearDown ? "下" : "上",
                    isOn: $systems.gearDown,
                    accent: Theme.cyan,
                    isLockedOn: gearLockedDown
                )
                CockpitToggleSwitch(
                    label: "フラップ",
                    sublabel: systems.flapsLanding ? "着陸" : "上",
                    isOn: $systems.flapsLanding,
                    accent: Theme.magenta
                )
                CockpitToggleSwitch(
                    label: "着陸灯",
                    sublabel: systems.landingLights ? "オン" : "オフ",
                    isOn: $systems.landingLights,
                    accent: Theme.lcdAmber
                )
            }
        }
        .padding(10)
        .cockpitBezel(cornerRadius: 8)
    }
}

/// Vertical aircraft systems for landscape main screen.
struct CockpitSystemsSidebar: View {
    @Binding var systems: AircraftSystems
    var clearedToLand: Bool
    var gearLockedDown: Bool = false

    var body: some View {
        VStack(spacing: 6) {
            if gearLockedDown {
                Text("離陸前\n車輪固定")
                    .font(Theme.label(7))
                    .foregroundStyle(Theme.cyan.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            } else if clearedToLand && !systems.isLandingConfigured {
                Text("着陸準備")
                    .font(Theme.label(7))
                    .foregroundStyle(Theme.lcdAmber)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }

            CockpitToggleSwitch(
                label: "車輪",
                sublabel: systems.gearDown ? "下" : "上",
                isOn: $systems.gearDown,
                accent: Theme.cyan,
                sidebar: true,
                isLockedOn: gearLockedDown
            )
            CockpitToggleSwitch(
                label: "フラップ",
                sublabel: systems.flapsLanding ? "着陸" : "上",
                isOn: $systems.flapsLanding,
                accent: Theme.magenta,
                sidebar: true
            )
            CockpitToggleSwitch(
                label: "着陸灯",
                sublabel: systems.landingLights ? "オン" : "オフ",
                isOn: $systems.landingLights,
                accent: Theme.lcdAmber,
                sidebar: true
            )
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .frame(maxHeight: .infinity)
        .cockpitBezel(cornerRadius: 8)
    }
}

struct CockpitToggleSwitch: View {
    let label: String
    let sublabel: String
    @Binding var isOn: Bool
    var accent: Color
    var sidebar: Bool = false
    /// When true, switch stays ON and cannot be toggled off (e.g. gear on runway).
    var isLockedOn: Bool = false

    var body: some View {
        Button {
            guard !isLockedOn else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.75)) {
                isOn.toggle()
            }
        } label: {
            VStack(spacing: sidebar ? 4 : 6) {
                Text(label)
                    .font(Theme.label(sidebar ? 7 : 8))
                    .foregroundStyle(.white.opacity(isLockedOn ? 0.55 : 0.4))
                    .lineLimit(1)
                    .minimumScaleFactor(sidebar ? 0.5 : 0.7)
                    .allowsTightening(true)

                ZStack(alignment: isOn ? .bottom : .top) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(isLockedOn ? accent.opacity(0.55) : Theme.bezel, lineWidth: 1)
                        )

                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: isOn
                                    ? [accent, accent.opacity(0.7)]
                                    : [Color(white: 0.35), Color(white: 0.22)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(height: sidebar ? 14 : 18)
                        .padding(3)
                }
                .frame(height: sidebar ? 36 : 44)

                Text(isLockedOn ? "固定" : sublabel)
                    .font(Theme.instrument(sidebar ? 9 : 10, weight: .bold))
                    .foregroundStyle(isOn ? accent : .white.opacity(0.35))
                    .lineLimit(1)
                    .minimumScaleFactor(sidebar ? 0.55 : 0.7)
                    .allowsTightening(true)
            }
            .frame(maxWidth: .infinity)
            .opacity(isLockedOn ? 0.85 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isLockedOn)
    }
}

struct AircraftSystemsLevers: View {
    @Binding var systems: AircraftSystems
    var clearedToLand: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if clearedToLand && !systems.isLandingConfigured {
                Text("着陸前に車輪とフラップを展開")
                    .font(Theme.caption.weight(.bold))
                    .foregroundStyle(Theme.lcdAmber)
            }

            PullOutLever(
                title: "車輪",
                stowedLabel: "上",
                deployedLabel: "下",
                isDeployed: $systems.gearDown,
                accent: Theme.cyan
            )

            PullOutLever(
                title: "フラップ",
                stowedLabel: "上",
                deployedLabel: "着陸",
                isDeployed: $systems.flapsLanding,
                accent: Theme.magenta
            )

            PullOutLever(
                title: "着陸灯",
                stowedLabel: "オフ",
                deployedLabel: "オン",
                isDeployed: $systems.landingLights,
                accent: Theme.lcdAmber
            )
        }
    }
}

/// Horizontal pull handle: drag right to deploy, left to stow.
struct PullOutLever: View {
    let title: String
    let stowedLabel: String
    let deployedLabel: String
    @Binding var isDeployed: Bool
    var accent: Color

    @State private var dragProgress: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(Theme.label(9))
                    .tracking(0.5)
                Spacer()
                Text(isDeployed ? deployedLabel : stowedLabel)
                    .font(Theme.instrument(11, weight: .bold))
                    .foregroundStyle(isDeployed ? accent : .white.opacity(0.35))
            }

            GeometryReader { geo in
                let width = geo.size.width
                let knobTravel = max(80, width - 52)
                let progress = dragProgress ?? (isDeployed ? 1 : 0)
                let x = progress * knobTravel

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.black.opacity(0.45))
                        .overlay(
                            Capsule()
                                .stroke(Theme.bezel, lineWidth: 1)
                        )

                    Capsule()
                        .fill(accent.opacity(0.2))
                        .frame(width: max(28, x + 26))

                    Text(progress > 0.55 ? "セット" : "引く →")
                        .font(Theme.label(8))
                        .foregroundStyle(.white.opacity(0.3))
                        .padding(.leading, 10)

                    ZStack {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(white: 0.38), Color(white: 0.24)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .stroke(accent.opacity(0.8), lineWidth: 1.5)
                            )
                        Image(systemName: "line.3.horizontal")
                            .font(Theme.caption.weight(.bold))
                            .foregroundStyle(accent)
                    }
                    .frame(width: 44, height: 34)
                    .offset(x: x)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let next = clamp(Double(value.location.x / knobTravel), 0, 1)
                            dragProgress = CGFloat(next)
                        }
                        .onEnded { _ in
                            let final = dragProgress ?? (isDeployed ? 1 : 0)
                            let deployed = final >= 0.62
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                isDeployed = deployed
                                dragProgress = nil
                            }
                        }
                )
            }
            .frame(height: 38)
        }
    }
}
