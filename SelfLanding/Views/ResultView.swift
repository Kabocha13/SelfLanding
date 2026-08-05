import SwiftUI
import simd

struct ResultView: View {
    @ObservedObject var game: GameCoordinator
    let outcome: GameOutcome
    let stats: GameStats
    let onExit: () -> Void
    /// Replaces the coordinator's restart handshake — the co-op tutorial rebuilds
    /// its own session instead of rolling a new random mission.
    var onRestart: (() -> Void)? = nil
    /// False once the peer is gone: the restart handshake could never complete.
    var canRestart = true

    @State private var selectedEventID: UUID?
    @State private var showEventMarkers = true
    @State private var playbackTime: Double = 0
    @State private var isPlaying = false
    @ObservedObject private var ranking = GameCenterService.shared
    @State private var showRanking = false
    @State private var signInUnavailable = false
    @ObservedObject private var credits = SoloPlayCredits.shared
    @ObservedObject private var ads = RewardedAdManager.shared
    @State private var showCredits = false
    @State private var showStore = false
    /// Deferred to the credits sheet's dismissal — SwiftUI drops a sheet raised
    /// while another is still on its way out.
    @State private var openStoreAfterCredits = false

    private var stars: Int { stats.stars(outcome: outcome) }

    private var mapEvents: [FlightLogEntry] {
        stats.timeline.filter { $0.position != nil }
    }

    /// The other way into a solo flight, and the one that would otherwise be
    /// free: the coordinator re-briefs in place, so without this the result
    /// screen would hand out unlimited flights.
    private func restart() {
        if let onRestart {
            onRestart()
            return
        }
        guard game.isSolo, !game.isTutorial, !credits.canStart(scenario: .solo) else {
            game.requestRestart()
            return
        }
        showCredits = true
    }

