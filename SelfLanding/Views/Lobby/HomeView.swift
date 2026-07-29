import SwiftUI

struct HomeView: View {
    let onSelectRole: (Role) -> Void
    let onSelectSolo: (ScenarioID, Difficulty) -> Void
    @Binding var difficulty: Difficulty
    @State private var selectedRole: Role = .pilot
    @State private var guideMode: HowToPlayMode?
    @AppStorage("soloDifficulty") private var soloDifficultyRaw = Difficulty.normal.rawValue
    @AppStorage(SoloProgress.clearedKey) private var soloClearedRaw = ""
    @Namespace private var difficultyNS

    private var soloDifficulty: Difficulty {
        Difficulty(rawValue: soloDifficultyRaw) ?? .normal
    }

    private var soloCleared: Set<Difficulty> { SoloProgress.parse(soloClearedRaw) }

    private var accent: Color { selectedRole == .pilot ? Theme.cyan : Theme.magenta }

    var body: some View {
        ZStack {
            RadarScopeBackground(accent: accent)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.45), value: selectedRole)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    hero
                        .padding(.top, 28)
                        .padding(.horizontal, 24)

                    VStack(spacing: 22) {
                        roleSelect
                        primaryCTA
                        guideSection
                        difficultyRow
                        soloSection
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 28)
                    .padding(.bottom, 48)
                }
            }
            .scrollDisabled(false)
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(.white)
        .sheet(item: $guideMode) { mode in
            HowToPlayView(initialMode: mode, difficulty: difficulty) {
                guideMode = nil
            }
            .presentationBackground(Theme.bg)
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Hero

    private var hero: some View {
        Text("SELF LANDING")
            .font(Theme.display(34))
            .tracking(2)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Role

    private var roleSelect: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLabel("2人で遊ぶ — 役割を選ぶ")

            HStack(spacing: 12) {
                roleTile(
                    role: .pilot,
                    icon: "airplane",
                    line: "操縦する",
                    color: Theme.cyan
                )
                roleTile(
                    role: .atc,
                    icon: "antenna.radiowaves.left.and.right",
                    line: "誘導する",
                    color: Theme.magenta
                )
            }
        }
    }

    private func roleTile(role: Role, icon: String, line: String, color: Color) -> some View {
        let selected = selectedRole == role
        return Button {
            withAnimation(.easeInOut(duration: 0.22)) {
                selectedRole = role
            }
        } label: {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: icon)
                    .font(Theme.display(26, weight: .semibold))
                    .foregroundStyle(selected ? color : .white.opacity(0.45))
                    .symbolEffect(.bounce, value: selected)

                VStack(alignment: .leading, spacing: 4) {
                    Text(role.displayName)
                        .font(Theme.display(18, weight: .bold))
                    Text(line)
                        .font(Theme.caption)
                        .foregroundStyle(selected ? .white.opacity(0.7) : .white.opacity(0.35))
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(selected ? color.opacity(0.14) : Color.white.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(selected ? color.opacity(0.85) : Color.white.opacity(0.08), lineWidth: selected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - CTA

    private var primaryCTA: some View {
        Button {
            onSelectRole(selectedRole)
        } label: {
            HStack(spacing: 10) {
                Text("\(selectedRole.displayName)で始める")
                    .font(Theme.headline)
                Spacer()
                Image(systemName: "arrow.right")
                    .font(Theme.callout.weight(.bold))
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .background(accent)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: accent.opacity(0.35), radius: 18, y: 8)
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.25), value: selectedRole)
    }

    // MARK: - Difficulty

    private var difficultyRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("難易度")

            HStack(spacing: 0) {
                ForEach(Difficulty.coopCases, id: \.self) { level in
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            difficulty = level
                        }
                    } label: {
                        Text(level.displayName)
                            .font(Theme.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .foregroundStyle(difficulty == level ? .black : .white.opacity(0.55))
                            .background {
                                if difficulty == level {
                                    Capsule(style: .continuous)
                                        .fill(Theme.accent)
                                        .matchedGeometryEffect(id: "diffPill", in: difficultyNS)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(Color.white.opacity(0.06))
            .clipShape(Capsule(style: .continuous))

            Text(difficulty.summary)
                .font(Theme.caption)
                .foregroundStyle(.white.opacity(0.4))
        }
    }

    // MARK: - Guide

    private var guideSection: some View {
        Button {
            guideMode = .coop(selectedRole)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "book")
                    .font(Theme.callout.weight(.semibold))
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedRole == .pilot ? "パイロットの遊び方" : "管制官の遊び方")
                        .font(Theme.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("画面の見方・手順・着陸の条件")
                        .font(Theme.caption2)
                        .foregroundStyle(.white.opacity(0.4))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(Theme.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.3))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.2), value: selectedRole)
    }

    // MARK: - Solo

    private var soloSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLabel("1人で遊ぶ")

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "map")
                        .font(Theme.display(20, weight: .semibold))
                        .foregroundStyle(Theme.lcdAmber)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("ソロモード")
                            .font(Theme.display(17, weight: .bold))
                        Text("管制官なし。地図を見ながら自分で空港を見つけて着陸します。横画面・スコア制。はじめてなら「練習」から。")
                            .font(Theme.caption)
                            .foregroundStyle(.white.opacity(0.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                soloDifficultyPicker

                HStack(spacing: 10) {
                    Button {
                        onSelectSolo(.tutorial, .easy)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "graduationcap")
                                .font(Theme.caption.weight(.semibold))
                            Text("遊び方（練習）")
                                .font(Theme.caption.weight(.semibold))
                        }
                        .foregroundStyle(Theme.lcdAmber)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Theme.lcdAmber.opacity(0.12))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Theme.lcdAmber.opacity(0.45), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)

                    Button {
                        onSelectSolo(.solo, soloDifficulty)
                    } label: {
                        HStack(spacing: 6) {
                            Text("はじめる")
                                .font(Theme.caption.weight(.bold))
                            Image(systemName: "arrow.right")
                                .font(Theme.caption2.weight(.bold))
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Theme.lcdAmber)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
        }
    }

    private var soloDifficultyPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Difficulty.soloCases, id: \.self) { level in
                    soloLevelButton(level)
                }
            }

            Text(soloLevelNote)
                .font(Theme.caption2)
                .foregroundStyle(.white.opacity(0.45))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func soloLevelButton(_ level: Difficulty) -> some View {
        let locked = !SoloProgress.isUnlocked(level, cleared: soloCleared)
        let selected = soloDifficulty == level && !locked
        return Button {
            guard !locked else { return }
            withAnimation(.easeInOut(duration: 0.2)) { soloDifficultyRaw = level.rawValue }
        } label: {
            HStack(spacing: 3) {
                if locked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8, weight: .bold))
                }
                Text(level.displayName)
                    .font(Theme.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .foregroundStyle(
                locked ? .white.opacity(0.25)
                    : selected ? .black : .white.opacity(0.6)
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Theme.lcdAmber : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(
                        soloCleared.contains(level) && !selected
                            ? Theme.lcdGreen.opacity(0.45)
                            : Color.clear,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(locked)
    }

    private var soloLevelNote: String {
        let remaining = SoloProgress.remainingForOni(cleared: soloCleared)
        if !remaining.isEmpty {
            let names = remaining.map(\.displayName).joined(separator: "・")
            return "\(soloDifficulty.soloSummary)  ／  鬼は \(names) をクリアすると解放"
        }
        return soloDifficulty.soloSummary
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(Theme.label(11))
            .tracking(1.2)
            .foregroundStyle(.white.opacity(0.35))
    }
}

// MARK: - Radar background

private struct RadarScopeBackground: View {
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let side = max(geo.size.width, geo.size.height) * 1.35
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.03, green: 0.06, blue: 0.09),
                        Color(red: 0.02, green: 0.03, blue: 0.05),
                        Color(red: 0.01, green: 0.02, blue: 0.03),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Circle()
                    .fill(accent.opacity(0.08))
                    .frame(width: side * 0.55, height: side * 0.55)
                    .blur(radius: 60)
                    .offset(x: geo.size.width * 0.18, y: -geo.size.height * 0.12)

                Canvas { context, size in
                    let center = CGPoint(x: size.width * 0.72, y: size.height * 0.22)
                    let maxR = min(size.width, size.height) * 0.78

                    for i in 1...5 {
                        let r = maxR * CGFloat(i) / 5
                        var path = Path()
                        path.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
                        context.stroke(path, with: .color(.white.opacity(0.06)), lineWidth: 1)
                    }

                    var cross = Path()
                    cross.move(to: CGPoint(x: center.x - maxR, y: center.y))
                    cross.addLine(to: CGPoint(x: center.x + maxR, y: center.y))
                    cross.move(to: CGPoint(x: center.x, y: center.y - maxR))
                    cross.addLine(to: CGPoint(x: center.x, y: center.y + maxR))
                    context.stroke(cross, with: .color(.white.opacity(0.05)), lineWidth: 1)

                    let blips: [(CGFloat, CGFloat, CGFloat)] = [
                        (0.42, -0.55, 3.5),
                        (-0.28, 0.38, 2.5),
                        (0.62, 0.18, 2.0),
                        (-0.55, -0.22, 2.8),
                    ]
                    for (dx, dy, r) in blips {
                        let p = CGPoint(x: center.x + maxR * dx, y: center.y + maxR * dy)
                        let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(accent.opacity(0.55)))
                    }
                }

                TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let angle = Angle.degrees((t * 48).truncatingRemainder(dividingBy: 360))
                    RadarSweep(accent: accent)
                        .frame(width: side * 0.7, height: side * 0.7)
                        .rotationEffect(angle)
                        .position(x: geo.size.width * 0.72, y: geo.size.height * 0.22)
                        .blendMode(.plusLighter)
                        .opacity(0.55)
                }

                LinearGradient(
                    colors: [.clear, Color(red: 0.02, green: 0.03, blue: 0.05).opacity(0.85), Theme.bg],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: geo.size.height * 0.55)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }
}

