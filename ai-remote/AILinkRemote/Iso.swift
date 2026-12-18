import SwiftUI

// CONTRACT §20: "2D at an angle". The ONLY place with the projection math.
// Same file (same API) lives in ai-mac/Sources/AILinkMacApp/Iso.swift and ai-remote/AILinkRemote/Iso.swift.
//
// The 2D floor plan (x right, y down) is seen from the front at a 3/4 top-down angle (classic pixel RPG / office sim):
//   screen.x = origin.x + x * tile
//   screen.y = origin.y + y * tile * 0.6 - z          (floor foreshortened vertically; z is height in screen px)
// The back wall (y = floor top) is a tall strip above the floor, side walls are thin slanted strips, objects show
// their front face + top face, and everything is depth-sorted by y (front items draw later).

struct Iso: Equatable {
    /// Uniform scale of the floor (1 = the old 2D size).
    var tile: CGFloat
    var origin: CGPoint

    static let ySquash: CGFloat = 0.6

    init(tile: CGFloat, origin: CGPoint) {
        self.tile = tile
        self.origin = origin
    }

    // MARK: Projection

    func project(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat = 0) -> CGPoint {
        CGPoint(x: origin.x + x * tile, y: origin.y + y * tile * Iso.ySquash - z)
    }

    func project(_ p: CGPoint, _ z: CGFloat = 0) -> CGPoint { project(p.x, p.y, z) }

