import SwiftUI

// MARK: - Daytime Pixel HQ Palette

public enum PixelTheme {
    public static let bg = Color(hex: 0xFFF4E0)
    public static let surface = Color(hex: 0xFFFFFF)
    public static let surfaceHover = Color(hex: 0xFFF9EE)
    public static let border = Color(hex: 0x2B2340)
    public static let borderBright = Color(hex: 0x2B2340)
    public static let shadow = Color(hex: 0x2B2340)

    public static let textPrimary = Color(hex: 0x2B2340)
    public static let textMuted = Color(hex: 0x6B6185)

    public static let coral = Color(hex: 0xFF6B57)      // Claude
    public static let mint = Color(hex: 0x22C07A)       // Codex
    public static let sky = Color(hex: 0x3BA4FF)        // agy
    public static let lavender = Color(hex: 0x9B7BFF)   // other

    public static let gold = Color(hex: 0xFFB21E)       // working
    public static let crimson = Color(hex: 0xF23A5E)    // needs you

    // Room wall colours
    public static let roomLobby = Color(hex: 0xBDE3FF)
    public static let roomHR = Color(hex: 0xFFE27A)
    public static let roomMeeting = Color(hex: 0xFFB4A8)
    public static let roomServer = Color(hex: 0xCDBEFF)
    public static let roomProject = Color(hex: 0xA8EEDF)
    public static let roomRoof = Color(hex: 0xFFD6E8)

    // World / architectural colours
    public static let worldSky = Color(hex: 0x8FD3FF)
    public static let cloud = Color(hex: 0xFFFFFF)
    public static let wood = Color(hex: 0xE7A96B)
    public static let woodDark = Color(hex: 0xC9824A)
    public static let plant = Color(hex: 0x3DBA5C)
    public static let glass = Color(hex: 0xD8F1FF)
    public static let street = Color(hex: 0x8C8FA3)

    // 6 light carpet colours for project rooms (first = roomProject)
    public static let projectRoomColors: [Color] = [
        roomProject,
        Color(hex: 0xFFE8A3),
        Color(hex: 0xC8DFFF),
        Color(hex: 0xFFD1DC),
        Color(hex: 0xD9F2B4),
        Color(hex: 0xE3D1FF)
    ]

    public static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

// MARK: - PixelCard

/// Sharp 0px-corner card with a 2px ink border and 3px hard ink offset shadow.
public struct PixelCard<Content: View>: View {
    public let borderColor: Color
    public let backgroundColor: Color
    public let padding: CGFloat
    public let content: () -> Content

    @State private var isHovered = false
    private let enableHover: Bool

    public init(
        borderColor: Color = PixelTheme.border,
        backgroundColor: Color = PixelTheme.surface,
        padding: CGFloat = 12,
        enableHover: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.borderColor = borderColor
        self.backgroundColor = backgroundColor
        self.padding = padding
        self.enableHover = enableHover
        self.content = content
    }

    public var body: some View {
        let fill = (enableHover && isHovered) ? PixelTheme.surfaceHover : backgroundColor
        let stroke = (enableHover && isHovered) ? PixelTheme.borderBright : borderColor

        content()
            .padding(padding)
            .background(fill)
            .overlay(
                Rectangle()
                    .strokeBorder(stroke, lineWidth: 2)
            )
            .background(
                Rectangle()
                    .fill(PixelTheme.shadow)
                    .offset(x: 3, y: 3)
            )
            .onHover { hovering in
                if enableHover {
                    isHovered = hovering
                }
            }
    }
}

// MARK: - PixelButton

/// Compact crisp pixel button filled with its tone colour, 2px ink border, 2px hard shadow, and tactile press offset.
public struct PixelButton: View {
    public enum Tone {
        case neutral
        case accent(Color)
        case danger

        var borderColor: Color {
            PixelTheme.border
        }

        var foregroundColor: Color {
            PixelTheme.textPrimary
        }

