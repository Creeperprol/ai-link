import SwiftUI
import AILinkMacCore

// MARK: - Original 16x16 Office Robot-Cat Mascot

/// An original 16x16 pixel-art office robot-cat wearing a tie, drawn in code.
public struct MascotSpriteView: View {
    public let pixelSize: CGFloat
    public var animate: Bool
    public var hopTrigger: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(pixelSize: CGFloat = 3, animate: Bool = true, hopTrigger: Int = 0) {
        self.pixelSize = pixelSize
        self.animate = animate
        self.hopTrigger = hopTrigger
    }

    // 16 columns x 16 rows:
    // . = transparent
    // O = ink outline (#2B2340)
    // G = warm gold/amber fur (#FFB21E)
    // C = cream belly/muzzle (#FFF4E0)
    // W = crisp white collar (#FFFFFF)
    // T = coral/red tie (#FF6B57)
    // E = eye (#2B2340)
    // P = blush cheek (#FF9E91)
    // A = antenna tip (#3BA4FF)
    private static let grid: [String] = [
        ".......OO.......",
        ".......AO.......",
        "..OO...OO...OO..",
        ".OGGOOOOOOOGGO..",
        ".OGGGGGGGGGGGGO.",
        ".OGGGGGGGGGGGGO.",
        "OOGGEGGGGGGGEGOO",
        ".OGGPCCCCCCPGGO.",
        "OOGGCCCCCCCCGGOO",
        ".OOGCCCCCCCCGOO.",
        "..OOWWWTWWWWWOO.",
        "..OGGGTTTGGGGGO.",
        "..OGGGTTTGGGGGO.",
        "..OGGGGTGGGGGO..",
        "...OOOGGGOOOO...",
        "...OO.....OO...."
    ]

    public var body: some View {
        if animate && !reduceMotion {
            LiveTimeline(by: 0.45) { context in
                let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.45)
                Canvas { canvas, _ in
                    draw(in: &canvas, tick: tick)
                }
                .frame(width: 16 * pixelSize, height: 18 * pixelSize)
            }
            .accessibilityHidden(true)
        } else {
            Canvas { canvas, _ in
                draw(in: &canvas, tick: 0)
            }
            .frame(width: 16 * pixelSize, height: 18 * pixelSize)
            .accessibilityHidden(true)
        }
    }

    private func draw(in context: inout GraphicsContext, tick: Int) {
        let isBlinking = animate && !reduceMotion && (tick % 7 == 0)
        let bobY = (animate && !reduceMotion && (tick % 2 == 1)) ? 1 : 0
        let baseY = 1 + bobY

        for row in 0..<16 {
            let chars = Array(Self.grid[row])
            for col in 0..<16 {
                let ch = chars[col]
                guard let color = colorFor(ch, isBlinking: isBlinking) else { continue }
                let rect = CGRect(
                    x: CGFloat(col) * pixelSize,
                    y: CGFloat(baseY + row) * pixelSize,
                    width: pixelSize,
                    height: pixelSize
                )
                context.fill(Path(rect), with: .color(color))
            }
        }
    }

    private func colorFor(_ ch: Character, isBlinking: Bool) -> Color? {
        switch ch {
        case ".": return nil
        case "O": return PixelTheme.border
        case "G": return PixelTheme.gold
        case "C": return PixelTheme.bg
        case "W": return PixelTheme.surface
        case "T": return PixelTheme.coral
        case "P": return Color(hex: 0xFF9E91)
        case "A": return PixelTheme.sky
        case "E": return isBlinking ? PixelTheme.gold : PixelTheme.border
        default: return nil
        }
    }
}

// MARK: - Boss Office Mascot + Reactive Speech Bubble

struct BossMascotBanner: View {
    @ObservedObject var monitor: LinkMonitor

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hopOffset: CGFloat = 0
    @State private var tipIndex: Int = -1
    @State private var hopCount: Int = 0

    private static let tips: [String] = [
        "Tip: Click a studio room to watch workers!",
        "Tip: Promote any worker with the 👔 button.",
        "Tip: Send goals from your iPhone anytime!",
        "Tip: Drag workers between dept zones in a studio."
    ]

    private var stateMessage: (text: String, tone: Color) {
        if monitor.bosses.isEmpty {
            return ("Hire a boss to get started!", PixelTheme.gold)
        }
        guard let latest = monitor.bossProjects.first else {
            return ("Ready! Give the boss a goal.", PixelTheme.mint)
        }
        switch latest.status {
        case .planning:
            return ("Boss is planning…", PixelTheme.lavender)
        case .working:
            let count = max(1, latest.tasks.filter { $0.status == .doing }.count)
            return ("\(count) tasks in progress", PixelTheme.gold)
        case .reviewing:
            return ("Checking the work…", PixelTheme.sky)
        case .done:
            return ("Done! Read the report ↓", PixelTheme.mint)
        case .failed:
            return ("Something went wrong — see the log", PixelTheme.crimson)
        }
    }

    var body: some View {
        let state = stateMessage
        let showingTip = tipIndex >= 0
        let bubbleText = showingTip ? Self.tips[tipIndex % Self.tips.count] : state.text

        HStack(alignment: .center, spacing: 12) {
            Button {
                hopAndCycleTip()
            } label: {
                MascotSpriteView(pixelSize: 3, animate: true, hopTrigger: hopCount)
                    .offset(y: hopOffset)
                    .padding(6)
                    .background(PixelTheme.roomHR.opacity(0.65))
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    .background(Rectangle().fill(PixelTheme.shadow).offset(x: 2, y: 2))
            }
            .buttonStyle(.plain)
            .help("Click for a tip!")

            HStack(spacing: 8) {
                if showingTip {
                    PixelBadge("TIP", color: PixelTheme.sky, filled: true)
                } else {
                    Rectangle()
                        .fill(state.tone)
                        .frame(width: 8, height: 8)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                }

                Text(bubbleText)
                    .font(PixelTheme.mono(11, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .lineLimit(2)

                Spacer(minLength: 0)

                if showingTip {
                    Button {
                        tipIndex = -1
                    } label: {
                        Text("×")
                            .font(PixelTheme.mono(11, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(PixelTheme.surface)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
            .background(Rectangle().fill(PixelTheme.shadow).offset(x: 3, y: 3))
        }
    }

    private func hopAndCycleTip() {
        Sfx.play(.mascot)
        hopCount += 1
        tipIndex = (tipIndex + 1) % Self.tips.count
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.12)) {
            hopOffset = -8
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
            withAnimation(.easeIn(duration: 0.12)) {
                hopOffset = 0
            }
        }
    }
}