    /// Screen point -> floor (x, y) at z = 0. Use for taps / clicks, then reuse the old 2D hit tests.
    func unproject(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - origin.x) / tile, y: (p.y - origin.y) / (tile * Iso.ySquash))
    }

    /// Screen point -> floor (x, y) for a point that sits at height z (e.g. the head of a sprite).
    func unproject(_ p: CGPoint, z: CGFloat) -> CGPoint { unproject(CGPoint(x: p.x, y: p.y + z)) }

    /// Floor plane transform: draw the old flat 2D art inside `ctx.concatenate(iso.floorAffine)`.
    var floorAffine: CGAffineTransform {
        CGAffineTransform(a: tile, b: 0, c: 0, d: tile * Iso.ySquash, tx: origin.x, ty: origin.y)
    }

    /// Transform for art drawn on the back wall (floor y = y0). Art coords: u along +x, v down from the wall top.
    func backWallAffine(y0: CGFloat = 0, height: CGFloat) -> CGAffineTransform {
        let o = project(0, y0, height)
        return CGAffineTransform(a: tile, b: 0, c: 0, d: 1, tx: o.x, ty: o.y)
    }

    /// Side walls are thin strips now (no art on them); kept so old call sites still compile. Art lands in a 1px sliver.
    func leftWallAffine(x0: CGFloat = 0, depth: CGFloat, height: CGFloat) -> CGAffineTransform {
        let o = project(x0, depth, height)
        return CGAffineTransform(a: 0.001, b: 0, c: 0, d: 1, tx: o.x, ty: o.y)
    }

    // MARK: Fit

    /// Logical (floor-space) size to hand to the old 2D layout code so that, once squashed, it fills `size` at tile = 1.
    /// `topInset` is the old 2D wall strip height inside the logical size (the floor starts at y = topInset).
    static func logicalSize(for size: CGSize, topInset: CGFloat, wallHeight: CGFloat, margin: CGFloat = 4) -> CGSize {
        let floorScreenH = max(40, size.height - wallHeight - margin * 2)
        return CGSize(width: max(40, size.width - margin * 2), height: topInset + floorScreenH / Iso.ySquash)
    }

    /// Fit a floor rectangle (old 2D coords) plus `wallHeight` of back wall into `size`, centred.
    static func fit(floor: CGRect, in size: CGSize, wallHeight: CGFloat, margin: CGFloat = 6, maxTile: CGFloat = 3.2) -> Iso {
        let tw = (size.width - margin * 2) / max(1, floor.width)
        let th = (size.height - margin * 2 - wallHeight) / max(1, floor.height * Iso.ySquash)
        let tile = max(0.1, min(tw, th, maxTile))
        var probe = Iso(tile: tile, origin: .zero)
        let left = probe.project(floor.minX, floor.minY).x
        let right = probe.project(floor.maxX, floor.minY).x
        let top = probe.project(floor.minX, floor.minY, wallHeight).y
        let bottom = probe.project(floor.maxX, floor.maxY).y
        probe.origin = CGPoint(x: (size.width - (right - left)) * 0.5 - left,
                               y: (size.height - (bottom - top)) * 0.5 - top)
        return probe
    }

    // MARK: Paths

    /// Floor rectangle (or any rect) at height z.
    func floorPath(_ r: CGRect, z: CGFloat = 0) -> Path {
        var p = Path()
        p.move(to: project(r.minX, r.minY, z))
        p.addLine(to: project(r.maxX, r.minY, z))
        p.addLine(to: project(r.maxX, r.maxY, z))
        p.addLine(to: project(r.minX, r.maxY, z))
        p.closeSubpath()
        return p
    }

    func polygon(_ pts: [CGPoint]) -> Path {
        var p = Path()
        guard let f = pts.first else { return p }
        p.move(to: f)
        for q in pts.dropFirst() { p.addLine(to: q) }
        p.closeSubpath()
        return p
    }

    /// Vertical quad standing on the floor edge (x0,y0)->(x1,y1) from z0 to z1.
    func wallPath(from a: CGPoint, to b: CGPoint, z0: CGFloat = 0, z1: CGFloat) -> Path {
        polygon([project(a.x, a.y, z0), project(b.x, b.y, z0), project(b.x, b.y, z1), project(a.x, a.y, z1)])
    }

    // MARK: Boxes

    static let sideLeftShade: Double = 0.15    // kept name: front face shade
    static let sideRightShade: Double = 0.30

    /// Extruded box seen from the front: top face = color, front face = color darkened, 2px ink outline.
    /// x,y,w,d are floor units; h (and z base) are screen px.
    func box(_ ctx: inout GraphicsContext, x: CGFloat, y: CGFloat, w: CGFloat, d: CGFloat, h: CGFloat, color: Color,
             z: CGFloat = 0, ink: Color = PixelTheme.border, lineWidth: CGFloat = 2, topColor: Color? = nil) {
        let top = z + h
        let a = project(x, y, top), b = project(x + w, y, top), c = project(x + w, y + d, top), e = project(x, y + d, top)
        let c0 = project(x + w, y + d, z), e0 = project(x, y + d, z)
        let front = polygon([e, c, c0, e0])
        let topP = polygon([a, b, c, e])
        ctx.fill(front, with: .color(color))
        ctx.fill(front, with: .color(.black.opacity(Iso.sideLeftShade)))
        ctx.fill(topP, with: .color(topColor ?? color))
        if lineWidth > 0 {
            ctx.stroke(front, with: .color(ink), lineWidth: lineWidth)
            ctx.stroke(topP, with: .color(ink), lineWidth: lineWidth)
        }
    }

    func box(_ ctx: inout GraphicsContext, rect r: CGRect, h: CGFloat, color: Color, z: CGFloat = 0,
             ink: Color = PixelTheme.border, lineWidth: CGFloat = 2, topColor: Color? = nil) {
        box(&ctx, x: r.minX, y: r.minY, w: r.width, d: r.height, h: h, color: color, z: z, ink: ink, lineWidth: lineWidth, topColor: topColor)
    }

    /// Flat slab (floor tile / rug / thin pad) that still shows its front edge.
    func slab(_ ctx: inout GraphicsContext, _ r: CGRect, h: CGFloat = 3, color: Color, z: CGFloat = 0, lineWidth: CGFloat = 1.5) {
        box(&ctx, rect: r, h: h, color: color, z: z, lineWidth: lineWidth)
    }

    // MARK: Upright drawing (sprites / props reuse their old 2D draw code)

    /// A copy of ctx translated so old 2D art whose foot is at floor (fx, fy) lands on the projected foot (at height z).
    func upright(_ ctx: GraphicsContext, foot: CGPoint, z: CGFloat = 0) -> GraphicsContext {
        var c = ctx
        let p = project(foot.x, foot.y, z)
        c.translateBy(x: p.x - foot.x, y: p.y - foot.y)
        return c
    }

    // MARK: Painter's algorithm

    /// Sort key: items with a larger y (nearer the bottom / the camera) draw later; ties by z, then x.
    static func depth(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat = 0) -> CGFloat { y * 1000 + z + x * 0.001 }

    static func painter<T>(_ items: [T], key: (T) -> CGFloat) -> [T] { items.sorted { key($0) < key($1) } }

    // MARK: Keyboard walking

    /// Arrow keys move on screen directions, which now equal floor directions.
    static func floorStep(screenDX: CGFloat, screenDY: CGFloat) -> CGPoint { CGPoint(x: screenDX, y: screenDY) }
}

