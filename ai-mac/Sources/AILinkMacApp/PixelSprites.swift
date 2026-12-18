import SwiftUI

// MARK: - Bot Types & States

public enum PixelBotKind: String, CaseIterable, Sendable {
    case claude
    case codex
    case agy
    case other

    public var accentColor: Color {
        switch self {
        case .claude: return PixelTheme.coral
        case .codex: return PixelTheme.mint
        case .agy: return PixelTheme.sky
        case .other: return PixelTheme.lavender
        }
    }

    public var highlightColor: Color {
        switch self {
        case .claude: return Color(hex: 0xFFB5AB)
        case .codex: return Color(hex: 0x7FF2BC)
        case .agy: return Color(hex: 0x99D1FF)
        case .other: return Color(hex: 0xD2C2FF)
        }
    }

    public var shadowColor: Color {
        switch self {
        case .claude: return Color(hex: 0xD94836)
        case .codex: return Color(hex: 0x16995E)
        case .agy: return Color(hex: 0x227BD9)
        case .other: return Color(hex: 0x7352D9)
        }
    }

    public init(kindString: String) {
        let lower = kindString.lowercased()
        if lower.contains("claude") {
            self = .claude
        } else if lower.contains("codex") {
            self = .codex
        } else if lower.contains("agy") || lower.contains("antigravity") {
            self = .agy
        } else {
            self = .other
        }
    }
}

public enum PixelBotState: Sendable, Equatable {
    case idle
    case working
    case waiting
}

// MARK: - PixelSpriteView

/// Crisp 12x12 integer-grid pixel-art mascot sprite with 0.45s periodic animation.
public struct PixelSpriteView: View {
    public let kind: PixelBotKind
    public let state: PixelBotState
    public let pixelSize: CGFloat

    public init(kind: PixelBotKind, state: PixelBotState = .idle, pixelSize: CGFloat = 3) {
        self.kind = kind
        self.state = state
        self.pixelSize = pixelSize
    }

