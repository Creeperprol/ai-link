import Foundation
import SwiftUI

public enum ANSIParser {
    private struct SGRState {
        var fg: Color? = nil
        var bg: Color? = nil
        var bold: Bool = false
        var dim: Bool = false
        var italic: Bool = false
        var underline: Bool = false
        var inverse: Bool = false

        mutating func reset() {
            fg = nil
            bg = nil
            bold = false
            dim = false
            italic = false
            underline = false
            inverse = false
        }

        var attributeContainer: AttributeContainer {
            var attrs = AttributeContainer()
            var effectiveFg = fg
            var effectiveBg = bg
            if inverse {
                effectiveFg = bg ?? Color(red: 0.08, green: 0.09, blue: 0.11)
                effectiveBg = fg ?? Color(red: 0.90, green: 0.91, blue: 0.94)
            }
            if let f = effectiveFg {
                attrs.foregroundColor = dim ? f.opacity(0.65) : f
            }
            if let b = effectiveBg {
                attrs.backgroundColor = b
            }
            var intent: InlinePresentationIntent = []
            if bold { intent.insert(.stronglyEmphasized) }
            if italic { intent.insert(.emphasized) }
            if !intent.isEmpty {
                attrs.inlinePresentationIntent = intent
            }
            if underline {
                attrs.underlineStyle = .single
            }
            return attrs
        }
    }

    public static func strip(_ text: String) -> String {
        String(attributed(text).characters)
    }

    public static func attributed(_ text: String) -> AttributedString {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "")
        var output = AttributedString()
        var state = SGRState()
        var chunk = String.UnicodeScalarView()

        func flushChunk() {
            guard !chunk.isEmpty else { return }
            let segment = String(chunk)
            chunk.removeAll(keepingCapacity: true)
            output.append(AttributedString(segment, attributes: state.attributeContainer))
        }