// MARK: - viewStyle ("angled" default | "2d")

enum ViewStyle {
    static let key = "viewStyle"
    static let iso = "angled"
    static let flat = "2d"
    static func isIso(_ raw: String) -> Bool { raw != flat }
}

/// Toggle button (next to the sound button on Mac, on the roof / floor bar on the phone).
struct ViewStyleToggle: View {
    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso
    var body: some View {
        Button {
            viewStyle = ViewStyle.isIso(viewStyle) ? ViewStyle.flat : ViewStyle.iso
        } label: {
            Text(ViewStyle.isIso(viewStyle) ? "ANGLE" : "FLAT")
                .font(PixelTheme.mono(10, weight: .heavy))
                .foregroundStyle(PixelTheme.textPrimary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(ViewStyle.isIso(viewStyle) ? PixelTheme.gold : PixelTheme.surface)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View style: \(ViewStyle.isIso(viewStyle) ? "angled" : "flat")")
    }
}

// MARK: - Reusable angled scenery for non-canvas screens

/// Thick card look for SwiftUI list rows (lobby / HR / transcript): a darker slab edge under the card.
struct IsoSlabBackground: View {
    var color: Color = PixelTheme.surface
    var depth: CGFloat = 5
    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(PixelTheme.border).offset(x: 0, y: depth)
            Rectangle().fill(color).overlay(Rectangle().fill(.black.opacity(0.18)).frame(height: depth).frame(maxHeight: .infinity, alignment: .bottom))
            Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2)
        }
    }
}

// MARK: - SwiftUI helpers for stacked blocks / angled rooms

/// Angled room background: tall back wall strip on top, floor below with horizontal planks, thin slanted side walls.
/// Drop-in replacement for the flat wall colour at the bottom of a room cell's ZStack.
struct IsoRoomBackdrop: View {
    var wall: Color
    var floor: Color = PixelTheme.wood
    var floorDark: Color = PixelTheme.woodDark

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let ink = PixelTheme.border
            let wallH = h * 0.42
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(wall))
            // floor
            let floorRect = CGRect(x: 0, y: wallH, width: w, height: h - wallH)
            ctx.fill(Path(floorRect), with: .color(floor))
            var k: CGFloat = 1
            let rows: CGFloat = 4
            while k < rows {
                let yy = wallH + (h - wallH) * (k / rows) * (k / rows * 0.5 + 0.5)
                ctx.fill(Path(CGRect(x: 0, y: yy, width: w, height: 1)), with: .color(floorDark.opacity(0.5)))
                k += 1
            }
            // back wall (slightly lighter than the side strips) with a skirting line
            ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: wallH)), with: .color(wall))
            ctx.fill(Path(CGRect(x: 0, y: wallH - 3, width: w, height: 3)), with: .color(floorDark.opacity(0.7)))
            // thin slanted side wall strips
            let side = min(10, w * 0.07)
            var lp = Path(); lp.move(to: CGPoint(x: 0, y: 0)); lp.addLine(to: CGPoint(x: side, y: wallH)); lp.addLine(to: CGPoint(x: side, y: h)); lp.addLine(to: CGPoint(x: 0, y: h)); lp.closeSubpath()
            var rp = Path(); rp.move(to: CGPoint(x: w, y: 0)); rp.addLine(to: CGPoint(x: w - side, y: wallH)); rp.addLine(to: CGPoint(x: w - side, y: h)); rp.addLine(to: CGPoint(x: w, y: h)); rp.closeSubpath()
            ctx.fill(lp, with: .color(wall)); ctx.fill(lp, with: .color(.black.opacity(Iso.sideRightShade)))
            ctx.fill(rp, with: .color(wall)); ctx.fill(rp, with: .color(.black.opacity(Iso.sideRightShade)))
            ctx.stroke(Path(CGRect(x: 0, y: wallH, width: w, height: 1.5)), with: .color(ink.opacity(0.7)), lineWidth: 1.5)
        }
        .allowsHitTesting(false)
    }
}