        var fillColor: Color {
            switch self {
            case .neutral: return PixelTheme.surface
            case .accent(let color): return color
            case .danger: return PixelTheme.crimson
            }
        }
    }

    private let title: String?
    private let icon: PixelIcon.Kind?
    private let tone: Tone
    private let isDisabled: Bool
    private let action: () -> Void

    public init(
        _ title: String? = nil,
        icon: PixelIcon.Kind? = nil,
        tone: Tone = .neutral,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.tone = tone
        self.isDisabled = isDisabled
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    PixelIcon(kind: icon, color: isDisabled ? PixelTheme.textMuted : tone.foregroundColor, pixelSize: 1.5)
                }
                if let title {
                    Text(title.uppercased())
                        .font(PixelTheme.mono(11, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(isDisabled ? PixelTheme.textMuted : tone.foregroundColor)
                }
            }
        }
        .buttonStyle(PixelButtonStyle(tone: tone, isDisabled: isDisabled))
        .disabled(isDisabled)
    }
}

private struct PixelButtonStyle: ButtonStyle {
    let tone: PixelButton.Tone
    let isDisabled: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && !isDisabled
        let offset: CGFloat = pressed ? 2 : 0
        let baseFill = isDisabled ? PixelTheme.surface.opacity(0.6) : tone.fillColor
        let border = isDisabled ? PixelTheme.border.opacity(0.45) : tone.borderColor

        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                ZStack {
                    baseFill
                    if isHovered && !isDisabled {
                        Color.white.opacity(0.18)
                    }
                }
            )
            .overlay(
                Rectangle()
                    .strokeBorder(border, lineWidth: 2)
            )
            .background(
                Rectangle()
                    .fill(PixelTheme.shadow)
                    .opacity(isDisabled ? 0.3 : 1.0)
                    .offset(x: pressed ? 0 : 2, y: pressed ? 0 : 2)
            )
            .offset(x: offset, y: offset)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

// MARK: - PixelBadge

/// Tiny uppercase monospaced tag with tone-tinted fill, ink text, and 1.5px ink border.
public struct PixelBadge: View {
    public let text: String
    public let color: Color
    public let filled: Bool

    public init(_ text: String, color: Color = PixelTheme.textMuted, filled: Bool = false) {
        self.text = text
        self.color = color
        self.filled = filled
    }

    public var body: some View {
        let bg = filled ? color : color.opacity(0.25)
        let fg = (filled && (color == PixelTheme.border || color == PixelTheme.shadow))
            ? Color.white
            : PixelTheme.textPrimary

        Text(text.uppercased())
            .font(PixelTheme.mono(9, weight: .bold))
            .tracking(0.5)
            .foregroundStyle(fg)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(bg)
            .overlay(
                Rectangle()
                    .strokeBorder(PixelTheme.border, lineWidth: 1.5)
            )
    }
}

// MARK: - PixelBar

/// Segmented 10-block RPG HP/MP bar in crisp blocks; color shifts green -> gold -> crimson.
public struct PixelBar: View {
    /// Normalized fill ratio in `0.0...1.0`.
    public let value: Double
    public let segments: Int
    public let blockWidth: CGFloat
    public let blockHeight: CGFloat
    public let invertColorScale: Bool

    public init(
        value: Double,
        segments: Int = 10,
        blockWidth: CGFloat = 8,
        blockHeight: CGFloat = 10,
        invertColorScale: Bool = false
    ) {
        self.value = min(max(value, 0.0), 1.0)
        self.segments = max(1, segments)
        self.blockWidth = blockWidth
        self.blockHeight = blockHeight
        self.invertColorScale = invertColorScale
    }

    private var activeColor: Color {
        let ratio = invertColorScale ? (1.0 - value) : value
        if ratio >= 0.6 {
            return PixelTheme.mint
        } else if ratio >= 0.3 {
            return PixelTheme.gold
        } else {
            return PixelTheme.crimson
        }
    }

