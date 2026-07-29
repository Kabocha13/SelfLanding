import SwiftUI

struct BriefingView: View {
    @ObservedObject var game: GameCoordinator
    let mission: Mission
    let onExit: () -> Void

    @State private var showGuide = false

    private let paper = Color(red: 0.96, green: 0.94, blue: 0.87)
    private let paperShadow = Color(red: 0.72, green: 0.68, blue: 0.60)
    private let ink = Color(red: 0.16, green: 0.13, blue: 0.10)
    private let inkMuted = Color(red: 0.16, green: 0.13, blue: 0.10).opacity(0.55)
    private let rule = Color(red: 0.16, green: 0.13, blue: 0.10).opacity(0.18)

    private var roleAccent: Color { game.role == .pilot ? Theme.cyan : Theme.magenta }

    var body: some View {
        ZStack {
            deskBackground

            VStack(spacing: 0) {
                topBar

                ScrollView(showsIndicators: false) {
                    flightPlanSheet
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                        .padding(.bottom, 24)
                }

                readyButton
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
            }
        }
        .sheet(isPresented: $showGuide) {
            HowToPlayView(
                initialMode: .coop(game.role),
                difficulty: mission.difficulty,
                locked: true
            ) {
                showGuide = false
            }
            .presentationBackground(Theme.bg)
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Chrome

    private var deskBackground: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            LinearGradient(
                colors: [
                    Color(red: 0.06, green: 0.07, blue: 0.09),
                    Color(red: 0.03, green: 0.04, blue: 0.06),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }

    private var topBar: some View {
        HStack {
            Button(action: onExit) {
                Image(systemName: "xmark")
                    .font(Theme.callout.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(10)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            Spacer()
            Text("BRIEFING")
                .font(Theme.label(12))
                .tracking(2)
                .foregroundStyle(.white.opacity(0.45))
            Spacer()
            if game.isSolo {
                // Solo teaches itself through the tutorial flight.
                Color.clear.frame(width: 36, height: 36)
            } else {
                Button {
                    showGuide = true
                } label: {
                    Image(systemName: "questionmark")
                        .font(Theme.callout.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(10)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("遊び方")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    // MARK: - Paper sheet

    private var flightPlanSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            sheetHeader
            ruleLine
            identitySection
            ruleLine
            briefingSection
            ruleLine
            if game.isSolo {
                hazardSection
                ruleLine
            } else {
                landingSection
                ruleLine
            }
            crewStatusSection
        }
        .background(paper)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(ink.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: paperShadow.opacity(0.45), radius: 1, x: 1, y: 2)
        .shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 10)
        .rotationEffect(.degrees(-0.6))
    }

    private var sheetHeader: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("FLIGHT PLAN")
                    .font(Theme.label(13))
                    .tracking(2.5)
                    .foregroundStyle(ink)
                Text("フライト計画書")
                    .font(Theme.caption)
                    .foregroundStyle(inkMuted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text("SELF LANDING")
                    .font(Theme.label(9))
                    .tracking(1.5)
                    .foregroundStyle(inkMuted)
                Text(formNumber)
                    .font(Theme.instrument(10))
                    .foregroundStyle(ink.opacity(0.7))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    private var identitySection: some View {
        VStack(spacing: 0) {
            formRow("CALLSIGN / コールサイン", mission.callsign, prominent: true)
            if game.isSolo {
                if let arr = mission.arrivalAirport {
                    formRow("到着空港", "\(arr.name)（\(arr.code)）")
                }
                formRow(
                    "着陸滑走路",
                    "\(mission.runway.name) / \(headingLabel(mission.runway.headingDeg))°"
                )
                formRow(
                    "LEVEL / 難易度",
                    game.isTutorial ? "練習" : mission.difficulty.displayName,
                    showDivider: false
                )
            } else {
                formRow("ROLE / 役割", game.role.displayName.uppercased())
                formRow("DIFFICULTY / 難易度", mission.difficulty.displayName, showDivider: false)
            }
        }
    }

    private var briefingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("やること")

            ForEach(Array(checklist.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    stepBadge(index + 1)
                    Text(item)
                        .font(Theme.subheadline)
                        .foregroundStyle(ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var hazardSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("特殊ハザード")

            ForEach(mission.scenarioID?.hazardNotes ?? [], id: \.self) { note in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("!")
                        .font(Theme.caption.weight(.bold))
                        .foregroundStyle(Theme.alertRed.opacity(0.85))
                        .frame(width: 22, alignment: .center)
                    Text(note)
                        .font(Theme.caption)
                        .foregroundStyle(ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
    }

    private var landingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(game.isSolo ? "クリア条件" : "着陸の条件")

            Text(game.isSolo
                 ? "到着空港で次をすべて満たして着陸"
                 : "着陸許可のあと、次をすべて満たす")
                .font(Theme.caption)
                .foregroundStyle(inkMuted)

            ForEach(landingChecklist, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("✓")
                        .font(Theme.caption.weight(.bold))
                        .foregroundStyle(roleAccent.opacity(0.85))
                        .frame(width: 22, alignment: .center)
                    Text(item)
                        .font(Theme.caption)
                        .foregroundStyle(ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
    }

    private var crewStatusSection: some View {
        HStack(spacing: 16) {
            if game.isSolo {
                crewStamp("PILOT / 自分", ready: game.localReady)
            } else {
                crewStamp("CREW 1 / 自分", ready: game.localReady)
                crewStamp("CREW 2 / 相手", ready: game.remoteReady)
            }
            Spacer()
            if game.localReady && (game.isSolo || game.remoteReady) {
                stampBadge("CLEARED", color: Theme.accent)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    // MARK: - Form components

    private var ruleLine: some View {
        Rectangle()
            .fill(rule)
            .frame(height: 1)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(Theme.caption.weight(.bold))
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
            .padding(.bottom, 2)
    }

    private func stepBadge(_ number: Int) -> some View {
        ZStack {
            Circle()
                .fill(ink.opacity(0.85))
                .frame(width: 22, height: 22)
            Text("\(number)")
                .font(Theme.instrument(12, weight: .bold))
                .foregroundStyle(paper)
        }
        .frame(width: 22, height: 22)
        .alignmentGuide(.firstTextBaseline) { dimensions in
            dimensions[VerticalAlignment.center] + 4
        }
    }

    private func formRow(_ label: String, _ value: String, prominent: Bool = false, showDivider: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(Theme.caption2)
                .foregroundStyle(inkMuted)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(value)
                .font(prominent ? Theme.instrument(18, weight: .bold) : Theme.instrument(14, weight: .semibold))
                .foregroundStyle(ink)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            if showDivider {
                ruleLine.padding(.horizontal, 18)
            }
        }
    }

    private func crewStamp(_ label: String, ready: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(Theme.caption2)
                .foregroundStyle(inkMuted)
            stampBadge(ready ? "READY" : "STANDBY", color: ready ? roleAccent : ink.opacity(0.25))
        }
    }

    private func stampBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(Theme.label(10))
            .tracking(1.5)
            .foregroundStyle(readyTextColor(for: color))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .stroke(color, lineWidth: 2)
                    .background(color.opacity(0.08))
            )
            .rotationEffect(.degrees(-4))
    }

    private func readyTextColor(for color: Color) -> Color {
        color == ink.opacity(0.25) ? inkMuted : color.opacity(0.9)
    }

    // MARK: - Ready CTA

    private var readyButton: some View {
        Button {
            game.setReady()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: game.localReady ? "hourglass" : "checkmark.seal")
                    .font(Theme.callout.weight(.semibold))
                Text(game.localReady
                      ? (game.isSolo ? "発進準備中…" : "相手の準備待ち…")
                      : "準備完了 — SIGN OFF")
                    .font(Theme.subheadline.weight(.bold))
                    .tracking(0.5)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(game.localReady ? Color.white.opacity(0.08) : roleAccent)
            .foregroundStyle(game.localReady ? .white.opacity(0.5) : ink)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(game.localReady ? Color.white.opacity(0.12) : Color.clear, lineWidth: 1)
            )
        }
        .disabled(game.localReady)
    }

    // MARK: - Data

    private var formNumber: String {
        let n = mission.seed % 100_000
        return String(format: "FP-%05d", n)
    }

    private var checklist: [String] {
        let minAlt = Int(mission.minEnrouteAltitudeFt)
        if game.isSolo {
            let arrRwy = mission.runway.name
            let arrHdg = headingLabel(mission.runway.headingDeg)
            return [
                "着陸は \(arrRwy)（針路 \(arrHdg)°）。直線進入だけでは合わせられないことがある",
                "破線の最終進入に合わせて着陸",
            ] + landingChecklist
        }
        let approachRule = "空港から10kmより手前は高度 \(minAlt) ft 以上"
        if game.role == .pilot {
            return [
                "円で旋回・上下降、右のレバーで速度を変える",
                "管制の指示どおり飛ぶ",
                "\(approachRule)を保つ",
                "着陸許可後、車輪とフラップを出して空港へ",
            ]
        }
        return [
            "針路・高度・速度を送り、空港へ誘導する",
            "\(approachRule)を保たせる",
            "近づいたら「着陸許可を出す」ボタンを押す",
        ]
    }

    private var landingChecklist: [String] {
        let heading = headingLabel(mission.runway.headingDeg)
        if game.isSolo {
            return [
                "着陸円の中に入る",
                "針路 \(heading)°（±25°）に合わせる",
                "高度 1200 ft 未満、速度 175 kt 未満",
            ]
        }
        if game.role == .pilot {
            return [
                "管制から着陸許可をもらう",
                "空港の緑の円の中に入る",
                "針路 \(heading)°（±25°）に合わせる",
                "高度 1200 ft 未満、速度 175 kt 未満",
                "車輪とフラップを出している",
            ]
        }
        return [
            "着陸許可を出している",
            "空港の緑の円の中",
            "針路 \(heading)°（±25°）",
            "高度 1200 ft 未満、速度 175 kt 未満",
            "パイロットが車輪とフラップを出している",
        ]
    }
}