/// Wall colour that becomes an angled room when viewStyle is angled.
struct IsoOrFlatFill: View {
    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso
    var color: Color
    var body: some View {
        if ViewStyle.isIso(viewStyle) { IsoRoomBackdrop(wall: color) } else { color }
    }
}

struct IsoBlockModifier: ViewModifier {
    var depth: CGFloat
    var base: Color
    func body(content: Content) -> some View {
        content
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
            .background(base)
            .padding(.bottom, depth * 0.5)
            .background(alignment: .bottom) {
                // front face of the block: a darker lip under it
                Rectangle()
                    .fill(base)
                    .overlay(Rectangle().fill(.black.opacity(Iso.sideRightShade)))
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    .frame(height: depth * 0.5 + 2)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    /// angled: give this view a visible front lip. flat: unchanged.
    @ViewBuilder func isoBlock(_ on: Bool, depth: CGFloat = 12, base: Color = PixelTheme.bg) -> some View {
        if on { modifier(IsoBlockModifier(depth: depth, base: base)) } else { self }
    }
}

// MARK: - Card (drop-in for PixelCard) and small angled stage

/// Same init as PixelCard. flat: PixelCard. angled: the card is a slab with a visible front edge underneath.
struct IsoCard<Content: View>: View {
    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso
    let borderColor: Color
    let backgroundColor: Color
    let padding: CGFloat
    let enableHover: Bool
    let content: () -> Content

    init(borderColor: Color = PixelTheme.border,
         backgroundColor: Color = PixelTheme.surface,
         padding: CGFloat = 12,
         enableHover: Bool = false,
         @ViewBuilder content: @escaping () -> Content) {
        self.borderColor = borderColor
        self.backgroundColor = backgroundColor
        self.padding = padding
        self.enableHover = enableHover
        self.content = content
    }

    var body: some View {
        if ViewStyle.isIso(viewStyle) {
            let d: CGFloat = 5
            content()
                .padding(padding)
                .background(backgroundColor)
                .overlay(Rectangle().strokeBorder(borderColor, lineWidth: 2))
                .background(alignment: .bottom) {
                    Rectangle()
                        .fill(backgroundColor)
                        .overlay(Rectangle().fill(.black.opacity(Iso.sideRightShade)))
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .padding(.bottom, -d)
                        .allowsHitTesting(false)
                }
                .padding(.bottom, d)
        } else {
            PixelCard(borderColor: borderColor, backgroundColor: backgroundColor, padding: padding, enableHover: enableHover, content: content)
        }
    }
}

extension Iso {
    /// Angled room shell: front slab edge, tall back wall strip, thin slanted side walls, plank floor. Draw props after this.
    func drawShell(_ ctx: inout GraphicsContext, floor r: CGRect, wallHeight: CGFloat, wall: Color, floorColor: Color,
                   floorLine: Color = PixelTheme.woodDark, slab: Color = PixelTheme.woodDark, plank: CGFloat = 14) {
        let ink = PixelTheme.border
        var flat = ctx
        flat.concatenate(floorAffine)
        flat.fill(Path(r), with: .color(floorColor))
        var y = r.minY + plank
        while y < r.maxY {
            flat.fill(Path(CGRect(x: r.minX, y: y, width: r.width, height: 1.2)), with: .color(floorLine.opacity(0.55)))
            y += plank
        }
        drawWalls(&ctx, floor: r, wallHeight: wallHeight, wall: wall)
        // front slab edge
        let f0 = project(r.minX, r.maxY), f1 = project(r.maxX, r.maxY)
        let lip = polygon([f0, f1, CGPoint(x: f1.x, y: f1.y + 6), CGPoint(x: f0.x, y: f0.y + 6)])
        ctx.fill(lip, with: .color(slab))
        ctx.stroke(lip, with: .color(ink), lineWidth: 2)
        ctx.stroke(floorPath(r), with: .color(ink), lineWidth: 2)
    }

    /// Back wall strip + thin slanted side wall strips around a floor rect.
    func drawWalls(_ ctx: inout GraphicsContext, floor r: CGRect, wallHeight: CGFloat, wall: Color, side: CGFloat = 8) {
        let ink = PixelTheme.border
        let bl = project(r.minX, r.minY), br = project(r.maxX, r.minY)
        let blTop = project(r.minX, r.minY, wallHeight), brTop = project(r.maxX, r.minY, wallHeight)
        let fl = project(r.minX, r.maxY), fr = project(r.maxX, r.maxY)
        // side strips: inner edge runs up the back corner, outer edge slants out towards the camera
        let leftStrip = polygon([blTop, bl, fl, CGPoint(x: fl.x - side, y: fl.y), CGPoint(x: blTop.x - side, y: blTop.y + 6)])
        let rightStrip = polygon([brTop, br, fr, CGPoint(x: fr.x + side, y: fr.y), CGPoint(x: brTop.x + side, y: brTop.y + 6)])
        for s in [leftStrip, rightStrip] {
            ctx.fill(s, with: .color(wall))
            ctx.fill(s, with: .color(.black.opacity(Iso.sideRightShade)))
            ctx.stroke(s, with: .color(ink), lineWidth: 2)
        }
        let back = polygon([blTop, brTop, br, bl])
        ctx.fill(back, with: .color(wall))
        ctx.fill(Path(CGRect(x: bl.x, y: bl.y - 4, width: br.x - bl.x, height: 4)), with: .color(PixelTheme.woodDark.opacity(0.55)))
        ctx.stroke(back, with: .color(ink), lineWidth: 2)
    }
}

/// Small angled diorama. `draw` paints props (painter order is yours), `overlay` places SwiftUI views (sprites) with iso.project.
struct IsoStage<Overlay: View>: View {
    @AppStorage(ViewStyle.key) private var viewStyle: String = ViewStyle.iso
    var floor: CGSize = CGSize(width: 140, height: 100)
    var wallHeight: CGFloat = 44
    var wall: Color = PixelTheme.bg
    var floorColor: Color = PixelTheme.wood
    var height: CGFloat = 150
    var animated: Bool = false
    var draw: (inout GraphicsContext, Iso, TimeInterval) -> Void
    @ViewBuilder var overlay: (Iso) -> Overlay

    var body: some View {
        if ViewStyle.isIso(viewStyle) {
            GeometryReader { geo in
                let r = CGRect(origin: .zero, size: floor)
                let iso = Iso.fit(floor: r, in: geo.size, wallHeight: wallHeight, margin: 10)
                ZStack(alignment: .topLeading) {
                    if animated {
                        LiveTimeline(by: 0.3) { tl in
                            canvas(iso: iso, r: r, t: tl.date.timeIntervalSinceReferenceDate)
                        }
                    } else {
                        canvas(iso: iso, r: r, t: 0)
                    }
                    overlay(iso)
                }
            }
            .frame(height: height)
            .background(PixelTheme.worldSky.opacity(0.35))
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
            .clipped()
        }
    }

    private func canvas(iso: Iso, r: CGRect, t: TimeInterval) -> some View {
        Canvas { ctx, _ in
            iso.drawShell(&ctx, floor: r, wallHeight: wallHeight, wall: wall, floorColor: floorColor)
            draw(&ctx, iso, t)
        }
        .allowsHitTesting(false)
    }
}


/// Drop-in for `TimelineView(.periodic(from: .now, by: x))` that is cheaper on the phone:
/// never faster than 5 fps, 3x slower in Low Power Mode, and stopped when the app is not active.
struct LiveTimeline<Content: View>: View {
    let interval: TimeInterval
    let content: (LiveTick) -> Content
    @Environment(\.scenePhase) private var scenePhase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    init(by interval: TimeInterval, @ViewBuilder content: @escaping (LiveTick) -> Content) {
        self.interval = interval
        self.content = content
    }

    var body: some View {
        Group {
            if scenePhase != .active {
                content(LiveTick(date: Date()))
            } else {
                TimelineView(.periodic(from: .now, by: max(0.2, interval) * (lowPower ? 3 : 1))) { ctx in
                    content(LiveTick(date: ctx.date))
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}

struct LiveTick { let date: Date }
