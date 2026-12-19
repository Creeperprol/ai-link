import SwiftUI

/// AI replies arrive as Markdown (**bold**, *italic*, `code`, [links]).
/// Render it instead of showing the raw stars, in a readable text font (code stays monospaced).
enum RichText {
    static func attributed(_ raw: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        // "- item" / "* item" bullets and "# Heading" are block syntax: tidy them by hand.
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var l = String(line)
            if let r = l.range(of: #"^\s*[-*+]\s+"#, options: .regularExpression) { l.replaceSubrange(r, with: "• ") }
            if let r = l.range(of: #"^#{1,6}\s+"#, options: .regularExpression) { l = "**" + l[r.upperBound...] + "**" }
            return l
        }
        let text = lines.joined(separator: "\n")
        var out = (try? AttributedString(markdown: text, options: opts)) ?? AttributedString(text)
        for run in out.runs {
            if let intent = run.inlinePresentationIntent, intent.contains(.code) {
                out[run.range].font = .system(size: 11.5, design: .monospaced)
                out[run.range].backgroundColor = PixelTheme.adaptive(light: 0x000000, dark: 0xFFFFFF, opacity: 0.08)
            }
        }
        return out
    }
}

/// Chat bubble text: Markdown rendered, readable font, selectable.
struct ChatText: View {
    let text: String
    var size: CGFloat = 12.5
    var body: some View {
        Text(RichText.attributed(text))
            .font(.system(size: size, weight: .regular, design: .rounded))
            .lineSpacing(2)
    }
}