        let scalars = normalized.unicodeScalars
        var i = scalars.startIndex
        while i < scalars.endIndex {
            let s = scalars[i]
            if s.value == 0x1B {
                let next = scalars.index(after: i)
                guard next < scalars.endIndex else {
                    i = next
                    break
                }
                let marker = scalars[next]
                if marker == "[" {
                    // CSI: ESC [ params finalByte (0x40...0x7E)
                    flushChunk()
                    var p = scalars.index(after: next)
                    var paramScalars = String.UnicodeScalarView()
                    var finalScalar: UnicodeScalar? = nil
                    while p < scalars.endIndex {
                        let ch = scalars[p]
                        if ch.value >= 0x40 && ch.value <= 0x7E {
                            finalScalar = ch
                            p = scalars.index(after: p)
                            break
                        }
                        paramScalars.append(ch)
                        p = scalars.index(after: p)
                    }
                    if finalScalar == "m" {
                        applySGR(String(paramScalars), to: &state)
                    }
                    i = p
                    continue
                } else if marker == "]" {
                    // OSC: ESC ] ... (BEL or ST)
                    flushChunk()
                    var p = scalars.index(after: next)
                    while p < scalars.endIndex {
                        let ch = scalars[p]
                        if ch.value == 0x07 {
                            p = scalars.index(after: p)
                            break
                        }
                        if ch.value == 0x1B {
                            let afterEsc = scalars.index(after: p)
                            if afterEsc < scalars.endIndex && scalars[afterEsc] == "\\" {
                                p = scalars.index(after: afterEsc)
                                break
                            }
                        }
                        p = scalars.index(after: p)
                    }
                    i = p
                    continue
                } else {
                    // Other short ESC sequence
                    flushChunk()
                    i = scalars.index(after: next)
                    continue
                }
            } else {
                chunk.append(s)
                i = scalars.index(after: i)
            }
        }
        flushChunk()
        return output
    }

    private static func applySGR(_ raw: String, to state: inout SGRState) {
        if raw.isEmpty {
            state.reset()
            return
        }
        // Handle both semicolon-separated (standard) and colon-separated extended forms.
        let tokens = raw.split(separator: ";", omittingEmptySubsequences: false)
        var idx = 0
        while idx < tokens.count {
            let token = tokens[idx]
            if token.contains(":") {
                let sub = token.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
                if let head = sub.first ?? nil {
                    if head == 38 || head == 48 {
                        let isFg = (head == 38)
                        if sub.count >= 3, sub[1] == 5, let n = sub[2] {
                            let c = xtermColor(n)
                            if isFg { state.fg = c } else { state.bg = c }
                        } else if sub.count >= 5, sub[1] == 2 {
                            // Either 38:2:r:g:b or 38:2:colorspace:r:g:b
                            let offset = sub.count >= 6 ? 3 : 2
                            if let r = sub[offset], let g = sub[offset + 1], let b = sub[offset + 2] {
                                let c = rgbColor(r, g, b)
                                if isFg { state.fg = c } else { state.bg = c }
                            }
                        }
                    } else {
                        applySingleCode(head, to: &state)
                    }
                }
                idx += 1
                continue
            }

            let code = token.isEmpty ? 0 : (Int(token) ?? -1)
            if code == 38 || code == 48 {
                let isFg = (code == 38)
                if idx + 1 < tokens.count, let mode = Int(tokens[idx + 1]) {
                    if mode == 5, idx + 2 < tokens.count, let n = Int(tokens[idx + 2]) {
                        let c = xtermColor(n)
                        if isFg { state.fg = c } else { state.bg = c }
                        idx += 3
                        continue
                    } else if mode == 2, idx + 4 < tokens.count,
                              let r = Int(tokens[idx + 2]),
                              let g = Int(tokens[idx + 3]),
                              let b = Int(tokens[idx + 4]) {
                        let c = rgbColor(r, g, b)
                        if isFg { state.fg = c } else { state.bg = c }
                        idx += 5
                        continue
                    }
                }
                idx += 1
                continue
            }

            if code >= 0 {
                applySingleCode(code, to: &state)
            }
            idx += 1
        }
    }

    private static func applySingleCode(_ code: Int, to state: inout SGRState) {
        switch code {
        case 0:
            state.reset()
        case 1:
            state.bold = true
        case 2:
            state.dim = true
        case 3:
            state.italic = true
        case 4:
            state.underline = true
        case 7:
            state.inverse = true
        case 21, 22:
            state.bold = false
            state.dim = false
        case 23:
            state.italic = false
        case 24:
            state.underline = false
        case 27:
            state.inverse = false
        case 30...37:
            state.fg = basicColor(code - 30)
        case 39:
            state.fg = nil
        case 40...47:
            state.bg = basicColor(code - 40)
        case 49:
            state.bg = nil
        case 90...97:
            state.fg = basicColor(code - 90 + 8)
        case 100...107:
            state.bg = basicColor(code - 100 + 8)
        default:
            break
        }
    }

    private static func basicColor(_ index: Int) -> Color {
        switch index {
        case 0: return Color(red: 0.12, green: 0.12, blue: 0.14)
        case 1: return Color(red: 0.86, green: 0.28, blue: 0.28)
        case 2: return Color(red: 0.28, green: 0.78, blue: 0.36)
        case 3: return Color(red: 0.88, green: 0.74, blue: 0.24)
        case 4: return Color(red: 0.30, green: 0.56, blue: 0.94)
        case 5: return Color(red: 0.78, green: 0.42, blue: 0.86)
        case 6: return Color(red: 0.24, green: 0.76, blue: 0.82)
        case 7: return Color(red: 0.86, green: 0.87, blue: 0.90)
        case 8: return Color(red: 0.46, green: 0.48, blue: 0.52)
        case 9: return Color(red: 0.98, green: 0.42, blue: 0.42)
        case 10: return Color(red: 0.42, green: 0.92, blue: 0.52)
        case 11: return Color(red: 0.98, green: 0.88, blue: 0.38)
        case 12: return Color(red: 0.48, green: 0.72, blue: 1.00)
        case 13: return Color(red: 0.92, green: 0.58, blue: 0.98)
        case 14: return Color(red: 0.42, green: 0.90, blue: 0.96)
        default: return Color(red: 1.0, green: 1.0, blue: 1.0)
        }
    }

    private static func xtermColor(_ n: Int) -> Color {
        let clamped = max(0, min(255, n))
        if clamped < 16 {
            return basicColor(clamped)
        }
        if clamped < 232 {
            let c = clamped - 16
            let rIdx = c / 36
            let gIdx = (c % 36) / 6
            let bIdx = c % 6
            func level(_ idx: Int) -> Int { idx == 0 ? 0 : (55 + 40 * idx) }
            return rgbColor(level(rIdx), level(gIdx), level(bIdx))
        }
        let gray = 8 + 10 * (clamped - 232)
        return rgbColor(gray, gray, gray)
    }

    private static func rgbColor(_ r: Int, _ g: Int, _ b: Int) -> Color {
        Color(
            red: Double(max(0, min(255, r))) / 255.0,
            green: Double(max(0, min(255, g))) / 255.0,
            blue: Double(max(0, min(255, b))) / 255.0
        )
    }
}