    public var body: some View {
        LiveTimeline(by: 0.45) { context in
            let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.45)
            Canvas { canvas, _ in
                drawSprite(in: &canvas, tick: tick)
            }
            .frame(width: 12 * pixelSize, height: 15 * pixelSize)
        }
        .accessibilityHidden(true)
    }

    private func drawSprite(in context: inout GraphicsContext, tick: Int) {
        let isBlinking = (state == .idle) && (tick % 7 == 0)
        let yBounce: Int = (state == .working && tick % 2 == 1) ? -1 : 0
        // Base top offset leaves 3 logical pixels of headroom for '!' / sparkle.
        let baseY = 3 + yBounce

        let grid = Self.grid(for: kind)
        // Pass 1: 1px ink silhouette outline
        for row in 0..<12 {
            let chars = grid[row]
            for col in 0..<12 {
                guard chars[col] != "." else { continue }
                fillOutlinePixel(in: &context, x: col, y: baseY + row)
            }
        }
        // Pass 2: sprite pixels on top
        for row in 0..<12 {
            let chars = grid[row]
            for col in 0..<12 {
                let ch = chars[col]
                guard let color = colorForPixel(ch, isBlinking: isBlinking) else { continue }
                fillPixel(in: &context, x: col, y: baseY + row, color: color)
            }
        }

        if state == .working {
            drawWorkingSparkle(in: &context, tick: tick)
        } else if state == .waiting {
            drawWaitingAlert(in: &context, tick: tick)
        }
    }

    private func drawWorkingSparkle(in context: inout GraphicsContext, tick: Int) {
        let phase = tick % 4
        let sx: Int
        let sy: Int
        switch phase {
        case 0: (sx, sy) = (1, 1)
        case 1: (sx, sy) = (10, 0)
        case 2: (sx, sy) = (0, 3)
        default: (sx, sy) = (11, 2)
        }
        let color = (tick % 2 == 0) ? PixelTheme.gold : Color.white
        fillOutlinePixel(in: &context, x: sx, y: sy)
        fillPixel(in: &context, x: sx, y: sy, color: color)
    }

    private func drawWaitingAlert(in context: inout GraphicsContext, tick: Int) {
        let bright = (tick % 2 == 0)
        let color = bright ? PixelTheme.crimson : Color(hex: 0xFF8FA3)
        let yShift = bright ? 0 : 1
        let coords = [(5, 0), (6, 0), (5, 1), (6, 1), (5, 3), (6, 3)]
        for (x, y) in coords {
            fillOutlinePixel(in: &context, x: x, y: y + yShift)
        }
        for (x, y) in coords {
            fillPixel(in: &context, x: x, y: y + yShift, color: color)
        }
    }

    private func fillOutlinePixel(in context: inout GraphicsContext, x: Int, y: Int) {
        let rect = CGRect(
            x: floor(CGFloat(x) * pixelSize) - 1,
            y: floor(CGFloat(y) * pixelSize) - 1,
            width: ceil(pixelSize) + 2,
            height: ceil(pixelSize) + 2
        )
        context.fill(Path(rect), with: .color(PixelTheme.border))
    }

    private func fillPixel(in context: inout GraphicsContext, x: Int, y: Int, color: Color) {
        let rect = CGRect(
            x: floor(CGFloat(x) * pixelSize),
            y: floor(CGFloat(y) * pixelSize),
            width: ceil(pixelSize),
            height: ceil(pixelSize)
        )
        context.fill(Path(rect), with: .color(color))
    }

    private func colorForPixel(_ ch: Character, isBlinking: Bool) -> Color? {
        switch ch {
        case ".":
            return nil
        case "#":
            return kind.accentColor
        case "H":
            return kind.highlightColor
        case "D":
            return kind.shadowColor
        case "S":
            return PixelTheme.border
        case "E":
            return isBlinking ? kind.shadowColor : Color.white
        case "B":
            return isBlinking ? kind.shadowColor : PixelTheme.border
        case "W":
            return Color.white
        case "G":
            return isBlinking ? kind.shadowColor : Color(hex: 0x7FF2BC)
        default:
            return nil
        }
    }

    // Legend:
    // '.' transparent
    // '#' primary body color
    // 'H' highlight
    // 'D' shadow / dark trim
    // 'S' terminal screen dark
    // 'E' bright eye (blinks to D)
    // 'B' dark eye (blinks to D)
    // 'W' white accent
    // 'G' glowing visor glyph (blinks to D)
    private static func grid(for kind: PixelBotKind) -> [[Character]] {
        let rows: [String]
        switch kind {
        case .claude:
            // Coral cute rounded bot with little ears & warm eyes
            rows = [
                "..HH....HH..",
                "..##....##..",
                ".HHHHHHHHHH.",
                ".##########.",
                "#H########H#",
                "#H#B####B#H#",
                "#H#B####B#H#",
                ".##########.",
                ".DD######DD.",
                "..DDDDDDDD..",
                "...##..##...",
                "...DD..DD..."
            ]
        case .codex:
            // Mint boxy terminal bot with >_ visor
            rows = [
                ".....HH.....",
                ".HHHHHHHHHH.",
                ".##########.",
                ".#SSSSSSSS#.",
                ".#SGSSSSSS#.",
                ".#SSGSGGSS#.",
                ".#SSSSSSSS#.",
                ".DDDDDDDDDD.",
                "..########..",
                "..#DDDDDD#..",
                "...##..##...",
                "...DD..DD..."
            ]
        case .agy:
            // Sky-blue starry bot with star crest
            rows = [
                ".....WW.....",
                "....H##H....",
                "..HHHHHHHH..",
                ".##########.",
                ".#S######S#.",
                ".#SE####ES#.",
                ".#SSSSSSSS#.",
                ".DDDD##DDDD.",
                "..########..",
                "..DD####DD..",
                "...##..##...",
                "..DDD..DDD.."
            ]
        case .other:
            // Lavender friendly bot
            rows = [
                "....HHHH....",
                "...######...",
                ".HHHHHHHHHH.",
                ".##########.",
                ".#SS####SS#.",
                ".#SE####ES#.",
                ".##########.",
                ".DD######DD.",
                "..########..",
                "..DDDDDDDD..",
                "...##..##...",
                "...DD..DD..."
            ]
        }
        return rows.map { Array($0) }
    }
}
