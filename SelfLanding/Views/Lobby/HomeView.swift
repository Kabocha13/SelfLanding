import SwiftUI

struct HomeView: View {
    let onSelectRole: (Role) -> Void
    let onSelectSolo: (ScenarioID, Difficulty) -> Void
    let onSelectCoopTutorial: () -> Void
    @Binding var difficulty: Difficulty
    @State private var selectedRole: Role = .pilot
    @State private var guideMode: HowToPlayMode?
    @AppStorage("soloDifficulty") private var soloDifficultyRaw = Difficulty.easy.rawValue
    @AppStorage(SoloProgress.clearedKey) private var soloClearedRaw = ""
    @Namespace private var difficultyNS
    @Namespace private var roleNS
    @ObservedObject private var store = Store.shared
    @State private var showStore = false
    @ObservedObject private var ranking = GameCenterService.shared
    @State private var showRanking = false
    @State private var signInUnavailable = false
    @ObservedObject private var credits = SoloPlayCredits.shared
    @ObservedObject private var ads = RewardedAdManager.shared
    @State private var showCredits = false
    /// The credits sheet was opened on the way into a flight, not to stockpile.
    @State private var creditsSheetLeadsToFlight = false
    /// Deferred so the store is presented after the credits sheet has finished
    /// dismissing — SwiftUI drops a sheet raised while another is on its way out.
    @State private var openStoreAfterCredits = false

    private var soloDifficulty: Difficulty {
        let stored = Difficulty(rawValue: soloDifficultyRaw) ?? .easy
        // Never start a level that is not on show, or not paid for.
        let progressed = SoloProgress.isUnlocked(stored, cleared: soloCleared) ? stored : .easy
        return store.allowed(progressed, solo: true)
    }

    /// The co-op binding is shared with the lobby, so clamp on read as well.
    private var coopDifficulty: Difficulty { store.allowed(difficulty, solo: false) }

    private var soloCleared: Set<Difficulty> { SoloProgress.parse(soloClearedRaw) }

    private var accent: Color { selectedRole == .pilot ? Theme.cyan : Theme.magenta }

    var body: some View {
        ZStack {
            RadarScopeBackground(accent: accent)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.45), value: selectedRole)

