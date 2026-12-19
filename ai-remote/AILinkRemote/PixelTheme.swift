import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// MARK: - Daytime / Night Office Pixel HQ Palette

enum PixelTheme {
    // Semantic adaptive colours (Day / Night)
    static let bg = adaptive(light: 0xFFF4E0, dark: 0x14101F)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x211A33)
    static let surfaceHover = adaptive(light: 0xFFF9EE, dark: 0x2D2446)
    static let border = adaptive(light: 0x2B2340, dark: 0xF1EAFF)
    static let borderBright = adaptive(light: 0x2B2340, dark: 0xF1EAFF)
    static let shadow = adaptive(light: 0x2B2340, dark: 0x000000)

    static let textPrimary = adaptive(light: 0x2B2340, dark: 0xF1EAFF)
    static let textMuted = adaptive(light: 0x6B6185, dark: 0xA79BC6)

    /// Fixed dark ink for text/icons placed on bright brand-colour fills.
    static let inkDark = Color(hex: 0x2B2340)

    static let coral = Color(hex: 0xFF6B57)      // Claude
    static let mint = Color(hex: 0x22C07A)       // Codex
    static let sky = Color(hex: 0x3BA4FF)        // agy
    static let lavender = Color(hex: 0x9B7BFF)   // other

    static let gold = Color(hex: 0xFFB21E)       // working
    static let crimson = Color(hex: 0xF23A5E)    // needs you

    // Room wall colours (darker versions in Night office)
    static let roomLobby = adaptive(light: 0xBDE3FF, dark: 0x1F3352)
    static let roomHR = adaptive(light: 0xFFE27A, dark: 0x4A3A18)
    static let roomMeeting = adaptive(light: 0xFFB4A8, dark: 0x4E282E)
    static let roomServer = adaptive(light: 0xCDBEFF, dark: 0x322652)
    static let roomProject = adaptive(light: 0xA8EEDF, dark: 0x1D403A)
    static let roomRoof = adaptive(light: 0xFFD6E8, dark: 0x47283D)

    // World / architectural colours (night sky, lit windows stay bright)
    static let worldSky = adaptive(light: 0x8FD3FF, dark: 0x0E1730)
    static let cloud = adaptive(light: 0xFFFFFF, dark: 0x2E3859)
    static let wood = adaptive(light: 0xE7A96B, dark: 0x7A4F2B)
    static let woodDark = adaptive(light: 0xC9824A, dark: 0x52341D)
    static let plant = adaptive(light: 0x3DBA5C, dark: 0x25733A)
    static let glass = adaptive(light: 0xD8F1FF, dark: 0xFFE8A3)
    static let street = adaptive(light: 0x8C8FA3, dark: 0x222030)

    // Terminal monitor surface (keeps ANSI escape colors sharp and legible inside light Pixel HQ)
    static let terminalScreen = Color(hex: 0x161224)

    // Empty segment block for PixelBar
    static let barEmpty = adaptive(light: 0xEDE3D0, dark: 0x302747)

    // 6 carpet colours for studio rooms (first = roomProject)
    static let projectRoomColors: [Color] = [
        roomProject,
        adaptive(light: 0xFFE8A3, dark: 0x45381A),
        adaptive(light: 0xC8DFFF, dark: 0x20324D),
        adaptive(light: 0xFFD1DC, dark: 0x4A2634),
        adaptive(light: 0xD9F2B4, dark: 0x2B401E),
        adaptive(light: 0xE3D1FF, dark: 0x35254D)
    ]

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        #if os(iOS)
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        })
        #else
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
        #endif
    }

    /// Contrasting foreground colour for text/icons rendered on a solid fill.
    static func foregroundOnFill(_ color: Color) -> Color {
        if color == crimson || color == shadow { return .white }
        if color == border { return bg }
        if color == surface || color == bg ||
            color == roomLobby || color == roomHR || color == roomMeeting ||
            color == roomServer || color == roomProject || color == roomRoof ||
            projectRoomColors.contains(color) {
            return textPrimary
        }
        return inkDark
    }

    static func mono(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func cliColor(_ cli: String) -> Color {
        PixelBotKind(kindString: cli).accentColor
    }

    static func stateLook(_ s: String?) -> (color: Color, label: String) {
        switch s {
        case "waiting": return (crimson, "NEEDS YOU")
        case "working": return (gold, "WORKING")
        default: return (mint, "IDLE")
        }
    }

    static func levelColor(_ pct: Double) -> Color {
        pct >= 85 ? crimson : pct >= 60 ? gold : mint
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

#if os(iOS)
extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: alpha)
    }
}
#else
extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}
#endif

