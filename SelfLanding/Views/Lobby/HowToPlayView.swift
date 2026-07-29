import SwiftUI

/// Which guide the how-to-play sheet shows. Doubles as the sheet's sheet-item.
enum HowToPlayMode: String, Identifiable, CaseIterable {
    case pilot
    case atc
    case solo

    var id: String { rawValue }

    static func coop(_ role: Role) -> HowToPlayMode {
        role == .pilot ? .pilot : .atc
    }

    var tabTitle: String {
        switch self {
        case .pilot: return "パイロット"
        case .atc: return "管制官"
        case .solo: return "ソロ"
        }
    }

    var title: String {
        switch self {
        case .pilot: return "パイロットの遊び方"
        case .atc: return "管制官の遊び方"
        case .solo: return "ソロモードの遊び方"
        }
    }

    var accent: Color {
        switch self {
        case .pilot: return Theme.cyan
        case .atc: return Theme.magenta
        case .solo: return Theme.lcdAmber
        }
    }
}

/// Annotated screenshot: numbered dots over the image, matching numbered legend rows.
private struct GuideFigure: Identifiable {
    let image: String
    /// width / height of the asset, so marker positions stay exact.
    let aspect: CGFloat
    /// Portrait shots are capped so the whole screen stays on one page.
    var displayWidth: CGFloat? = nil
    /// Normalized (0…1) marker positions on the image.
    let markers: [(n: Int, x: CGFloat, y: CGFloat)]
    let legend: [(n: Int, title: String, text: String)]

    var id: String { image }
}

/// Section body shapes used by the guide.
private enum GuideBlock {
    /// Annotated screenshot + legend
    case figure(GuideFigure)
    /// Green check list (all required)
    case checks([String])
    /// Red bullets (how you lose)
    case warns([String])
    /// Label → value rows (hazards, scoring)
    case rows([(String, String)])
}

private struct GuideSection {
    let title: String
    var note: String? = nil
    /// Reference tables start folded so the guide stays short.
    var collapsible = false
    let block: GuideBlock
}

struct HowToPlayView: View {
    let initialMode: HowToPlayMode
    var difficulty: Difficulty = .normal
    /// When set, only this guide is shown (no mode switcher).
    var locked = false
    let onClose: () -> Void

    @State private var mode: HowToPlayMode
    @State private var zoomedFigure: GuideFigure?
    @State private var openSections: Set<String> = []

    init(
        initialMode: HowToPlayMode,
        difficulty: Difficulty = .normal,
        locked: Bool = false,
        onClose: @escaping () -> Void
    ) {
        self.initialMode = initialMode
        self.difficulty = difficulty
        self.locked = locked
        self.onClose = onClose
        _mode = State(initialValue: initialMode)
    }

    private var accent: Color { mode.accent }