            // One screen, never scrolled: every size below is derived from the
            // height actually available, so a small phone stays complete and a
            // large one fills out instead of leaving a dead band at the bottom.
            GeometryReader { geo in
                let m = HomeMetrics(height: geo.size.height)

                VStack(alignment: .leading, spacing: m.cardGap) {
                    hero(m)
                    coopCard(m)
                    soloCard(m)
                }
                .padding(.horizontal, m.screenPadding)
                .padding(.vertical, m.screenPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(.white)
        .sheet(item: $guideMode) { mode in
            HowToPlayView(initialMode: mode, difficulty: difficulty) {
                guideMode = nil
            }
            .presentationBackground(Theme.bg)
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showStore) {
            StoreView(store: store) { showStore = false }
                .presentationBackground(Theme.bg)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showCredits, onDismiss: {
            guard openStoreAfterCredits else { return }
            openStoreAfterCredits = false
            showStore = true
        }) {
            SoloCreditsView(
                credits: credits,
                ads: ads,
                onStart: creditsSheetLeadsToFlight ? {
                    let level = soloDifficulty
                    showCredits = false
                    onSelectSolo(.solo, level)
                } : nil,
                onOpenStore: {
                    openStoreAfterCredits = true
                    showCredits = false
                },
                onClose: { showCredits = false }
            )
            .presentationBackground(Theme.bg)
            .presentationDragIndicator(.visible)
        }
        .rankingSheet(service: ranking, isPresented: $showRanking)
        .alert("Game Center にサインインしていません", isPresented: $signInUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("「設定」アプリの Game Center からサインインすると、シーズンランキングに参加できます。")
        }
    }

    // MARK: - Hero

    private func hero(_ m: HomeMetrics) -> some View {
        HStack(spacing: 8) {
            Text("SELF LANDING")
                .font(Theme.display(m.title))
                .tracking(2)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Spacer(minLength: 8)
            // Only appears where the consent form was required, so most players
            // never see it and the row keeps its width.
            if ads.isPrivacyOptionsRequired {
                privacyOptionsButton(m)
            }
            // Rides in the title row rather than inside the solo card: the cards
            // already fill the screen exactly, and this row has spare width but
            // the cards have no spare height.
            rankingButton(m)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, m.cardGap * 0.2)
    }

    /// Reopens the ad consent form. Required to be reachable from the app in the
    /// regions that made the form appear in the first place.
    private func privacyOptionsButton(_ m: HomeMetrics) -> some View {
        Button {
            Task { await ads.presentPrivacyOptions() }
        } label: {
            Image(systemName: "hand.raised")
                .font(.system(size: m.control, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Capsule(style: .continuous).fill(Color.white.opacity(0.07)))
                .overlay(Capsule(style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("広告のプライバシー設定")
    }

    /// Ranking runs in monthly seasons, so the month is the label — it is the
    /// thing that says what you are still in time for.
    private func rankingButton(_ m: HomeMetrics) -> some View {
        Button {
            if ranking.isAuthenticated {
                showRanking = true
            } else {
                signInUnavailable = !ranking.presentSignIn()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "trophy")
                    .font(.system(size: m.control, weight: .semibold))
                Text("\(ranking.season.month)月")
                    .font(Theme.instrument(m.control, weight: .bold))
            }
            .lineLimit(1)
            .foregroundStyle(Theme.lcdAmber)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(Capsule(style: .continuous).fill(Theme.lcdAmber.opacity(0.13)))
            .overlay(Capsule(style: .continuous).stroke(Theme.lcdAmber.opacity(0.45), lineWidth: 1))
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Co-op

    private func coopCard(_ m: HomeMetrics) -> some View {
        card(m) {
            cardHeader(
                m,
                kicker: "iPhone2台で遊ぶ",
                icon: "iphone.gen3.radiowaves.left.and.right",
                color: accent,
                title: "ペアモード"
            )

            flex(m)
            controlRow(m, "役割") { roleSegments(m) }
            flex(m)
            controlRow(m, "難易度") { difficultyPills(m) }
            flex(m)

            HStack(spacing: m.buttonGap) {
                tutorialButton(m, color: accent, action: onSelectCoopTutorial)
                // Short label on purpose: a long one auto-shrinks and ends up
                // visibly smaller than "チュートリアル" next to it. The chosen
                // role is already on show in the selector above.
                startButton(m, "はじめる", color: accent) {
                    onSelectRole(selectedRole)
                }
            }

            guideLink(m)
        }
        .animation(.easeInOut(duration: 0.22), value: selectedRole)
    }

    private func roleSegments(_ m: HomeMetrics) -> some View {
        HStack(spacing: 0) {
            roleSegment(m, .pilot, icon: "airplane", color: Theme.cyan)
            roleSegment(m, .atc, icon: "antenna.radiowaves.left.and.right", color: Theme.magenta)
        }
        .padding(3)
        .background(Color.white.opacity(0.07))
        .clipShape(Capsule(style: .continuous))
    }

    private func roleSegment(
        _ m: HomeMetrics,
        _ role: Role,
        icon: String,
        color: Color
    ) -> some View {
        let selected = selectedRole == role
        return Button {
            withAnimation(.easeInOut(duration: 0.22)) { selectedRole = role }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: m.control * 0.95, weight: .semibold))
                Text(role.displayName)
                    .font(Theme.instrument(m.control, weight: .bold))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .padding(.vertical, m.controlPad)
            .foregroundStyle(selected ? .black : .white.opacity(0.62))
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(color)
                        .matchedGeometryEffect(id: "rolePill", in: roleNS)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Difficulty

    private func difficultyPills(_ m: HomeMetrics) -> some View {
        HStack(spacing: 0) {
            ForEach(Difficulty.coopCases, id: \.self) { level in
                let locked = !store.isUnlocked(level, solo: false)
                let selected = coopDifficulty == level && !locked
                Button {
                    guard !locked else {
                        showStore = true
                        return
                    }
                    withAnimation(.easeInOut(duration: 0.22)) { difficulty = level }
                } label: {
                    HStack(spacing: 3) {
                        if locked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: m.control * 0.68, weight: .bold))
                        }
                        Text(level.displayName)
                            .font(Theme.instrument(m.control, weight: .bold))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, m.controlPad)
                    .foregroundStyle(
                        locked ? .white.opacity(0.34)
                            : selected ? .black : .white.opacity(0.62)
                    )
                    .background {
                        if selected {
                            Capsule(style: .continuous)
                                .fill(Theme.accent)
                                .matchedGeometryEffect(id: "diffPill", in: difficultyNS)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.07))
        .clipShape(Capsule(style: .continuous))
    }

    // MARK: - Guide

    private func guideLink(_ m: HomeMetrics) -> some View {
        Button {
            guideMode = .coop(selectedRole)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "book")
                    .font(.system(size: m.control * 0.95, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.9))
                Text("遊び方を読む")
                    .font(Theme.instrument(m.control, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: m.control * 0.8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.3))
            }
            .padding(.top, m.rowGap * 0.1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Solo

    private func soloCard(_ m: HomeMetrics) -> some View {
        card(m) {
            cardHeader(
                m,
                kicker: credits.isExempt ? "1人で遊ぶ" : "のこり \(credits.remaining)回",
                icon: "map",
                color: Theme.lcdAmber,
                title: "ソロモード",
                // Tappable only when flights are actually being counted, and it
                // is how the player banks a few before going offline.
                kickerAction: credits.isExempt ? nil : { openCreditsSheet(leadingToFlight: false) }
            )

            flex(m)
            controlRow(m, "難易度") { soloDifficultyPills(m) }
            flex(m)

            HStack(spacing: m.buttonGap) {
                tutorialButton(m, color: Theme.lcdAmber) { onSelectSolo(.tutorial, .easy) }
                startButton(m, "はじめる", color: Theme.lcdAmber, action: startSolo)
            }

        }
    }

    /// Out of flights sends the player to the ad sheet rather than refusing the
    /// tap — the sheet is the only place that explains what is going on.
    private func startSolo() {
        guard credits.canStart(scenario: .solo) else {
            openCreditsSheet(leadingToFlight: true)
            return
        }
        onSelectSolo(.solo, soloDifficulty)
    }

    private func openCreditsSheet(leadingToFlight: Bool) {
        creditsSheetLeadsToFlight = leadingToFlight
        showCredits = true
    }

    /// 鬼 stays out of the list until it is earned — it appears as a reward
    /// rather than sitting there as a locked slot.
    private var soloLevels: [Difficulty] {
        Difficulty.soloCases.filter { SoloProgress.isUnlocked($0, cleared: soloCleared) }
    }

    private func soloDifficultyPills(_ m: HomeMetrics) -> some View {
        let levels = soloLevels
        // One size for the whole row: four pills need a smaller face than three.
        let font = m.control * (levels.count > 3 ? 0.82 : 1.0)
        return HStack(spacing: 5) {
            ForEach(levels, id: \.self) { level in
                soloLevelButton(m, level, font: font)
            }
        }
    }

    private func soloLevelButton(
        _ m: HomeMetrics,
        _ level: Difficulty,
        font: CGFloat
    ) -> some View {
        let locked = !store.isUnlocked(level, solo: true)
        let selected = soloDifficulty == level && !locked
        return Button {
            guard !locked else {
                showStore = true
                return
            }
            withAnimation(.easeInOut(duration: 0.2)) { soloDifficultyRaw = level.rawValue }
        } label: {
            HStack(spacing: 3) {
                if locked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: font * 0.68, weight: .bold))
                }
                Text(level.displayName)
                    .font(Theme.instrument(font, weight: .bold))
            }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(
                    locked ? .white.opacity(0.34)
                        : selected ? .black : .white.opacity(0.62)
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, m.controlPad)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(selected ? Theme.lcdAmber : Color.white.opacity(0.07))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            soloCleared.contains(level) && !selected
                                ? Theme.lcdGreen.opacity(0.45)
                                : Color.clear,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Card chrome

    /// Extra room a card takes when the screen is tall, capped so a card with
    /// fewer controls does not end up mostly empty.
    private func flex(_ m: HomeMetrics) -> some View {
        Spacer(minLength: 0)
            .frame(maxHeight: m.rowGap)
    }

    private func card<Content: View>(
        _ m: HomeMetrics,
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: m.rowGap, content: content)
            .padding(m.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.white.opacity(0.09), lineWidth: 1)
            )
    }

    /// With `kickerAction` the kicker becomes a chip instead of a caption. It
    /// stays shorter than the title beside it, so the header height — and with
    /// it the whole one-screen layout — is unchanged either way.
    private func cardHeader(
        _ m: HomeMetrics,
        kicker: String,
        icon: String,
        color: Color,
        title: String,
        kickerAction: (() -> Void)? = nil
    ) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: m.modeTitle, weight: .semibold))
                .foregroundStyle(color)
            Text(title)
                .font(Theme.display(m.modeTitle, weight: .bold))
            Spacer(minLength: 6)
            if let kickerAction {
                Button(action: kickerAction) {
                    HStack(spacing: 4) {
                        Text(kicker)
                            .font(Theme.label(m.kicker))
                            .tracking(0.8)
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: m.kicker * 1.1, weight: .semibold))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(color.opacity(0.13)))
                    .overlay(Capsule(style: .continuous).stroke(color.opacity(0.4), lineWidth: 1))
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                Text(kicker)
                    .font(Theme.label(m.kicker))
                    .tracking(0.8)
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    /// Label on the left, control filling the rest — one row per setting.
    private func controlRow<Content: View>(
        _ m: HomeMetrics,
        _ label: String,
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(Theme.label(m.kicker))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: m.labelWidth, alignment: .leading)
            content()
        }
    }