private struct RadarSweep: View {
    let accent: Color

    var body: some View {
        AngularGradient(
            gradient: Gradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .clear, location: 0.72),
                .init(color: accent.opacity(0.05), location: 0.85),
                .init(color: accent.opacity(0.35), location: 0.97),
                .init(color: accent.opacity(0.7), location: 1.0),
            ]),
            center: .center
        )
        .mask(Circle())
    }
}

// MARK: - Pairing

struct PairingView: View {
    @ObservedObject var session: MultipeerSession
    let onCancel: () -> Void

    @State private var codeDigits = ""
    @FocusState private var codeFieldFocused: Bool

    private var role: Role { session.role }
    private var accent: Color { role == .pilot ? Theme.cyan : Theme.magenta }
    private var codeReady: Bool { MultipeerSession.isValidPairCode(codeDigits) }
    private var isWaitingForCode: Bool { session.connectionState == .waitingForCode }

    var body: some View {
        NavigationStack {
            ZStack {
                RadarScopeBackground(accent: accent)
                    .ignoresSafeArea()
                    .onTapGesture {
                        codeFieldFocused = false
                    }

                VStack(spacing: 24) {
                    Spacer(minLength: 12)

                    Image(systemName: role == .pilot ? "airplane" : "antenna.radiowaves.left.and.right")
                        .font(Theme.display(48, weight: .medium))
                        .foregroundStyle(accent)
                        .symbolEffect(
                            .pulse,
                            isActive: session.connectionState == .searching
                                || session.connectionState == .connecting
                        )

                    VStack(spacing: 8) {
                        Text(role.displayName)
                            .font(Theme.display(28, weight: .bold))
                        Text(statusText)
                            .font(Theme.subheadline)
                            .foregroundStyle(.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }

                    connectionBadge

                    pairCodePanel
                        .padding(.horizontal, 28)

                    VStack(alignment: .leading, spacing: 10) {
                        tip("相手の端末で「\(role.opposite.displayName)」を選んでください")
                        tip(role == .atc
                            ? "表示中の4桁をパイロットに伝えてください"
                            : "管制官が表示した4桁を入力してください")
                        tip("Bluetooth を ON にしてください（機内モード可）")
                    }
                    .padding(.horizontal, 32)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        codeFieldFocused = false
                    }

                    Spacer(minLength: 12)

                    Button {
                        codeFieldFocused = false
                        onCancel()
                    } label: {
                        Text("キャンセル")
                            .font(Theme.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.alertRed)
                    }
                    .padding(.bottom, 36)
                }
                .foregroundStyle(.white)
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完了") {
                        codeFieldFocused = false
                    }
                    .font(Theme.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                }
            }
        }
        .onAppear {
            if role == .atc {
                beginATCWithRandomCodeIfNeeded()
            } else if let existing = session.pairCode {
                codeDigits = existing
            }
        }
        .onChange(of: codeDigits) { _, newValue in
            guard role == .pilot else { return }
            let normalized = MultipeerSession.normalizedPairCode(newValue)
            if normalized != newValue {
                codeDigits = normalized
            }
            if normalized.count == MultipeerSession.pairCodeLength {
                codeFieldFocused = false
            }
        }
    }

    private var pairCodePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(role == .atc ? "ペアコード" : "ペアコードを入力")
                .font(Theme.label(11))
                .tracking(1.2)
                .foregroundStyle(.white.opacity(0.4))

            codeDigitRow

            if role == .atc {
                if session.connectionState != .connected {
                    rerollATCCodeButton
                }
            } else if isWaitingForCode {
                confirmCodeButton
            } else if session.connectionState != .connected {
                changeCodeButton
            }
        }
        .padding(14)
        .background(Color.black.opacity(0.28))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var codeDigitRow: some View {
        HStack(spacing: 10) {
            ForEach(0..<MultipeerSession.pairCodeLength, id: \.self) { index in
                codeDigitCell(at: index)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard role == .pilot, isWaitingForCode else { return }
            codeFieldFocused = true
        }
        .overlay {
            if role == .pilot {
                TextField("", text: $codeDigits)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .focused($codeFieldFocused)
                    .opacity(0.01)
                    .disabled(!isWaitingForCode)
            }
        }
    }

    private func codeDigitCell(at index: Int) -> some View {
        let char = digit(at: index)
        let isFocused = codeFieldFocused && index == codeDigits.count
        let strokeColor: Color = isFocused ? accent.opacity(0.8) : Color.white.opacity(0.08)
        let textColor: Color = char.isEmpty ? .white.opacity(0.2) : accent

        return Text(char.isEmpty ? "·" : char)
            .font(Theme.instrument(28, weight: .bold))
            .foregroundStyle(textColor)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(strokeColor, lineWidth: 1)
            )
    }

    private var confirmCodeButton: some View {
        Button {
            guard session.startMatching(withCode: codeDigits) else { return }
            codeFieldFocused = false
        } label: {
            Text("このコードで接続")
                .font(Theme.caption.weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(codeReady ? .black : .white.opacity(0.35))
                .background(codeReady ? accent : Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!codeReady)
    }

    private var changeCodeButton: some View {
        Button {
            session.resetPairCode()
            codeDigits = ""
            codeFieldFocused = true
        } label: {
            Text("コードを変更")
                .font(Theme.caption.weight(.semibold))
                .foregroundStyle(accent.opacity(0.85))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
    }

    private var rerollATCCodeButton: some View {
        Button {
            beginATCWithRandomCode(force: true)
        } label: {
            Text("別のコードにする")
                .font(Theme.caption.weight(.semibold))
                .foregroundStyle(accent.opacity(0.85))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
    }

    private func beginATCWithRandomCodeIfNeeded() {
        if let existing = session.pairCode {
            codeDigits = existing
            return
        }
        beginATCWithRandomCode(force: false)
    }

    private func beginATCWithRandomCode(force: Bool) {
        guard role == .atc else { return }
        if force {
            session.resetPairCode()
        }
        guard let code = session.startMatchingWithRandomCode() else {
            if let existing = session.pairCode {
                codeDigits = existing
            }
            return
        }
        codeDigits = code
        codeFieldFocused = false
    }

    private func digit(at index: Int) -> String {
        guard index < codeDigits.count else { return "" }
        let i = codeDigits.index(codeDigits.startIndex, offsetBy: index)
        return String(codeDigits[i])
    }

    private var statusText: String {
        switch session.connectionState {
        case .waitingForCode:
            return role == .atc
                ? "ペアコードを準備しています…"
                : "ペアコードを入力してください"
        case .searching:
            return role == .atc
                ? "このコードでパイロットを待っています…"
                : "同じコードの管制官を探しています…"
        case .connecting:
            return "接続中…"
        case .connected:
            return "接続完了"
        case .lost:
            return "接続が切れました。再試行中…"
        }
    }

    private var connectionBadge: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
            Text(badgeLabel)
                .font(Theme.instrument(12))
            if let code = session.pairCode, session.connectionState != .waitingForCode {
                Text("·")
                    .foregroundStyle(.white.opacity(0.3))
                Text(code)
                    .font(Theme.instrument(12, weight: .bold))
                    .foregroundStyle(accent)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.06))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    private var dotColor: Color {
        switch session.connectionState {
        case .waitingForCode: return .white.opacity(0.35)
        case .searching: return Theme.amber
        case .connecting: return Theme.cyan
        case .connected: return Theme.accent
        case .lost: return Theme.alertRed
        }
    }

    private var badgeLabel: String {
        switch session.connectionState {
        case .waitingForCode: return "入力待ち"
        case .searching: return "検索中"
        case .connecting: return "接続中"
        case .connected: return "接続完了"
        case .lost: return "切断"
        }
    }

    private func tip(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.accent.opacity(0.85))
                .font(Theme.caption)
            Text(text)
                .font(Theme.caption)
                .foregroundStyle(.white.opacity(0.5))
        }
    }
}