    /// Co-op minimum enroute altitude, matching Mission's per-difficulty value.
    private var minAltFt: String {
        switch difficulty {
        case .easy: return "2,200"
        case .normal: return "2,500"
        case .hard: return "2,800"
        }
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                if !locked {
                    modePicker
                        .padding(.horizontal, 20)
                        .padding(.bottom, 4)
                }

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                            sectionView(section)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 40)
                }
            }
        }
        .foregroundStyle(.white)
        .animation(.easeInOut(duration: 0.2), value: mode)
        .fullScreenCover(item: $zoomedFigure) { figure in
            GuideFigureZoomView(figure: figure, accent: accent) { zoomedFigure = nil }
        }
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack {
            Text(locked ? mode.title : "遊び方")
                .font(Theme.label(12))
                .tracking(2)
                .foregroundStyle(.white.opacity(0.45))
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(Theme.callout.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(10)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var modePicker: some View {
        HStack(spacing: 0) {
            ForEach(HowToPlayMode.allCases) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { mode = item }
                } label: {
                    Text(item.tabTitle)
                        .font(Theme.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(mode == item ? .black : .white.opacity(0.5))
                        .background {
                            if mode == item {
                                Capsule(style: .continuous).fill(item.accent)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.06))
        .clipShape(Capsule(style: .continuous))
    }

    // MARK: - Sections

    private func sectionView(_ section: GuideSection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if section.collapsible {
                foldHeader(section)
            } else {
                Text(section.title)
                    .font(Theme.label(11))
                    .tracking(1)
                    .foregroundStyle(.white.opacity(0.4))
            }

            if !section.collapsible || openSections.contains(key(section)) {
                if let note = section.note {
                    Text(note)
                        .font(Theme.caption)
                        .foregroundStyle(.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }

                blockView(section.block)
            }
        }
    }

    private func foldHeader(_ section: GuideSection) -> some View {
        let open = openSections.contains(key(section))
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                if open {
                    openSections.remove(key(section))
                } else {
                    openSections.insert(key(section))
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(section.title)
                    .font(Theme.label(11))
                    .tracking(1)
                    .foregroundStyle(open ? accent : .white.opacity(0.55))
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(Theme.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.35))
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(open ? accent.opacity(0.35) : Color.white.opacity(0.08), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func key(_ section: GuideSection) -> String {
        "\(mode.rawValue)/\(section.title)"
    }

    @ViewBuilder
    private func blockView(_ block: GuideBlock) -> some View {
        switch block {
        case .figure(let figure):
            figureView(figure)

        case .checks(let items):
            VStack(alignment: .leading, spacing: 9) {
                ForEach(items, id: \.self) { text in
                    markerRow(symbol: "checkmark", color: Theme.lcdGreen, text: text)
                }
            }

        case .warns(let items):
            VStack(alignment: .leading, spacing: 9) {
                ForEach(items, id: \.self) { text in
                    markerRow(symbol: "exclamationmark", color: Theme.alertRed, text: text)
                }
            }

        case .rows(let items):
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, row in
                    HStack(alignment: .top, spacing: 12) {
                        Text(row.0)
                            .font(Theme.instrument(11, weight: .bold))
                            .foregroundStyle(accent.opacity(0.9))
                            .frame(width: 92, alignment: .leading)
                        Text(row.1)
                            .font(Theme.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 10)

                    if index < items.count - 1 {
                        Rectangle()
                            .fill(Color.white.opacity(0.07))
                            .frame(height: 1)
                    }
                }
            }
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.07), lineWidth: 1)
            )
        }
    }

    // MARK: - Figure

    private func figureView(_ figure: GuideFigure) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                zoomedFigure = figure
            } label: {
                VStack(spacing: 6) {
                    GuideFigureImage(figure: figure, accent: accent, markerSize: 22)
                        .frame(maxWidth: figure.displayWidth ?? .infinity)

                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                        Text("タップで拡大")
                    }
                    .font(Theme.label(9))
                    .foregroundStyle(.white.opacity(0.4))
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(figure.legend.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 10) {
                        numberBadge(row.n)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .font(Theme.instrument(12, weight: .bold))
                                .foregroundStyle(.white.opacity(0.9))
                            Text(row.text)
                                .font(Theme.caption)
                                .foregroundStyle(.white.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func numberBadge(_ n: Int) -> some View {
        Text("\(n)")
            .font(Theme.label(11))
            .foregroundStyle(.black)
            .frame(width: 22, height: 22)
            .background(accent)
            .clipShape(Circle())
    }

    private func markerRow(symbol: String, color: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 16, height: 16)
                .background(color.opacity(0.16))
                .clipShape(Circle())
                .padding(.top, 1)
            Text(text)
                .font(Theme.subheadline)
                .foregroundStyle(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Content

    private var sections: [GuideSection] {
        switch mode {
        case .pilot: return pilotSections
        case .atc: return atcSections
        case .solo: return soloSections
        }
    }

    private var pilotSections: [GuideSection] {
        [
            GuideSection(
                title: "コックピットの見方",
                block: .figure(
                    GuideFigure(
                        image: "GuidePilotCockpit",
                        aspect: 820.0 / 1674.0,
                        displayWidth: 235,
                        markers: [
                            (1, 0.09, 0.193),
                            (2, 0.50, 0.178),
                            (3, 0.50, 0.324),
                            (4, 0.908, 0.193),
                            (5, 0.09, 0.497),
                            (6, 0.50, 0.497),
                            (7, 0.908, 0.497),
                            (8, 0.09, 0.795),
                            (9, 0.855, 0.715),
                        ],
                        legend: [
                            (1, "速度", "kt。175未満まで落とさないと着陸できない"),
                            (2, "姿勢", "青が空、茶色が地面。傾きと機首の向き"),
                            (3, "針路", "今どちらを向いているか"),
                            (4, "高度", "ft。着陸は1,200未満"),
                            (5, "出力", "上げると速くなる。上昇にも出力が必要"),
                            (6, "ヨーク", "左右で旋回、上下で上昇・降下"),
                            (7, "車輪・フラップ・着陸灯", "着陸前に車輪とフラップを下ろす"),
                            (8, "燃料", "自分だけが見える。共有を押すと管制官に届く"),
                            (9, "指示ボックス", "管制官からの指示。達成すると自動で了解"),
                        ]
                    )
                )
            ),
            GuideSection(
                title: "着陸の条件",
                note: "すべて同時に満たすと着陸成功。",
                block: .checks([
                    "管制官から着陸許可をもらっている",
                    "空港の円の中（半径 1,500 m）",
                    "針路が滑走路の向き ±25°",
                    "高度 1,200 ft 未満",
                    "速度 175 kt 未満",
                    "車輪とフラップを出している",
                ])
            ),
            GuideSection(
                title: "墜落する原因",
                block: .warns([
                    "他機に接近しすぎる",
                    "山にぶつかる",
                    "燃料が尽きる",
                    "空港から10kmより遠い場所で高度 \(minAltFt) ft を下回る",
                    "車輪やフラップを出さないまま滑走路に入る",
                ])
            ),
        ]
    }

    private var atcSections: [GuideSection] {
        [
            GuideSection(
                title: "画面の見方",
                block: .figure(
                    GuideFigure(
                        image: "GuideAtcScreen",
                        aspect: 820.0 / 1674.0,
                        displayWidth: 235,
                        markers: [
                            (1, 0.50, 0.087),
                            (2, 0.85, 0.150),
                            (3, 0.07, 0.385),
                            (4, 0.07, 0.536),
                            (5, 0.30, 0.651),
                            (6, 0.70, 0.779),
                            (7, 0.60, 0.875),
                        ],
                        legend: [
                            (1, "空港", "着陸する滑走路と、合わせる針路"),
                            (2, "着陸成功の条件", "いま満たすべき数字と、許可を出したかどうか"),
                            (3, "レーダー", "パイロット機・他機・雷雲の位置"),
                            (4, "機体の状態", "針路・高度・速度・空港までの距離・燃料"),
                            (5, "指示を作る", "針路／高度／速度を選び、±で数字を決めて送信"),
                            (6, "着陸許可", "指示とは別のボタン。1回だけ出せる"),
                            (7, "通信ログ", "送った指示と、パイロットの返事"),
                        ]
                    )
                )
            ),
            GuideSection(
                title: "レーダーの見方",
                block: .figure(
                    GuideFigure(
                        image: "GuideAtcRadar",
                        aspect: 615.0 / 605.0,
                        markers: [
                            (1, 0.36, 0.11),
                            (2, 0.90, 0.53),
                            (3, 0.16, 0.55),
                            (4, 0.79, 0.44),
                            (5, 0.42, 0.50),
                        ],
                        legend: [
                            (1, "上が北", "地図は回らない。針路もこの向きで考える"),
                            (2, "パイロット機", "水色。向きが今の針路"),
                            (3, "他機", "オレンジ。数字はその機の高度"),
                            (4, "雷雲", "紫。入られると通信が切れる"),
                            (5, "空港", "中央の記号。緑の円が着陸できる範囲"),
                        ]
                    )
                )
            ),
            GuideSection(
                title: "着陸の条件",
                note: "パイロットにこの状態を作らせる。",
                block: .checks([
                    "着陸許可を出している",
                    "空港の緑の円の中（半径 1,500 m）",
                    "針路が滑走路の向き ±25°",
                    "高度 1,200 ft 未満",
                    "速度 175 kt 未満",
                    "パイロットが車輪とフラップを出している",
                ])
            ),
            GuideSection(
                title: "気をつけること",
                block: .warns([
                    "他機と接近させると墜落する。早めに針路か高度をずらす",
                    "空港から10kmより遠い場所では高度 \(minAltFt) ft 以上を保たせる",
                    "雷雲に入られると機影が消え、指示も届かない",
                    "燃料が尽きると墜落。残量はパイロットに共有してもらう",
                ])
            ),
        ]
    }

    private var soloSections: [GuideSection] {
        [
            GuideSection(
                title: "コックピットの見方",
                block: .figure(
                    GuideFigure(
                        image: "GuideSoloCockpit",
                        aspect: 1500.0 / 732.0,
                        markers: [
                            (1, 0.060, 0.26),
                            (2, 0.132, 0.26),
                            (3, 0.420, 0.11),
                            (4, 0.930, 0.30),
                            (5, 0.156, 0.74),
                            (6, 0.469, 0.74),
                            (7, 0.745, 0.74),
                            (8, 0.902, 0.74),
                        ],
                        legend: [
                            (1, "燃料", "満タンでおよそ30分。切れると墜落"),
                            (2, "出力", "上げると速くなる。上昇にも出力が必要"),
                            (3, "計器", "速度・姿勢・高度・針路。着陸条件を満たすと数字が緑になる"),
                            (4, "距離／着陸／損傷", "空港までの距離と、合わせるべき滑走路の向き"),
                            (5, "地図", "自機・空港・他機・危険帯（下で詳しく）"),
                            (6, "ヨーク", "左右で旋回、上下で上昇・降下"),
                            (7, "記録", "起きたことの履歴"),
                            (8, "アナウンスとスコア", "客室アナウンスのボタンと、現在の点数"),
                        ]
                    )
                )
            ),
            GuideSection(
                title: "地図の見方",
                block: .figure(
                    GuideFigure(
                        image: "GuideSoloMap",
                        aspect: 768.0 / 580.0,
                        markers: [
                            (1, 0.52, 0.33),
                            (2, 0.84, 0.36),
                            (3, 0.70, 0.64),
                            (4, 0.30, 0.68),
                            (5, 0.20, 0.83),
                        ],
                        legend: [
                            (1, "自機", "水色。とがっている向きが今の針路"),
                            (2, "到着空港", "緑の円が着陸できる範囲。矢印が滑走路の向き"),
                            (3, "最終進入", "緑の破線。ここに乗ってから空港へ入る"),
                            (4, "危険帯", "紫の等高線。内側ほど雷雲・鳥・強風が起きやすい"),
                            (5, "他機", "赤。数字はその機の高度"),
                        ]
                    )
                )
            ),
            GuideSection(
                title: "着陸の条件",
                note: "許可・車輪・フラップは不要。この4つだけ。",
                block: .checks([
                    "空港の円の中（半径 1,500 m）",
                    "針路が滑走路の向き ±25°",
                    "高度 1,200 ft 未満",
                    "速度 175 kt 未満",
                ])
            ),
            GuideSection(
                title: "墜落する原因",
                note: "ソロに山と最低高度のルールはありません。",
                block: .warns([
                    "他機に接近しすぎる",
                    "燃料が尽きる",
                    "高度を0まで下げて地面に接触する",
                ])
            ),
            GuideSection(
                title: "ハザード",
                collapsible: true,
                block: .rows([
                    ("雷雲", "中は激しく揺れ、燃料の減りが1.7倍"),
                    ("鳥", "ぶつかると損傷。出力が落ち、計器が乱れ、燃料が漏れる"),
                    ("強風", "急に高度を持っていかれる"),
                ])
            ),
            GuideSection(
                title: "客室アナウンス",
                note: "乗客の快適さが点になる。揺れているかどうかが判定の軸。",
                collapsible: true,
                block: .rows([
                    ("機内食 ×3", "押してから3秒間 揺れなければ +100、揺れたら −100"),
                    ("機内挨拶 ×1", "10秒間ヨークも出力も動かさなければ +250、動かすと −200"),
                    ("シートベルト", "揺れているのに「任意着用」だと毎秒 −3.2。穏やかなのに「着用指示」のままだと毎秒 −1"),
                    ("まもなく着陸", "押してから60秒以内に着陸すれば +900、超えると −900"),
                ])
            ),
            GuideSection(
                title: "スコア（10,000点満点）",
                note: "墜落・リタイアで終わると、合計が35%になる。",
                collapsible: true,
                block: .rows([
                    ("残り燃料", "最大 2,000。残っているほど高い"),
                    ("ニアミス", "2,000 から1回ごとに −700"),
                    ("飛行時間", "最大 2,000。早く着くほど高く、16分で0"),
                    ("乗り心地", "最大 2,000。損傷・鳥・揺れ・強風で減る"),
                    ("他機接近", "2,000 から1回ごとに −350"),
                    ("アナウンス", "上の客室アナウンスの合計"),
                ])
            ),
        ]
    }
}

/// Screenshot with numbered markers. Marker positions are normalized to the image.
private struct GuideFigureImage: View {
    let figure: GuideFigure
    let accent: Color
    let markerSize: CGFloat

    var body: some View {
        Image(figure.image)
            .resizable()
            .aspectRatio(figure.aspect, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    ForEach(Array(figure.markers.enumerated()), id: \.offset) { _, marker in
                        Text("\(marker.n)")
                            .font(Theme.label(markerSize * 0.5))
                            .foregroundStyle(.black)
                            .frame(width: markerSize, height: markerSize)
                            .background(accent)
                            .clipShape(Circle())
                            .overlay(
                                Circle().stroke(Color.black.opacity(0.55), lineWidth: 1.5)
                            )
                            .shadow(color: .black.opacity(0.6), radius: 3)
                            .position(
                                x: marker.x * geo.size.width,
                                y: marker.y * geo.size.height
                            )
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
    }
}

/// Full-screen figure: fills the height, scrolls sideways when the shot is wider than the screen.
private struct GuideFigureZoomView: View {
    let figure: GuideFigure
    let accent: Color
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { geo in
                ScrollView(.horizontal, showsIndicators: false) {
                    GuideFigureImage(figure: figure, accent: accent, markerSize: 26)
                        .frame(height: geo.size.height)
                        .frame(minWidth: geo.size.width)
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .padding(.vertical, 10)
        }
        .overlay(alignment: .topTrailing) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(Theme.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(12)
                    .background(Color.black.opacity(0.5))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(16)
        }
        .overlay(alignment: .bottom) {
            if figure.aspect > 1.4 {
                Text("横にスクロールできます")
                    .font(Theme.label(9))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.bottom, 10)
            }
        }
    }
}