// MARK: - PixelCard

/// Sharp 0px-corner card with a 2px ink border and 3px hard ink offset shadow.
struct PixelCard<Content: View>: View {
    let borderColor: Color
    let backgroundColor: Color
    let padding: CGFloat
    let content: () -> Content

    @State private var isHovered = false
    private let enableHover: Bool

    init(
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

    var body: some View {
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
struct PixelButton: View {
    enum Tone {
        case neutral
        case accent(Color)
        case danger

        var borderColor: Color {
            PixelTheme.border
        }

        var foregroundColor: Color {
            switch self {
            case .danger: return Color.white
            case .accent(let color): return PixelTheme.foregroundOnFill(color)
            case .neutral: return PixelTheme.textPrimary
            }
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
    private let fullWidth: Bool
    private let action: () -> Void

    init(
        _ title: String? = nil,
        icon: PixelIcon.Kind? = nil,
        tone: Tone = .neutral,
        isDisabled: Bool = false,
        fullWidth: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.tone = tone
        self.isDisabled = isDisabled
        self.fullWidth = fullWidth
        self.action = action
    }

    var body: some View {
        Button(action: { SoundFX.play(.click); action() }) {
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
            .frame(maxWidth: fullWidth ? .infinity : nil)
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
            .padding(.vertical, 7)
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

struct PixelRowPressStyle: ButtonStyle {
    let flashColor: Color

    init(flashColor: Color = PixelTheme.sky) {
        self.flashColor = flashColor
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(
                Rectangle()
                    .fill(configuration.isPressed ? flashColor.opacity(0.24) : Color.clear)
                    .allowsHitTesting(false)
            )
            .offset(x: configuration.isPressed ? 1 : 0, y: configuration.isPressed ? 1 : 0)
    }
}

// MARK: - PixelBadge

/// Tiny uppercase monospaced tag with tone-tinted fill, ink text, and 1.5px ink border.
struct PixelBadge: View {
    let text: String
    let color: Color
    let filled: Bool

    init(_ text: String, color: Color = PixelTheme.textMuted, filled: Bool = false) {
        self.text = text
        self.color = color
        self.filled = filled
    }

    var body: some View {
        let bg = filled ? color : color.opacity(0.25)
        let fg = filled ? PixelTheme.foregroundOnFill(color) : PixelTheme.textPrimary

        Text(text.uppercased())
            .font(PixelTheme.mono(9, weight: .bold))
            .tracking(0.5)
            .foregroundStyle(fg)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(bg)
            .overlay(
                Rectangle()
                    .strokeBorder(PixelTheme.border, lineWidth: 1.5)
            )
    }
}

// MARK: - DoorSignBadge

struct DoorSignBadge: View {
    let text: String
    var compact: Bool = false

    var body: some View {
        Text(text.uppercased())
            .font(PixelTheme.mono(compact ? 8 : 9, weight: .bold))
            .tracking(0.5)
            .foregroundStyle(PixelTheme.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, compact ? 4 : 6)
            .padding(.vertical, 2)
            .background(PixelTheme.surface)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
    }
}

// MARK: - PixelBar

/// Segmented 10-block RPG HP/MP bar in crisp blocks; color shifts green -> gold -> crimson.
struct PixelBar: View {
    /// Normalized fill ratio in `0.0...1.0`.
    let value: Double
    let segments: Int
    let blockWidth: CGFloat
    let blockHeight: CGFloat
    let invertColorScale: Bool

    init(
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

    var body: some View {
        let filledCount = Int((value * Double(segments)).rounded(.toNearestOrAwayFromZero))
        let emptyBlock = PixelTheme.barEmpty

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
struct PixelIcon: View {
    enum Kind: CaseIterable {
        case crew
        case accounts
        case room
        case vitals
        case plus
        case play
        case check
        case refresh
        case folder
        case gear
        case stop
    }

    let kind: Kind
    let color: Color
    let pixelSize: CGFloat

    init(kind: Kind, color: Color = PixelTheme.textPrimary, pixelSize: CGFloat = 2) {
        self.kind = kind
        self.color = color
        self.pixelSize = pixelSize
    }

    var body: some View {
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
        case .gear:
            rows = [
                "..#..#..",
                ".######.",
                "##.##.##",
                "#.#..#.#",
                "#.#..#.#",
                "##.##.##",
                ".######.",
                "..#..#.."
            ]
        case .stop:
            rows = [
                "........",
                ".######.",
                ".######.",
                ".######.",
                ".######.",
                ".######.",
                ".######.",
                "........"
            ]
        }
        return rows.map { Array($0) }
    }
}

// MARK: - Room Header Strip & Empty State

struct RoomBannerStrip<Trailing: View>: View {
    let doorSign: String
    let title: String
    let wallColor: Color
    @ViewBuilder let trailing: () -> Trailing

    init(
        doorSign: String,
        title: String,
        wallColor: Color,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.doorSign = doorSign
        self.title = title
        self.wallColor = wallColor
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 8) {
            DoorSignBadge(text: doorSign)
            Text(title)
                .font(PixelTheme.mono(16, weight: .heavy))
                .foregroundStyle(PixelTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(wallColor)
        .overlay(alignment: .bottom) {
            Rectangle().fill(PixelTheme.border).frame(height: 2)
        }
    }
}

struct PixelEmptyHint: View {
    let kind: PixelBotKind
    let title: String
    let text: String
    var buttonTitle: String? = nil
    var buttonTone: PixelButton.Tone = .accent(PixelTheme.mint)
    var action: (() -> Void)? = nil

    var body: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 20) {
            VStack(spacing: 12) {
                PixelSpriteView(kind: kind, state: .idle, pixelSize: 4)
                Text(title.uppercased())
                    .font(PixelTheme.mono(12, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                Text(text)
                    .font(PixelTheme.mono(11, weight: .regular))
                    .foregroundStyle(PixelTheme.textMuted)
                    .multilineTextAlignment(.center)
                if let buttonTitle, let action {
                    PixelButton(buttonTitle, icon: .plus, tone: buttonTone, action: action)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Shared Formatting Helpers

func agoText(_ ms: Double?) -> String {
    guard let ms, ms > 0 else { return "" }
    let s = max(0, Date().timeIntervalSince1970 - ms / 1000)
    if s < 60 { return "now" }
    if s < 3600 { return "\(Int(s / 60))m ago" }
    if s < 86400 { return "\(Int(s / 3600))h ago" }
    return "\(Int(s / 86400))d ago"
}

func resetTimeText(_ ms: Double?) -> String {
    guard let ms else { return "" }
    let s = ms / 1000 - Date().timeIntervalSince1970
    if s <= 0 { return "resets now" }
    let h = Int(s / 3600), m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
    if h >= 24 {
        let f = DateFormatter()
        f.dateFormat = "EEE HH:mm"
        return "resets \(f.string(from: Date(timeIntervalSince1970: ms / 1000)))"
    }
    return h > 0 ? "resets in \(h)h \(m)m" : "resets in \(m)m"
}

func platformImage(_ data: Data) -> Image? {
    #if os(iOS)
    guard let ui = UIImage(data: data) else { return nil }
    return Image(uiImage: ui)
    #else
    guard let ns = NSImage(data: data) else { return nil }
    return Image(nsImage: ns)
    #endif
}