    private var restartLabel: String {
        if onRestart != nil { return "もう一回" }
        guard game.localRestartRequested else { return "もう一回" }
        return game.isSolo ? "再ブリーフィングへ…" : "相手の再開待ち…"
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    summaryHeader
                    if game.isSolo {
                        soloScoreSection
                        if let submission = game.rankingSubmission {
                            seasonRankingSection(submission)
                        }
                    } else {
                        starSection
                    }
                    flightSection
                    progressionMapSection
                    finalStateSection
                    if game.isSolo {
                        soloScoreGuideSection
                    } else if outcome.isWin {
                        starGuideSection
                    } else {
                        failHintSection
                    }
                }
                .padding(16)
                .padding(.bottom, 8)
            }

            VStack(spacing: 12) {
                if canRestart {
                    Button(action: restart) {
                        Text(restartLabel)
                            .font(Theme.headline)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Theme.accent)
                            .foregroundStyle(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .disabled(onRestart == nil && game.localRestartRequested)

                    Button("ロビーへ戻る", action: onExit)
                        .foregroundStyle(.secondary)
                } else {
                    Button(action: onExit) {
                        Text("ロビーへ戻る")
                            .font(Theme.headline)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Theme.accent)
                            .foregroundStyle(.black)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
            .padding(.top, 8)
            .background(Theme.bg)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        .onAppear { OrientationLock.lockPortrait() }
        .rankingSheet(service: ranking, isPresented: $showRanking)
        .sheet(isPresented: $showCredits, onDismiss: {
            guard openStoreAfterCredits else { return }
            openStoreAfterCredits = false
            showStore = true
        }) {
            SoloCreditsView(
                credits: credits,
                ads: ads,
                onStart: {
                    showCredits = false
                    game.requestRestart()
                },
                onOpenStore: {
                    openStoreAfterCredits = true
                    showCredits = false
                },
                onClose: { showCredits = false }
            )
            .presentationBackground(Theme.bg)
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showStore) {
            StoreView(store: Store.shared) { showStore = false }
                .presentationBackground(Theme.bg)
                .presentationDragIndicator(.visible)
        }
    }

    private var summaryHeader: some View {
        VStack(spacing: 12) {
            Image(systemName: outcome.isWin ? "airplane.arrival" : "exclamationmark.triangle.fill")
                .font(Theme.display(48))
                .foregroundStyle(outcome.isWin ? Theme.accent : Theme.alertRed)

            Text(outcome.title)
                .font(Theme.largeTitle)

            Text(outcome.isWin
                 ? (game.isTutorial ? "練習フライト完了" : game.isSolo ? "ソロフライト成功" : "協力フライト成功")
                 : "フライト失敗")
                .font(Theme.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 12)
    }

    private var soloScoreSection: some View {
        let score = stats.soloScore(outcome: outcome)
        return VStack(spacing: 10) {
            Text("SCORE")
                .font(Theme.label(10))
                .foregroundStyle(.white.opacity(0.4))
            Text("\(score)")
                .font(Theme.instrument(42, weight: .bold))
                .foregroundStyle(outcome.isWin ? Theme.lcdGreen : Theme.alertRed)
                .monospacedDigit()
            Text("POINTS")
                .font(Theme.instrument(14))
                .foregroundStyle(.white.opacity(0.35))
        }
        .frame(maxWidth: .infinity)
        .padding()
        .panelStyle()
    }

    /// Ranking is per calendar month, so this card is deliberately about the
    /// season and not about all time — a score only ever competes with the
    /// scores set under the same balance.
    private func seasonRankingSection(_ submission: GameCenterService.Submission) -> some View {
        resultCard(title: "\(submission.season.displayName)シーズン") {
            if submission.isNewRecord {
                HStack(spacing: 6) {
                    Image(systemName: "rosette")
                    Text("シーズン新記録")
                }
                .font(Theme.instrument(13, weight: .bold))
                .foregroundStyle(Theme.lcdAmber)
            }

            statRow("シーズンベスト", "\(submission.seasonBest)")
            Divider().overlay(Theme.panelBorder)
            statRow("順位", rankLabel)
            Divider().overlay(Theme.panelBorder)
            statRow("シーズン終了", submission.season.remainingText())

            if ranking.rulesChangedMidSeason {
                rankingNote("このシーズンの途中でスコア基準が変わりました。順位の比較は次のシーズンから正確になります。")
            }

            Button(action: openRanking) {
                HStack(spacing: 8) {
                    Image(systemName: "trophy")
                    Text(ranking.isAuthenticated ? "ランキングを見る" : "Game Center にサインイン")
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(Theme.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.3))
                }
                .font(Theme.instrument(14, weight: .bold))
                .foregroundStyle(Theme.cyan)
                .padding(.top, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(ranking.isAuthenticated && ranking.boardMissing)

            if signInUnavailable {
                rankingNote("「設定」アプリの Game Center からサインインしてください。")
            }
        }
    }

    private func rankingNote(_ text: String) -> some View {
        Text(text)
            .font(Theme.caption2)
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Says what is actually going on rather than showing a blank rank: this game
    /// is played offline, so "not sent yet" is a normal state, not an error.
    private var rankLabel: String {
        guard ranking.isAuthenticated else { return "未参加" }
        guard !ranking.boardMissing else { return "準備中" }
        if ranking.hasPendingSubmission { return "送信待ち" }
        guard let rank = ranking.seasonRank else { return "集計中" }
        guard let total = ranking.seasonPlayerCount else { return "\(rank) 位" }
        return "\(rank) 位 / \(total) 人"
    }

    private func openRanking() {
        if ranking.isAuthenticated {
            showRanking = true
        } else {
            signInUnavailable = !ranking.presentSignIn()
        }
    }

    private var soloScoreGuideSection: some View {
        resultCard(title: outcome.isWin ? "スコア内訳" : "失敗理由") {
            if !outcome.isWin {
                Text(failDetail)
                    .font(Theme.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 8)
            }
            ForEach(Array(stats.soloScoreBreakdown(outcome: outcome).enumerated()), id: \.offset) { _, row in
                HStack {
                    Text(row.label)
                        .font(Theme.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(row.points)")
                        .font(Theme.instrument(14, weight: .bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .monospacedDigit()
                }
            }
        }
    }

    private var starSection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(1...3, id: \.self) { i in
                    Image(systemName: i <= stars ? "star.fill" : "star")
                        .foregroundStyle(i <= stars ? Theme.amber : .gray.opacity(0.35))
                        .font(Theme.title2)
                }
            }
            Text("\(stars) / 3 星")
                .font(Theme.instrument(14, weight: .bold))
                .foregroundStyle(Theme.amber)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .panelStyle()
    }

    private var flightSection: some View {
        resultCard(title: "フライト概要") {
            if game.isSolo, let scenario = stats.scenarioID {
                statRow(
                    "モード",
                    scenario == .tutorial
                        ? scenario.title
                        : "\(scenario.title) / \(stats.difficulty.displayName)"
                )
                Divider().overlay(Theme.panelBorder)
            } else {
                statRow("難易度", stats.difficulty.displayName)
                Divider().overlay(Theme.panelBorder)
            }
            if !stats.callsign.isEmpty {
                statRow("コールサイン", stats.callsign)
                Divider().overlay(Theme.panelBorder)
            }
            if !stats.runwayName.isEmpty {
                statRow("滑走路", "\(stats.runwayName) / \(headingLabel(stats.runwayHeadingDeg))°")
                Divider().overlay(Theme.panelBorder)
            }
            statRow("飛行時間", formatSimTime(stats.flightTime))
            Divider().overlay(Theme.panelBorder)
            statRow("残燃料", "\(Int(stats.fuelRemaining))%")
            Divider().overlay(Theme.panelBorder)
            if game.isSolo {
                statRow("ニアミス", "\(stats.nearMisses) 回")
                Divider().overlay(Theme.panelBorder)
                statRow("他機接近", "\(stats.trafficApproaches) 回")
                Divider().overlay(Theme.panelBorder)
                statRow("バードストライク", stats.birdStrikeCount > 0 ? "\(stats.birdStrikeCount) 回" : "なし")
                Divider().overlay(Theme.panelBorder)
                statRow("最大損傷", "\(Int(stats.peakDamagePct))%")
            } else {
                statRow("他機接近", "\(stats.nearMisses) 回")
            }
        }
    }

    private var progressionMapSection: some View {
        resultCard(title: "推移マップ") {
            if stats.trackPath.isEmpty && mapEvents.isEmpty {
                Text("航跡データなし")
                    .font(Theme.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Text("ピンチまたは ± で拡大")
                        .font(Theme.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button {
                        showEventMarkers.toggle()
                    } label: {
                        Label(
                            showEventMarkers ? "番号を隠す" : "番号を表示",
                            systemImage: showEventMarkers ? "number.circle.fill" : "number.circle"
                        )
                        .font(Theme.caption.weight(.bold))
                        .foregroundStyle(showEventMarkers ? Theme.cyan : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.bg.opacity(0.55))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                ResultFlightMap(
                    stats: stats,
                    playbackTime: playbackTime,
                    selectedEventID: $selectedEventID,
                    showEventMarkers: showEventMarkers
                )
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.panelBorder))

                MapPlaybackControls(
                    playbackTime: $playbackTime,
                    isPlaying: $isPlaying,
                    flightTime: max(stats.flightTime, 0.1)
                )

                HStack(spacing: 12) {
                    legendDot(Theme.cyan, "自機")
                    legendDot(Theme.alertRed, "他機")
                    legendDot(Theme.accent, "空港")
                    if game.isSolo {
                        legendDot(Theme.magenta, "ハザード")
                    } else {
                        legendDot(Theme.ground, "山")
                        legendDot(Theme.magenta, "雷雲")
                    }
                }
                .font(Theme.caption2)
                .foregroundStyle(.secondary)

                if let selected = mapEvents.first(where: { $0.id == selectedEventID }) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(selected.title)
                                .font(Theme.subheadline.weight(.bold))
                                .foregroundStyle(toneColor(selected.tone))
                            Spacer()
                            Text(formatSimTime(selected.time))
                                .font(Theme.instrument(12))
                                .foregroundStyle(.secondary)
                        }
                        Text(selected.detail)
                            .font(Theme.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.bg.opacity(0.55))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    Text("マーカーをタップするとその時刻へ移動します")
                        .font(Theme.caption2)
                        .foregroundStyle(.tertiary)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(mapEvents.enumerated()), id: \.element.id) { index, entry in
                            Button {
                                selectedEventID = entry.id
                                isPlaying = false
                                playbackTime = min(entry.time, stats.flightTime)
                            } label: {
                                HStack(spacing: 6) {
                                    Text("\(index + 1)")
                                        .font(Theme.label(11))
                                        .frame(width: 18, height: 18)
                                        .background(toneColor(entry.tone))
                                        .foregroundStyle(.black)
                                        .clipShape(Circle())
                                    Text(entry.title)
                                        .font(Theme.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    selectedEventID == entry.id
                                        ? toneColor(entry.tone).opacity(0.22)
                                        : Theme.panel
                                )
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(
                                        selectedEventID == entry.id ? toneColor(entry.tone) : Theme.panelBorder,
                                        lineWidth: 1
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .onAppear {
            playbackTime = stats.flightTime
            if selectedEventID == nil {
                selectedEventID = mapEvents.last?.id
            }
        }
        .onChange(of: selectedEventID) { _, newID in
            guard let entry = mapEvents.first(where: { $0.id == newID }) else { return }
            isPlaying = false
            playbackTime = min(entry.time, stats.flightTime)
        }
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label)
        }
    }

    private func toneColor(_ tone: FlightLogTone) -> Color {
        switch tone {
        case .neutral: return Theme.cyan
        case .good: return Theme.accent
        case .warn: return Theme.amber
        case .bad: return Theme.alertRed
        }
    }

    private var finalStateSection: some View {
        resultCard(title: "終了時の機体状態") {
            statRow("針路", "\(headingLabel(stats.finalHeadingDeg))°")
            Divider().overlay(Theme.panelBorder)
            statRow("高度", "\(Int(stats.finalAltitudeFt)) ft")
            Divider().overlay(Theme.panelBorder)
            statRow("速度", "\(Int(stats.finalSpeedKt)) kt")
            Divider().overlay(Theme.panelBorder)
            statRow("空港までの距離", distanceLabel(stats.distanceToAirportM))
        }
    }

    private var starGuideSection: some View {
        resultCard(title: "星の内訳") {
            ForEach(Array(stats.starBreakdown(outcome: outcome).enumerated()), id: \.offset) { index, item in
                HStack {
                    Image(systemName: item.earned ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(item.earned ? Theme.accent : .secondary)
                    Text(item.label)
                        .foregroundStyle(item.earned ? .white : .secondary)
                    Spacer()
                }
                if index < 2 {
                    Divider().overlay(Theme.panelBorder)
                }
            }
        }
    }

    private var failHintSection: some View {
        resultCard(title: "失敗理由") {
            Text(failDetail)
                .font(Theme.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var failDetail: String {
        switch outcome {
        case .landed:
            return ""
        case .crashed(.midair):
            return "他機と接近しすぎました。水平距離900m未満かつ高度差900ft未満で衝突します。"
        case .crashed(.terrain):
            return "山岳エリア内で、山頂高度より低く飛んで衝突しました。"
        case .crashed(.fuel):
            return "燃料が尽きて墜落しました。雷雲内や低高度では燃料消費が増えます。"
        case .crashed(.unsafeAltitude):
            return "空港に近づく前に最低安全高度を下回りました。途中は高度を保ち、進入圏内で着陸高度まで下げてください。"
        case .crashed(.ground):
            return game.isSolo
                ? "地表に接触しました。着陸円・針路・速度・高度の条件を満たさないまま高度0になると墜落します。"
                : "地表に接触しました。着陸許可と進入条件を満たさないまま高度0になると墜落します。"
        case .crashed(.gearUp):
            return "車輪を出さないまま着陸しようとしました。右端の機体パネルから車輪ハンドルを引き出してください。"
        case .crashed(.flaps):
            return "フラップが着陸位置ではありません。機体パネルからフラップを引き出してセットしてください。"
        case .crashed(.retired):
            return "フライトを途中で中断しました。"
        case .crashed(.disconnected):
            return "相手との接続が切れたため、そこまでの記録で終了しました。"
        }
    }

    private func resultCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(Theme.caption.weight(.bold))
                .foregroundStyle(Theme.cyan)
            content()
        }
        .padding()
        .panelStyle()
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(Theme.instrument(15))
        }
    }

    private func distanceLabel(_ meters: Double) -> String {
        if meters < 1000 {
            return "\(Int(meters)) m"
        }
        return String(format: "%.1f km", meters / 1000)
    }
}

struct MapPlaybackControls: View {
    @Binding var playbackTime: Double
    @Binding var isPlaying: Bool
    let flightTime: Double

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button {
                    if playbackTime >= flightTime - 0.05 {
                        playbackTime = 0
                    }
                    isPlaying.toggle()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(Theme.body)
                        .frame(width: 36, height: 36)
                        .background(Theme.cyan.opacity(0.2))
                        .foregroundStyle(Theme.cyan)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                Button {
                    isPlaying = false
                    playbackTime = 0
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(Theme.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Slider(value: $playbackTime, in: 0...flightTime) { editing in
                    if editing { isPlaying = false }
                }
                    .tint(Theme.cyan)

                Button {
                    isPlaying = false
                    playbackTime = flightTime
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(Theme.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Text(formatSimTime(playbackTime))
                    .font(Theme.instrument(12, weight: .bold))
                    .foregroundStyle(Theme.cyan)
                    .frame(width: 52, alignment: .trailing)
            }

            Text("スライダーで時刻を動かすと、自機・他機・雷雲がその時点の位置になります")
                .font(Theme.caption2)
                .foregroundStyle(.tertiary)
        }
        .onReceive(Timer.publish(every: 1.0 / 20.0, on: .main, in: .common).autoconnect()) { _ in
            guard isPlaying else { return }
            let next = playbackTime + (1.0 / 20.0) * 8 // 8x realtime
            if next >= flightTime {
                playbackTime = flightTime
                isPlaying = false
            } else {
                playbackTime = next
            }
        }
    }
}

struct ResultFlightMap: View {
    let stats: GameStats
    let playbackTime: Double
    @Binding var selectedEventID: UUID?
    var showEventMarkers: Bool = true

    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var pinchScale: CGFloat = 1
    @GestureState private var dragTranslation: CGSize = .zero

    /// 1 is the in-flight framing; below it pulls back to catch a track that
    /// wandered outside the map the player was flying with.
    private let minZoom: CGFloat = 0.5
    private let maxZoom: CGFloat = 4

    private var events: [FlightLogEntry] {
        stats.timeline.filter { $0.position != nil }
    }

    private var mission: Mission? { stats.playbackMission }

    private var liveZoom: CGFloat {
        min(max(zoom * pinchScale, minZoom), maxZoom)
    }

    private var livePan: CGSize {
        CGSize(width: pan.width + dragTranslation.width, height: pan.height + dragTranslation.height)
    }

    var body: some View {
        GeometryReader { geo in
            let layout = MapLayout(
                stats: stats,
                mission: mission,
                size: geo.size,
                zoom: liveZoom,
                pan: livePan
            )
            ZStack {
                Color(red: 0.02, green: 0.06, blue: 0.05)

                Canvas { context, _ in
                    drawMap(context: context, layout: layout)
                }

                if showEventMarkers {
                    ForEach(Array(events.enumerated()), id: \.element.id) { index, entry in
                        if let position = entry.position {
                            let point = layout.project(position)
                            Button {
                                selectedEventID = entry.id
                            } label: {
                                Text("\(index + 1)")
                                    .font(Theme.instrument(10, weight: .bold))
                                    .foregroundStyle(.black)
                                    .frame(width: 20, height: 20)
                                    .background(toneColor(entry.tone))
                                    .clipShape(Circle())
                                    .overlay(
                                        Circle().stroke(
                                            selectedEventID == entry.id ? Color.white : Color.clear,
                                            lineWidth: 2
                                        )
                                    )
                                    .opacity(entry.time <= playbackTime + 0.5 ? 1 : 0.35)
                            }
                            .buttonStyle(.plain)
                            .position(point)
                        }
                    }
                }

                Text("北 ↑")
                    .font(Theme.instrument(10, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 8)

                mapZoomControls
                    .zIndex(20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(8)
            }
            .contentShape(Rectangle())
            .clipped()
            .gesture(pinchGesture)
            .simultaneousGesture(panGesture)
        }
    }

    private var mapZoomControls: some View {
        VStack(spacing: 6) {
            zoomButton("plus", enabled: zoom < maxZoom - 0.01) {
                withAnimation(.easeOut(duration: 0.15)) {
                    zoom = min(maxZoom, zoom * 1.35)
                }
            }
            zoomButton("minus", enabled: zoom > minZoom + 0.01) {
                withAnimation(.easeOut(duration: 0.15)) {
                    zoom = max(minZoom, zoom / 1.35)
                }
            }
            // Reset returns to the in-flight framing, which is zoom 1 — not the
            // zoom-out limit.
            zoomButton("arrow.counterclockwise", enabled: abs(zoom - 1) > 0.01 || pan != .zero) {
                withAnimation(.easeOut(duration: 0.18)) {
                    zoom = 1
                    pan = .zero
                }
            }
        }
    }

    private func zoomButton(_ systemName: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(Theme.caption.weight(.bold))
                .foregroundStyle(enabled ? .white : .white.opacity(0.35))
                .frame(width: 32, height: 32)
                .background(Color.black.opacity(0.65))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Theme.panelBorder, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .updating($pinchScale) { value, state, _ in
                state = value.magnification
            }
            .onEnded { value in
                zoom = min(max(zoom * value.magnification, minZoom), maxZoom)
            }
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($dragTranslation) { value, state, _ in
                state = value.translation
            }
            .onEnded { value in
                pan = CGSize(
                    width: pan.width + value.translation.width,
                    height: pan.height + value.translation.height
                )
            }
    }

    private func drawMap(context: GraphicsContext, layout: MapLayout) {
        let size = layout.size
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let t = playbackTime

        for i in 1...3 {
            let r = min(size.width, size.height) * 0.15 * CGFloat(i)
            context.stroke(
                Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                with: .color(Theme.accent.opacity(0.12)),
                lineWidth: 1
            )
        }

        let isSolo = stats.scenarioID != nil
        if isSolo, let mission {
            let offsets = stats.stormOffsets(at: t)
            let worldSpan = Double(min(layout.size.width, layout.size.height)) / max(layout.scale, 1e-6)
            SoloHazardField.drawCombinedContours(
                context: context,
                mission: mission,
                simTime: t,
                stormOffsets: offsets,
                mid: layout.mid,
                span: worldSpan,
                project: { layout.project($0) }
            )
        } else {
            for mountain in stats.mountains {
                let c = layout.project(mountain.position)
                let r = mountain.radiusM * layout.scale
                let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: rect), with: .color(Theme.ground.opacity(0.45)))
                context.stroke(Path(ellipseIn: rect), with: .color(Theme.amber.opacity(0.5)), lineWidth: 1)
            }

            if let mission {
                let offsets = stats.stormOffsets(at: t)
                for (index, storm) in mission.storms.enumerated() {
                    let offset = index < offsets.count ? offsets[index] : .zero
                    let c = layout.project(storm.center(at: t) + offset)
                    let r = storm.radiusM * layout.scale
                    let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(Theme.magenta.opacity(0.18)))
                    context.stroke(Path(ellipseIn: rect), with: .color(Theme.magenta.opacity(0.65)), lineWidth: 1.2)
                }
            } else {
                for storm in stats.storms {
                    let c = layout.project(storm.position)
                    let r = storm.radiusM * layout.scale
                    let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(Theme.magenta.opacity(0.18)))
                    context.stroke(Path(ellipseIn: rect), with: .color(Theme.magenta.opacity(0.65)), lineWidth: 1.2)
                }
            }
        }

        let airport = SIMD2(stats.runwayX, stats.runwayY)
        let thr = layout.project(airport)
        let captureR = LandingCriteria.captureRadiusM * layout.scale
        context.stroke(
            Path(ellipseIn: CGRect(x: thr.x - captureR, y: thr.y - captureR, width: captureR * 2, height: captureR * 2)),
            with: .color(Theme.accent),
            lineWidth: 2
        )

        let dir = Geo.headingVector(stats.runwayHeadingDeg)
        let screenDir = CGPoint(x: dir.x, y: -dir.y)
        let shaftLen = max(captureR * 1.4, 18)
        let tip = CGPoint(x: thr.x + screenDir.x * shaftLen, y: thr.y + screenDir.y * shaftLen)
        let tail = CGPoint(x: thr.x - screenDir.x * shaftLen, y: thr.y - screenDir.y * shaftLen)
        var shaft = Path()
        shaft.move(to: tail)
        shaft.addLine(to: tip)
        context.stroke(shaft, with: .color(Theme.accent), lineWidth: 2)

        // Full track (dim) + flown portion (bright)
        if stats.trackPath.count >= 2 {
            var full = Path()
            full.move(to: layout.project(stats.trackPath[0].position))
            for point in stats.trackPath.dropFirst() {
                full.addLine(to: layout.project(point.position))
            }
            context.stroke(full, with: .color(Theme.cyan.opacity(0.25)), lineWidth: 2)

            let flown = stats.trackPath.filter { $0.t <= t + 0.01 }
            if flown.count >= 2 {
                var path = Path()
                path.move(to: layout.project(flown[0].position))
                for point in flown.dropFirst() {
                    path.addLine(to: layout.project(point.position))
                }
                context.stroke(path, with: .color(Theme.cyan.opacity(0.9)), lineWidth: 2.5)
            }
        }

        // Traffic at playback time
        if let mission {
            for tr in mission.trafficStates(at: t) {
                let p = layout.project(tr.position)
                drawAircraft(context: context, at: p, heading: tr.headingDeg, color: Theme.alertRed.opacity(0.9), size: 7)
                context.draw(
                    Text(verbatim: "\(Int(tr.altitudeFt))").font(Theme.instrument(7)).foregroundColor(.white.opacity(0.65)),
                    at: CGPoint(x: p.x + 8, y: p.y - 4),
                    anchor: .leading
                )
            }
        }

        // Ownship at playback time
        if let own = ownship(at: t) {
            let p = layout.project(own.position)
            drawAircraft(context: context, at: p, heading: own.headingDeg, color: Theme.cyan, size: 10)
        } else if let start = stats.trackPath.first {
            let p = layout.project(start.position)
            context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(Theme.cyan))
        }
    }

    private func ownship(at t: Double) -> (position: SIMD2<Double>, headingDeg: Double)? {
        let path = stats.trackPath
        guard let first = path.first else { return nil }
        if t <= first.t { return (first.position, estimatedHeading(around: 0)) }
        if let last = path.last, t >= last.t {
            return (last.position, estimatedHeading(around: path.count - 1))
        }
        for i in 0..<(path.count - 1) {
            let a = path[i]
            let b = path[i + 1]
            if t >= a.t && t <= b.t {
                let span = max(b.t - a.t, 0.001)
                let u = (t - a.t) / span
                let pos = SIMD2(
                    a.x + (b.x - a.x) * u,
                    a.y + (b.y - a.y) * u
                )
                let heading = Geo.bearing(from: a.position, to: b.position)
                return (pos, heading)
            }
        }
        return (first.position, 0)
    }

    private func estimatedHeading(around index: Int) -> Double {
        let path = stats.trackPath
        guard path.count >= 2 else { return stats.finalHeadingDeg }
        if index <= 0 {
            return Geo.bearing(from: path[0].position, to: path[1].position)
        }
        if index >= path.count - 1 {
            return Geo.bearing(from: path[path.count - 2].position, to: path[path.count - 1].position)
        }
        return Geo.bearing(from: path[index - 1].position, to: path[index + 1].position)
    }

    private func drawAircraft(context: GraphicsContext, at p: CGPoint, heading: Double, color: Color, size: CGFloat) {
        var ctx = context
        ctx.translateBy(x: p.x, y: p.y)
        ctx.rotate(by: .degrees(heading))
        var tri = Path()
        tri.move(to: CGPoint(x: 0, y: -size))
        tri.addLine(to: CGPoint(x: size * 0.7, y: size * 0.8))
        tri.addLine(to: CGPoint(x: -size * 0.7, y: size * 0.8))
        tri.closeSubpath()
        ctx.fill(tri, with: .color(color))
    }

    private func toneColor(_ tone: FlightLogTone) -> Color {
        switch tone {
        case .neutral: return Theme.cyan
        case .good: return Theme.accent
        case .warn: return Theme.amber
        case .bad: return Theme.alertRed
        }
    }
}

private struct MapLayout {
    let mid: SIMD2<Double>
    let scale: Double
    let size: CGSize
    let pan: CGSize

    init(stats: GameStats, mission: Mission?, size: CGSize, zoom: CGFloat = 1, pan: CGSize = .zero) {
        self.size = size
        self.pan = pan

        // Open on the framing the player flew with, so the replay reads at the
        // scale and position they remember. Zoom / pan moves off it from there.
        if let mission {
            let frame = Self.inFlightFrame(mission: mission, isSolo: stats.isSolo)
            mid = frame.mid
            scale = Double(min(size.width, size.height)) / frame.span * Double(zoom)
            return
        }

        // Fit track / runway / events only — distant hazards must not pull the camera out.
        var points: [SIMD2<Double>] = stats.trackPath.map(\.position)
        points.append(SIMD2(stats.runwayX, stats.runwayY))
        points.append(contentsOf: stats.timeline.compactMap(\.position))

        if points.isEmpty, let mission {
            points.append(mission.runway.threshold)
            points.append(mission.startPosition)
        }

        if points.isEmpty {
            mid = .zero
            scale = 1
            return
        }

        let xs = points.map(\.x)
        let ys = points.map(\.y)
        let minX = xs.min()!
        let maxX = xs.max()!
        let minY = ys.min()!
        let maxY = ys.max()!
        mid = SIMD2((minX + maxX) / 2, (minY + maxY) / 2)
        let span = max(max(maxX - minX, maxY - minY), LandingCriteria.captureRadiusM * 2.4)
        let padded = span * 1.12
        let baseScale = Double(min(size.width, size.height) * 0.92) / padded
        scale = baseScale * Double(zoom)
    }

    /// The map each role actually had in the air: the solo nav map's fixed
    /// frame, or the controller's north-up scope centred on the map origin.
    private static func inFlightFrame(
        mission: Mission,
        isSolo: Bool
    ) -> (mid: SIMD2<Double>, span: Double) {
        if isSolo {
            return SoloHazardField.fixedMapFrame(mission: mission)
        }
        return (.zero, mission.radarRangeM * 2)
    }

    func project(_ p: SIMD2<Double>) -> CGPoint {
        CGPoint(
            x: size.width / 2 + (p.x - mid.x) * scale + pan.width,
            y: size.height / 2 - (p.y - mid.y) * scale + pan.height
        )
    }
}
