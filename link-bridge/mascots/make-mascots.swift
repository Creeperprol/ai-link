// Draws the room mascots (the same faces as MASCOTS in room.mjs) as 256x256 PNGs for the finish notifications.
// Run: swift mascots/make-mascots.swift   (writes claude.png, codex.png, agy.png, other.png next to this file)
import AppKit

let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let mascots: [(String, [String], NSColor)] = [
  ("claude", ["▗▄▄▖", "(•ᴗ•)", "╯ ╰"], NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1)),
  ("codex", ["┌──┐", "[◉_◉]", "╯ ╰"], NSColor(red: 0.36, green: 0.70, blue: 0.42, alpha: 1)),
  ("agy", ["╭──╮", "{°ᴗ°}", "╯ ╰"], NSColor(red: 0.30, green: 0.58, blue: 0.95, alpha: 1)),
  ("other", [".--.", "(o_o)", "╯ ╰"], NSColor(red: 0.72, green: 0.58, blue: 0.90, alpha: 1)),
]

let size = 256
for (name, lines, color) in mascots {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                             bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let rect = NSRect(x: 0, y: 0, width: size, height: size)
  NSColor.clear.setFill()
  rect.fill()
  color.setFill()
  NSBezierPath(roundedRect: rect.insetBy(dx: 8, dy: 8), xRadius: 56, yRadius: 56).fill()
  let font = NSFont.monospacedSystemFont(ofSize: 54, weight: .bold)
  let style = NSMutableParagraphStyle()
  style.alignment = .center
  let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white, .paragraphStyle: style]
  let lineH: CGFloat = 62
  let top = CGFloat(size) / 2 + lineH * CGFloat(lines.count) / 2
  for (i, line) in lines.enumerated() {
    let y = top - lineH * CGFloat(i + 1)
    (line as NSString).draw(in: NSRect(x: 0, y: y, width: CGFloat(size), height: lineH + 6), withAttributes: attrs)
  }
  NSGraphicsContext.restoreGraphicsState()
  let png = rep.representation(using: .png, properties: [:])!
  try! png.write(to: here.appendingPathComponent("\(name).png"))
  print("wrote \(name).png")
}