    private func tutorialButton(
        _ m: HomeMetrics,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "graduationcap")
                    .font(.system(size: m.button * 0.95, weight: .semibold))
                Text("チュートリアル")
                    .font(Theme.instrument(m.button, weight: .bold))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .padding(.vertical, m.buttonPad)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(color.opacity(0.13))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(color.opacity(0.5), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func startButton(
        _ m: HomeMetrics,
        _ title: String,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(Theme.instrument(m.button, weight: .bold))
                Image(systemName: "arrow.right")
                    .font(.system(size: m.button * 0.85, weight: .bold))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, m.buttonPad)
            .background(color)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Every size on the home screen, derived from the height it has to fill.
/// Small phones tighten, large phones open up — the layout itself never changes.
struct HomeMetrics {
    private let scale: CGFloat

    init(height: CGFloat) {
        scale = clamp(height / 640, 0.95, 1.45)
    }

    var screenPadding: CGFloat { 22 * scale }
    var cardGap: CGFloat { 20 * scale }
    var cardPadding: CGFloat { 18 * scale }
    var rowGap: CGFloat { 15 * scale }

    var title: CGFloat { 30 * scale }
    var modeTitle: CGFloat { 19 * scale }
    var kicker: CGFloat { 10 * scale }
    var control: CGFloat { 13 * scale }
    /// Sized so the longest button label ("パイロットで始める") fits without
    /// shrinking — otherwise it renders smaller than "チュートリアル" beside it.
    var button: CGFloat { 12.5 * scale }

    var controlPad: CGFloat { 11 * scale }
    var buttonPad: CGFloat { 14 * scale }
    var buttonGap: CGFloat { 11 * scale }
    var labelWidth: CGFloat { 36 * scale }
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
    /// Searching this long with nothing found almost always means the other
    /// side's Wi-Fi is off — a state no API will report, so it is inferred.
    @State private var searchStalled = false
    private let stallHintDelay: Duration = .seconds(15)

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

                    if let hint = troubleshootingHint {
                        VStack(spacing: 10) {
                            Text(hint)
                                .font(Theme.caption)
                                .foregroundStyle(Theme.amber.opacity(0.9))
                                .multilineTextAlignment(.center)
                            // Denying the local-network prompt is invisible to
                            // the app — discovery simply never reports anything
                            // — so the way back to it has to be offered rather
                            // than waited for.
                            Button {
                                openAppSettings()
                            } label: {
                                Text("設定を開く（Wi-Fi / ローカルネットワーク）")
                                    .font(Theme.caption.weight(.semibold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(Theme.amber)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 30)
                        .transition(.opacity)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        tip("相手の端末で「\(role.opposite.displayName)」を選んでください")
                        tip(role == .atc
                            ? "表示中の4桁をパイロットに伝えてください"
                            : "管制官が表示した4桁を入力してください")
                        tip("Wi-Fi を ON にしてください")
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
        .task(id: session.connectionState) {
            searchStalled = false
            guard session.connectionState == .searching else { return }
            try? await Task.sleep(for: stallHintDelay)
            guard !Task.isCancelled else { return }
            searchStalled = true
        }
        .animation(.easeInOut(duration: 0.2), value: searchStalled)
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

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func digit(at index: Int) -> String {
        guard index < codeDigits.count else { return "" }
        let i = codeDigits.index(codeDigits.startIndex, offsetBy: index)
        return String(codeDigits[i])
    }

    /// The OS reports a hard failure only when discovery cannot start at all;
    /// a long fruitless search has to be diagnosed by elapsed time instead.
    private var troubleshootingHint: String? {
        if let error = session.discoveryError { return error }
        guard searchStalled, session.connectionState == .searching else { return nil }
        return "見つかりません。2台とも Wi-Fi を ON にして、"
            + "「ローカルネットワーク」の許可が SELF LAND に出ているか確認してください"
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
        case .reconnecting:
            return "接続が切れました。再接続しています…"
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
        case .reconnecting: return Theme.amber
        case .lost: return Theme.alertRed
        }
    }

    private var badgeLabel: String {
        switch session.connectionState {
        case .waitingForCode: return "入力待ち"
        case .searching: return "検索中"
        case .connecting: return "接続中"
        case .connected: return "接続完了"
        case .reconnecting: return "再接続中"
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
