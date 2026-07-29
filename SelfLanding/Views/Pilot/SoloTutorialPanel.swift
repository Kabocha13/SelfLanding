import SwiftUI

/// Coaching card shown in place of the flight log during the tutorial.
struct SoloTutorialPanel: View {
    @ObservedObject var game: GameCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text("TUTORIAL")
                    .font(Theme.label(7))
                    .foregroundStyle(Theme.lcdAmber.opacity(0.85))
                Spacer(minLength: 0)
                if game.tutorialStep != nil {
                    Text("\(min(game.tutorialIndex + 1, game.tutorialStepCount))/\(game.tutorialStepCount)")
                        .font(Theme.instrument(8, weight: .bold))
                        .foregroundStyle(.white.opacity(0.4))
                        .monospacedDigit()
                }
            }
            .padding(.bottom, 5)

            if let step = game.tutorialStep {
                Text(step.title)
                    .font(Theme.instrument(12, weight: .bold))
                    .foregroundStyle(Theme.lcdAmber)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.bottom, 3)

                Text(step.detail)
                    .font(Theme.instrument(9, weight: .regular))
                    .foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                if let progress = game.tutorialProgressText {
                    Text(progress)
                        .font(Theme.instrument(10, weight: .bold))
                        .foregroundStyle(Theme.lcdGreen)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.4))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }

                if step.waitsForTap {
                    Button {
                        game.advanceTutorial()
                    } label: {
                        Text("次へ")
                            .font(Theme.label(9))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(Theme.lcdAmber)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 5)
                }
            } else {
                Text("練習完了")
                    .font(Theme.instrument(12, weight: .bold))
                    .foregroundStyle(Theme.lcdGreen)
                Spacer(minLength: 0)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.instrumentFace)
        .cockpitBezel(cornerRadius: 8)
    }
}

/// Amber pulse around the panel the current step is about.
private struct TutorialHighlight: ViewModifier {
    let active: Bool
    @State private var pulse = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Theme.lcdAmber.opacity(pulse ? 0.95 : 0.3), lineWidth: 2.5)
                        .shadow(color: Theme.lcdAmber.opacity(pulse ? 0.5 : 0), radius: 6)
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: active) { _, isActive in
                pulse = false
                guard isActive else { return }
                withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
            .onAppear {
                guard active else { return }
                withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
    }
}

extension View {
    /// Highlights this panel while the tutorial step points at it.
    func tutorialHighlight(_ active: Bool) -> some View {
        modifier(TutorialHighlight(active: active))
    }
}