    public var body: some View {
        let filledCount = Int((value * Double(segments)).rounded(.toNearestOrAwayFromZero))
        let emptyBlock = Color(hex: 0xEDE3D0)

        HStack(spacing: 2) {
            ForEach(0..<segments, id: \.self) { index in
                let isFilled = index < filledCount
                Rectangle()
                    .fill(isFilled ? activeColor : emptyBlock)
                    .frame(width: blockWidth, height: blockHeight)
                    .overlay(
                        Rectangle()
                            .strokeBorder(PixelTheme.border.opacity(isFilled ? 1.0 : 0.45), lineWidth: 1)
                    )
            }
        }
        .padding(2)
        .background(PixelTheme.surface)
        .overlay(
            Rectangle()
                .strokeBorder(PixelTheme.border, lineWidth: 1.5)
        )
    }
}

// MARK: - PixelIcon

/// Crisp 8x8 integer-grid Canvas pixel icons.
public struct PixelIcon: View {
    public enum Kind: CaseIterable {
        case crew
        case accounts
        case room
        case vitals
        case plus
        case play
        case check
        case refresh
        case folder
    }

    public let kind: Kind
    public let color: Color
    public let pixelSize: CGFloat

    public init(kind: Kind, color: Color = PixelTheme.textPrimary, pixelSize: CGFloat = 2) {
        self.kind = kind
        self.color = color
        self.pixelSize = pixelSize
    }

    public var body: some View {
        let size = 8 * pixelSize
        Canvas { context, _ in
            let grid = Self.bitmap(for: kind)
            for y in 0..<8 {
                let row = grid[y]
                for x in 0..<8 {
                    if row[x] == "#" {
                        let rect = CGRect(
                            x: floor(CGFloat(x) * pixelSize),
                            y: floor(CGFloat(y) * pixelSize),
                            width: ceil(pixelSize),
                            height: ceil(pixelSize)
                        )
                        context.fill(Path(rect), with: .color(color))
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static func bitmap(for kind: Kind) -> [[Character]] {
        let rows: [String]
        switch kind {
        case .crew:
            rows = [
                "..####..",
                ".#....#.",
                ".#.##.#.",
                ".######.",
                "..####..",
                ".######.",
                ".#.##.#.",
                ".#....#."
            ]
        case .accounts:
            rows = [
                ".######.",
                "#......#",
                "#.##...#",
                "#.##.###",
                "#......#",
                "#.####.#",
                "#......#",
                ".######."
            ]
        case .room:
            rows = [
                "########",
                "#......#",
                "#.####.#",
                "#.#..#.#",
                "#.#..#.#",
                "#......#",
                "###..###",
                "..####.."
            ]
        case .vitals:
            rows = [
                "........",
                "...#....",
                "..#.#...",
                ".#...#.#",
                "#.....#.",
                "........",
                ".######.",
                "........"
            ]
        case .plus:
            rows = [
                "........",
                "...##...",
                "...##...",
                ".######.",
                ".######.",
                "...##...",
                "...##...",
                "........"
            ]
        case .play:
            rows = [
                ".#......",
                ".##.....",
                ".###....",
                ".####...",
                ".####...",
                ".###....",
                ".##.....",
                ".#......"
            ]
        case .check:
            rows = [
                "........",
                ".......#",
                "......##",
                "#....##.",
                "##..##..",
                ".####...",
                "..##....",
                "........"
            ]
        case .refresh:
            rows = [
                "..####..",
                ".#....#.",
                "#......#",
                "#....###",
                "#.......",
                "#......#",
                ".#....#.",
                "..####.."
            ]
        case .folder:
            rows = [
                "........",
                ".###....",
                "########",
                "#......#",
                "#......#",
                "#......#",
                "########",
                "........"
            ]
        }
        return rows.map { Array($0) }
    }
}
