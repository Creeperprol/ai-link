import SwiftUI
import AILinkMacCore

enum DecorPropKind {
    case serverRack
    case whiteboard
    case stickyNotes
    case easel
    case swatches
    case lamp
    case plant
    case tallPlant
    case smallPlant
    case bugBoard
    case checklist
    case cableReel
    case monitorWall
    case toolbox
    case bookshelf
    case globe
    case stackedPapers
    case vending
    case waterCooler
    case coffeeMachine
    case filingCabinet
    case sofa
    case coffeeTable
    case poster
    case companyLogo
    case clock
    case framedPic
}

struct DecorProp {
    let kind: DecorPropKind
    let rect: CGRect
    let solid: Bool
}

struct DecorScene {
    let rugs: [CGRect]
    let loungeRugs: [CGRect]
    let props: [DecorProp]
    let solidRects: [CGRect]
}

enum OfficeDecor {
    static func buildScene(
        floorPlan: WalkFloorPlan,
        deskCenters: [CGPoint],
        size: CGSize,
        hasPrevRoom: Bool,
        hasNextRoom: Bool
    ) -> DecorScene {
        guard size.width > 80, size.height > 100 else {
            return DecorScene(rugs: [], loungeRugs: [], props: [], solidRects: [])
        }

        let corr = floorPlan.corridorRect
        var forbidden: [CGRect] = deskCenters.map {
            CGRect(x: $0.x - 30, y: $0.y - 24, width: 60, height: 66)
        }
        for z in floorPlan.zones {
            let doorClearY = z.doorEdge == .bottom ? z.rect.maxY - 38 : z.rect.minY
            forbidden.append(CGRect(x: z.doorMidX - 24, y: doorClearY, width: 48, height: 42))
        }
        if hasPrevRoom {
            forbidden.append(CGRect(x: 0, y: corr.minY - 4, width: 46, height: corr.height + 8))
        }
        if hasNextRoom {
            forbidden.append(CGRect(x: size.width - 46, y: corr.minY - 4, width: 46, height: corr.height + 8))
        }

        var props: [DecorProp] = []
        var solids: [CGRect] = []

        func canPlace(_ r: CGRect, inside container: CGRect? = nil) -> Bool {
            if r.width <= 0 || r.height <= 0 { return false }
            if let container, !container.contains(r) { return false }
            if forbidden.contains(where: { $0.intersects(r) }) { return false }
            if solids.contains(where: { $0.intersects(r) }) { return false }
            return true
        }

        @discardableResult
        func addProp(_ kind: DecorPropKind, _ rect: CGRect, solid: Bool, container: CGRect? = nil) -> Bool {
            if solid {
                guard canPlace(rect, inside: container) else { return false }
                solids.append(rect)
            } else if let container, !container.contains(rect) {
                return false
            }
            props.append(DecorProp(kind: kind, rect: rect, solid: solid))
            return true
        }

        // Back-wall clock, company logo, framed pictures, and wall posters (outside window span)
        let winSpan = CGRect(x: size.width * 0.5 - 82, y: 4, width: 164, height: 42)
        let logoRect = CGRect(x: size.width * 0.5 - 9, y: 8, width: 18, height: 14)
        addProp(.companyLogo, logoRect, solid: false)
        let clockRect = CGRect(x: size.width * 0.5 - 8, y: 26, width: 16, height: 16)
        addProp(.clock, clockRect, solid: false)

        let picL = CGRect(x: 58, y: 14, width: 20, height: 16)
        if !picL.intersects(winSpan) { addProp(.framedPic, picL, solid: false) }
        let posterL = CGRect(x: 86, y: 12, width: 18, height: 20)
        if !posterL.intersects(winSpan) { addProp(.poster, posterL, solid: false) }

        let picR = CGRect(x: size.width - 84, y: 14, width: 20, height: 16)
        if !picR.intersects(winSpan) { addProp(.framedPic, picR, solid: false) }
        let posterR = CGRect(x: size.width - 112, y: 12, width: 18, height: 20)
        if !posterR.intersects(winSpan) { addProp(.poster, posterR, solid: false) }

        // Hallway runner rug (non-solid)
        var rugs: [CGRect] = []
        var loungeRugs: [CGRect] = []
        if corr.width > 90 && corr.height > 18 {
            rugs.append(CGRect(x: corr.minX + 26, y: corr.midY - 7, width: max(20, corr.width - 52), height: 14))
        }

        // Hallway end props: vending + coffee station (left) and water cooler (right), away from room-switch doors
        let vendX: CGFloat = hasPrevRoom ? 48 : 14
        let vendRect = CGRect(x: vendX, y: corr.minY + 3, width: 16, height: 22)
        addProp(.vending, vendRect, solid: true)

        let coffeeHallRect = CGRect(x: vendX + 20, y: corr.minY + 4, width: 15, height: 20)
        addProp(.coffeeMachine, coffeeHallRect, solid: true)

        let coolX: CGFloat = hasNextRoom ? (size.width - 62) : (size.width - 28)
        let coolRect = CGRect(x: coolX, y: corr.minY + 4, width: 14, height: 20)
        addProp(.waterCooler, coolRect, solid: true)

        // Potted plants flanking doorways inside rooms (varied sizes)
        for (idx, z) in floorPlan.zones.enumerated() {
            let inside = z.interiorRect
            let plantY = z.doorEdge == .bottom ? (z.rect.maxY - 19) : (z.rect.minY + 13)
            let pLeft = CGRect(x: z.doorMinX - 16, y: plantY, width: 11, height: 13)
            addProp(idx % 2 == 0 ? .smallPlant : .plant, pLeft, solid: true, container: inside)
            let pRight = CGRect(x: z.doorMaxX + 5, y: plantY - 2, width: 13, height: 16)
            addProp(.plant, pRight, solid: true, container: inside)
        }

        // Per-department themed sets + lower-room lounge & furniture
        for z in floorPlan.zones {
            let inside = z.interiorRect
            let topWallY = z.rect.minY + 12
            let dept = WalkDepartmentLayout.normalized(z.department)

            // Wall art / boards along top wall
            let midWallX = z.rect.midX - 12
            switch dept {
            case "ENG":
                addProp(.whiteboard, CGRect(x: inside.minX + 6, y: topWallY, width: 26, height: 14), solid: false, container: inside)
                addProp(.stickyNotes, CGRect(x: inside.maxX - 24, y: topWallY + 2, width: 18, height: 10), solid: false, container: inside)
                addProp(.poster, CGRect(x: midWallX, y: topWallY, width: 16, height: 14), solid: false, container: inside)
            case "DESIGN":
                addProp(.swatches, CGRect(x: inside.minX + 8, y: topWallY, width: 24, height: 10), solid: false, container: inside)
                addProp(.poster, CGRect(x: inside.maxX - 24, y: topWallY, width: 16, height: 15), solid: false, container: inside)
                addProp(.framedPic, CGRect(x: midWallX, y: topWallY + 1, width: 18, height: 13), solid: false, container: inside)
            case "QA":
                addProp(.bugBoard, CGRect(x: inside.minX + 6, y: topWallY, width: 24, height: 14), solid: false, container: inside)
                addProp(.checklist, CGRect(x: inside.maxX - 20, y: topWallY, width: 14, height: 15), solid: false, container: inside)
            case "OPS":
                addProp(.monitorWall, CGRect(x: inside.minX + 6, y: topWallY, width: 26, height: 12), solid: false, container: inside)
                addProp(.whiteboard, CGRect(x: inside.maxX - 28, y: topWallY, width: 22, height: 13), solid: false, container: inside)
            case "RESEARCH":
                addProp(.poster, CGRect(x: inside.maxX - 24, y: topWallY, width: 16, height: 14), solid: false, container: inside)
                addProp(.whiteboard, CGRect(x: midWallX, y: topWallY, width: 22, height: 13), solid: false, container: inside)
            default:
                addProp(.poster, CGRect(x: inside.minX + 8, y: topWallY, width: 16, height: 14), solid: false, container: inside)
            }

            // Side / upper-corner furniture
            addProp(.tallPlant, CGRect(x: inside.minX + 6, y: topWallY + 18, width: 14, height: 22), solid: true, container: inside)
            addProp(.lamp, CGRect(x: inside.maxX - 18, y: topWallY + 18, width: 12, height: 18), solid: true, container: inside)

            // Department signature props in lower/mid corners
            let cornerBL = CGRect(x: inside.minX + 6, y: inside.maxY - 24, width: 16, height: 18)
            let cornerBR = CGRect(x: inside.maxX - 22, y: inside.maxY - 24, width: 16, height: 18)
            switch dept {
            case "ENG":
                addProp(.serverRack, cornerBR, solid: true, container: inside)
                addProp(.bookshelf, CGRect(x: inside.maxX - 48, y: inside.maxY - 24, width: 22, height: 18), solid: true, container: inside)
                addProp(.filingCabinet, CGRect(x: inside.minX + 6, y: inside.midY + 6, width: 15, height: 18), solid: true, container: inside)
            case "DESIGN":
                addProp(.easel, cornerBL, solid: true, container: inside)
                addProp(.bookshelf, CGRect(x: inside.maxX - 28, y: inside.maxY - 24, width: 22, height: 18), solid: true, container: inside)
                addProp(.plant, CGRect(x: inside.maxX - 44, y: inside.maxY - 20, width: 13, height: 15), solid: true, container: inside)
            case "QA":
                addProp(.filingCabinet, cornerBL, solid: true, container: inside)
                addProp(.bookshelf, CGRect(x: inside.maxX - 28, y: inside.maxY - 24, width: 22, height: 18), solid: true, container: inside)
            case "OPS":
                addProp(.cableReel, cornerBL, solid: true, container: inside)
                addProp(.toolbox, CGRect(x: inside.maxX - 22, y: inside.maxY - 18, width: 16, height: 12), solid: true, container: inside)
                addProp(.serverRack, CGRect(x: inside.maxX - 42, y: inside.maxY - 24, width: 16, height: 18), solid: true, container: inside)
            case "RESEARCH":
                addProp(.bookshelf, CGRect(x: inside.minX + 6, y: topWallY + 2, width: 24, height: 18), solid: true, container: inside)
                addProp(.globe, CGRect(x: inside.maxX - 20, y: topWallY + 2, width: 14, height: 16), solid: true, container: inside)
                addProp(.stackedPapers, CGRect(x: inside.maxX - 20, y: inside.maxY - 18, width: 14, height: 12), solid: true, container: inside)
                addProp(.filingCabinet, cornerBL, solid: true, container: inside)
            default:
                addProp(.bookshelf, cornerBL, solid: true, container: inside)
            }

            // Fill the open lower area of roomy studios with a cozy lounge corner + coffee/water nook + second furniture row
            if inside.height >= 150 && inside.width >= 150 {
                let loungeY = max(inside.minY + 95, inside.maxY - 76)
                let loungeLeftX = inside.minX + 18
                let loungeRect = CGRect(x: loungeLeftX - 6, y: loungeY - 6, width: min(92, max(64, z.doorMinX - loungeLeftX - 10)), height: 52)

                let sofaRect = CGRect(x: loungeLeftX, y: loungeY, width: 38, height: 16)
                let tableRect = CGRect(x: loungeLeftX + 7, y: loungeY + 21, width: 24, height: 12)
                let sideLampRect = CGRect(x: loungeLeftX + 42, y: loungeY, width: 12, height: 18)
                let loungePlant = CGRect(x: loungeLeftX + 42, y: loungeY + 22, width: 12, height: 15)

                if canPlace(sofaRect, inside: inside) {
                    if loungeRect.width >= 58 && !forbidden.contains(where: { $0.intersects(loungeRect) }) {
                        loungeRugs.append(loungeRect)
                    }
                    addProp(.sofa, sofaRect, solid: true, container: inside)
                    addProp(.coffeeTable, tableRect, solid: true, container: inside)
                    addProp(.lamp, sideLampRect, solid: true, container: inside)
                    addProp(.smallPlant, loungePlant, solid: true, container: inside)
                }

                // Right-side break/office nook in the lower half (away from door center)
                let rightBaseX = max(z.doorMaxX + 16, inside.maxX - 96)
                if rightBaseX + 76 <= inside.maxX {
                    let coffeeRect = CGRect(x: rightBaseX, y: loungeY, width: 16, height: 20)
                    let coolerRect = CGRect(x: rightBaseX + 20, y: loungeY, width: 14, height: 20)
                    let cabinetRect = CGRect(x: rightBaseX + 38, y: loungeY, width: 15, height: 18)
                    let tallCornerPlant = CGRect(x: rightBaseX + 58, y: loungeY - 2, width: 14, height: 22)
                    let papersRect = CGRect(x: rightBaseX + 8, y: loungeY + 26, width: 14, height: 12)
                    let smallCornerPlant = CGRect(x: rightBaseX + 30, y: loungeY + 26, width: 11, height: 13)

                    addProp(.coffeeMachine, coffeeRect, solid: true, container: inside)
                    addProp(.waterCooler, coolerRect, solid: true, container: inside)
                    addProp(.filingCabinet, cabinetRect, solid: true, container: inside)
                    addProp(.tallPlant, tallCornerPlant, solid: true, container: inside)
                    addProp(.stackedPapers, papersRect, solid: true, container: inside)
                    addProp(.smallPlant, smallCornerPlant, solid: true, container: inside)
                }
            }
        }

        return DecorScene(rugs: rugs, loungeRugs: loungeRugs, props: props, solidRects: solids)
    }

    static func drawRugs(in ctx: inout GraphicsContext, scene: DecorScene) {
        for rug in scene.rugs {
            ctx.fill(Path(rug), with: .color(PixelTheme.roomMeeting.opacity(0.65)))
            ctx.stroke(Path(rug), with: .color(PixelTheme.border), lineWidth: 1.5)
            ctx.stroke(Path(rug.insetBy(dx: 3, dy: 3)), with: .color(PixelTheme.surface.opacity(0.75)), lineWidth: 1)
        }
        for rug in scene.loungeRugs {
            ctx.fill(Path(rug), with: .color(PixelTheme.roomHR.opacity(0.55)))
            ctx.stroke(Path(rug), with: .color(PixelTheme.border), lineWidth: 1.5)
            ctx.stroke(Path(rug.insetBy(dx: 3, dy: 3)), with: .color(PixelTheme.coral.opacity(0.65)), lineWidth: 1)
        }
    }

    static func drawProps(in ctx: inout GraphicsContext, scene: DecorScene, time: TimeInterval, reduceMotion: Bool) {
        for prop in scene.props {
            drawProp(prop, in: &ctx, time: time, reduceMotion: reduceMotion)
        }
    }

    private static func drawProp(_ prop: DecorProp, in ctx: inout GraphicsContext, time: TimeInterval, reduceMotion: Bool) {
        let r = prop.rect
        let ink = PixelTheme.border

        switch prop.kind {
        case .serverRack:
            ctx.fill(Path(r), with: .color(Color(hex: 0x3D3554)))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            for row in 0..<3 {
                let y = r.minY + 3 + CGFloat(row) * 5
                ctx.fill(Path(CGRect(x: r.minX + 3, y: y, width: r.width - 6, height: 3)), with: .color(ink))
                let blink = !reduceMotion && (Int(time * 4) + row) % 2 == 0
                let ledColor = row == 0 ? (blink ? PixelTheme.mint : PixelTheme.gold) : (blink ? PixelTheme.sky : PixelTheme.coral)
                ctx.fill(Path(CGRect(x: r.minX + 4, y: y + 0.5, width: 2.5, height: 2)), with: .color(ledColor))
            }

        case .whiteboard:
            ctx.fill(Path(r), with: .color(PixelTheme.surface))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: r.minX + 3, y: r.minY + 4, width: max(4, r.width * 0.42), height: 1.5)), with: .color(PixelTheme.sky))
            ctx.fill(Path(CGRect(x: r.minX + 3, y: r.minY + 7, width: max(5, r.width * 0.62), height: 1.5)), with: .color(PixelTheme.coral))
            ctx.fill(Path(CGRect(x: r.minX + 3, y: r.minY + 10, width: max(4, r.width * 0.35), height: 1.5)), with: .color(PixelTheme.mint))

        case .stickyNotes:
            let colors = [PixelTheme.gold, PixelTheme.roomRoof, PixelTheme.roomLobby]
            for i in 0..<3 {
                let note = CGRect(x: r.minX + CGFloat(i) * 5, y: r.minY + CGFloat(i % 2) * 3, width: 5, height: 5)
                ctx.fill(Path(note), with: .color(colors[i]))
                ctx.stroke(Path(note), with: .color(ink), lineWidth: 1)
            }

        case .easel:
            let board = CGRect(x: r.minX + 2, y: r.minY, width: 12, height: 11)
            ctx.fill(Path(CGRect(x: r.minX + 3, y: r.maxY - 7, width: 2, height: 7)), with: .color(PixelTheme.woodDark))
            ctx.fill(Path(CGRect(x: r.maxX - 5, y: r.maxY - 7, width: 2, height: 7)), with: .color(PixelTheme.woodDark))
            ctx.fill(Path(board), with: .color(PixelTheme.surface))
            ctx.stroke(Path(board), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: board.minX + 2, y: board.minY + 2, width: 5, height: 4)), with: .color(PixelTheme.coral))
            ctx.fill(Path(CGRect(x: board.minX + 6, y: board.minY + 5, width: 4, height: 4)), with: .color(PixelTheme.gold))

        case .swatches:
            let tones = [PixelTheme.coral, PixelTheme.gold, PixelTheme.mint, PixelTheme.sky]
            for (i, c) in tones.enumerated() {
                let sw = CGRect(x: r.minX + CGFloat(i) * 6, y: r.minY + 1, width: 5, height: 8)
                ctx.fill(Path(sw), with: .color(c))
                ctx.stroke(Path(sw), with: .color(ink), lineWidth: 1)
            }

        case .lamp:
            let glow = r.insetBy(dx: -3, dy: -2)
            ctx.fill(Path(CGRect(x: glow.minX, y: glow.minY, width: glow.width, height: 10)), with: .color(PixelTheme.gold.opacity(0.22)))
            let shade = CGRect(x: r.minX + 1, y: r.minY, width: r.width - 2, height: 6)
            ctx.fill(Path(CGRect(x: r.midX - 1, y: r.minY + 6, width: 2, height: r.height - 8)), with: .color(ink))
            ctx.fill(Path(CGRect(x: r.minX + 2, y: r.maxY - 3, width: r.width - 4, height: 3)), with: .color(PixelTheme.woodDark))
            ctx.fill(Path(shade), with: .color(PixelTheme.gold))
            ctx.stroke(Path(shade), with: .color(ink), lineWidth: 1.5)

        case .plant:
            let pot = CGRect(x: r.minX + 2, y: r.maxY - 6, width: r.width - 4, height: 6)
            let leaf = CGRect(x: r.minX, y: r.minY + 2, width: r.width, height: max(5, r.height - 7))
            ctx.fill(Path(pot), with: .color(PixelTheme.coral))
            ctx.stroke(Path(pot), with: .color(ink), lineWidth: 1.2)
            ctx.fill(Path(leaf), with: .color(PixelTheme.plant))
            ctx.stroke(Path(leaf), with: .color(ink), lineWidth: 1.2)

        case .tallPlant:
            let pot = CGRect(x: r.minX + 2, y: r.maxY - 7, width: r.width - 4, height: 7)
            ctx.fill(Path(pot), with: .color(PixelTheme.woodDark))
            ctx.stroke(Path(pot), with: .color(ink), lineWidth: 1.3)
            ctx.fill(Path(CGRect(x: r.midX - 1, y: r.minY + 6, width: 2, height: r.height - 12)), with: .color(ink))
            let lowLeaf = CGRect(x: r.minX, y: r.minY + 6, width: r.width, height: 7)
            let topLeaf = CGRect(x: r.minX + 2, y: r.minY, width: r.width - 4, height: 7)
            ctx.fill(Path(lowLeaf), with: .color(PixelTheme.plant))
            ctx.stroke(Path(lowLeaf), with: .color(ink), lineWidth: 1.2)
            ctx.fill(Path(topLeaf), with: .color(PixelTheme.mint))
            ctx.stroke(Path(topLeaf), with: .color(ink), lineWidth: 1.2)

        case .smallPlant:
            let pot = CGRect(x: r.minX + 2, y: r.maxY - 5, width: r.width - 4, height: 5)
            let leaf = CGRect(x: r.minX + 1, y: r.minY + 2, width: r.width - 2, height: max(4, r.height - 6))
            ctx.fill(Path(pot), with: .color(PixelTheme.gold))
            ctx.stroke(Path(pot), with: .color(ink), lineWidth: 1.1)
            ctx.fill(Path(leaf), with: .color(PixelTheme.plant))
            ctx.stroke(Path(leaf), with: .color(ink), lineWidth: 1.1)

        case .bugBoard:
            ctx.fill(Path(r), with: .color(PixelTheme.wood))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            for (i, c) in [PixelTheme.crimson, PixelTheme.gold, PixelTheme.crimson].enumerated() {
                let pin = CGRect(x: r.minX + 4 + CGFloat(i) * 6, y: r.minY + 4 + CGFloat(i % 2) * 4, width: 4, height: 4)
                ctx.fill(Path(pin), with: .color(c))
                ctx.stroke(Path(pin), with: .color(ink), lineWidth: 1)
            }

        case .checklist:
            ctx.fill(Path(r), with: .color(PixelTheme.surface))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            for row in 0..<3 {
                let y = r.minY + 3 + CGFloat(row) * 4
                ctx.fill(Path(CGRect(x: r.minX + 2.5, y: y, width: 2.5, height: 2.5)), with: .color(PixelTheme.mint))
                ctx.fill(Path(CGRect(x: r.minX + 6.5, y: y + 0.5, width: 5, height: 1.5)), with: .color(ink))
            }

        case .cableReel:
            ctx.fill(Path(r), with: .color(PixelTheme.woodDark))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(r.insetBy(dx: 3, dy: 4)), with: .color(PixelTheme.sky))
            ctx.stroke(Path(r.insetBy(dx: 3, dy: 4)), with: .color(ink), lineWidth: 1)

        case .monitorWall:
            for i in 0..<2 {
                let m = CGRect(x: r.minX + CGFloat(i) * 13, y: r.minY + 1, width: 11, height: 9)
                ctx.fill(Path(m), with: .color(PixelTheme.surface))
                ctx.stroke(Path(m), with: .color(ink), lineWidth: 1.5)
                let ok = reduceMotion || (Int(time * 2) + i) % 3 != 0
                ctx.fill(Path(m.insetBy(dx: 2, dy: 2)), with: .color(ok ? PixelTheme.mint : PixelTheme.gold))
            }

        case .toolbox:
            ctx.fill(Path(CGRect(x: r.minX + 4, y: r.minY, width: r.width - 8, height: 3)), with: .color(ink))
            let box = CGRect(x: r.minX, y: r.minY + 3, width: r.width, height: r.height - 3)
            ctx.fill(Path(box), with: .color(PixelTheme.crimson))
            ctx.stroke(Path(box), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: box.midX - 2, y: box.minY + 3, width: 4, height: 2)), with: .color(PixelTheme.gold))

        case .bookshelf:
            ctx.fill(Path(r), with: .color(PixelTheme.woodDark))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: r.minX + 2, y: r.midY, width: r.width - 4, height: 2)), with: .color(PixelTheme.wood))
            let colors = [PixelTheme.coral, PixelTheme.mint, PixelTheme.sky, PixelTheme.gold]
            for i in 0..<4 {
                ctx.fill(Path(CGRect(x: r.minX + 3 + CGFloat(i) * 4.5, y: r.minY + 3, width: 3.5, height: 5)), with: .color(colors[i]))
                ctx.fill(Path(CGRect(x: r.minX + 3 + CGFloat(i) * 4.5, y: r.midY + 3, width: 3.5, height: 5)), with: .color(colors[(i + 1) % 4]))
            }

        case .globe:
            let ball = CGRect(x: r.minX + 2, y: r.minY, width: 10, height: 10)
            ctx.fill(Path(ball), with: .color(PixelTheme.worldSky))
            ctx.fill(Path(CGRect(x: ball.minX + 3, y: ball.minY + 3, width: 4, height: 4)), with: .color(PixelTheme.plant))
            ctx.stroke(Path(ball), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: r.midX - 1.5, y: ball.maxY, width: 3, height: 4)), with: .color(PixelTheme.woodDark))
            ctx.fill(Path(CGRect(x: r.minX + 3, y: r.maxY - 2, width: 8, height: 2)), with: .color(ink))

        case .stackedPapers:
            let bottom = CGRect(x: r.minX, y: r.maxY - 6, width: r.width, height: 6)
            let top = CGRect(x: r.minX + 2, y: r.minY + 1, width: r.width - 3, height: 6)
            ctx.fill(Path(bottom), with: .color(PixelTheme.surfaceHover))
            ctx.stroke(Path(bottom), with: .color(ink), lineWidth: 1.2)
            ctx.fill(Path(top), with: .color(PixelTheme.surface))
            ctx.stroke(Path(top), with: .color(ink), lineWidth: 1.2)

        case .vending:
            ctx.fill(Path(r), with: .color(PixelTheme.sky))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: r.minX + 3, y: r.minY + 3, width: r.width - 6, height: 9)), with: .color(PixelTheme.glass))
            ctx.fill(Path(CGRect(x: r.minX + 3, y: r.maxY - 6, width: r.width - 6, height: 3)), with: .color(ink))

        case .waterCooler:
            let jug = CGRect(x: r.minX + 2, y: r.minY, width: r.width - 4, height: 8)
            let body = CGRect(x: r.minX, y: r.minY + 8, width: r.width, height: r.height - 8)
            ctx.fill(Path(jug), with: .color(PixelTheme.worldSky))
            ctx.stroke(Path(jug), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(body), with: .color(PixelTheme.surface))
            ctx.stroke(Path(body), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: body.minX + 3, y: body.minY + 3, width: 3, height: 3)), with: .color(PixelTheme.sky))
            ctx.fill(Path(CGRect(x: body.maxX - 6, y: body.minY + 3, width: 3, height: 3)), with: .color(PixelTheme.coral))

        case .coffeeMachine:
            let stand = CGRect(x: r.minX, y: r.maxY - 8, width: r.width, height: 8)
            let brewer = CGRect(x: r.minX + 2, y: r.minY + 2, width: r.width - 4, height: r.height - 10)
            ctx.fill(Path(stand), with: .color(PixelTheme.woodDark))
            ctx.stroke(Path(stand), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(brewer), with: .color(PixelTheme.coral))
            ctx.stroke(Path(brewer), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: brewer.minX + 3, y: brewer.maxY - 5, width: brewer.width - 6, height: 4)), with: .color(PixelTheme.surface))
            ctx.fill(Path(CGRect(x: brewer.minX + 2, y: brewer.minY + 2, width: 3, height: 2)), with: .color(PixelTheme.mint))
            if !reduceMotion && Int(time * 3) % 2 == 0 {
                ctx.fill(Path(CGRect(x: r.midX - 1, y: r.minY - 1, width: 2, height: 2)), with: .color(PixelTheme.surface.opacity(0.85)))
            }

        case .filingCabinet:
            ctx.fill(Path(r), with: .color(PixelTheme.street))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            for row in 0..<3 {
                let dy = r.minY + 2 + CGFloat(row) * 5
                ctx.fill(Path(CGRect(x: r.minX + 2, y: dy, width: r.width - 4, height: 4)), with: .color(PixelTheme.surfaceHover))
                ctx.stroke(Path(CGRect(x: r.minX + 2, y: dy, width: r.width - 4, height: 4)), with: .color(ink), lineWidth: 1)
                ctx.fill(Path(CGRect(x: r.midX - 2, y: dy + 1.5, width: 4, height: 1)), with: .color(ink))
            }

        case .sofa:
            let back = CGRect(x: r.minX, y: r.minY, width: r.width, height: 6)
            let seat = CGRect(x: r.minX + 2, y: r.minY + 5, width: r.width - 4, height: r.height - 5)
            let armL = CGRect(x: r.minX, y: r.minY + 4, width: 4, height: r.height - 4)
            let armR = CGRect(x: r.maxX - 4, y: r.minY + 4, width: 4, height: r.height - 4)
            ctx.fill(Path(seat), with: .color(PixelTheme.sky))
            ctx.stroke(Path(seat), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(back), with: .color(PixelTheme.lavender))
            ctx.stroke(Path(back), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(armL), with: .color(PixelTheme.lavender))
            ctx.stroke(Path(armL), with: .color(ink), lineWidth: 1.2)
            ctx.fill(Path(armR), with: .color(PixelTheme.lavender))
            ctx.stroke(Path(armR), with: .color(ink), lineWidth: 1.2)
            ctx.fill(Path(CGRect(x: r.midX - 0.5, y: seat.minY + 1, width: 1, height: seat.height - 2)), with: .color(ink.opacity(0.4)))

        case .coffeeTable:
            ctx.fill(Path(r), with: .color(PixelTheme.wood))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: r.minX + 4, y: r.minY + 3, width: 4, height: 4)), with: .color(PixelTheme.surface))
            ctx.stroke(Path(CGRect(x: r.minX + 4, y: r.minY + 3, width: 4, height: 4)), with: .color(ink), lineWidth: 1)
            ctx.fill(Path(CGRect(x: r.maxX - 10, y: r.minY + 3, width: 6, height: 5)), with: .color(PixelTheme.gold))
            ctx.stroke(Path(CGRect(x: r.maxX - 10, y: r.minY + 3, width: 6, height: 5)), with: .color(ink), lineWidth: 1)

        case .poster:
            ctx.fill(Path(r), with: .color(PixelTheme.surface))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: r.minX + 2, y: r.minY + 2, width: r.width - 4, height: 5)), with: .color(PixelTheme.coral))
            ctx.fill(Path(CGRect(x: r.minX + 3, y: r.minY + 9, width: r.width - 6, height: 2)), with: .color(ink))
            ctx.fill(Path(CGRect(x: r.minX + 3, y: r.minY + 12, width: max(3, r.width - 8), height: 2)), with: .color(PixelTheme.sky))

        case .companyLogo:
            ctx.fill(Path(r), with: .color(PixelTheme.gold))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: r.minX + 3, y: r.minY + 3, width: r.width - 6, height: r.height - 6)), with: .color(PixelTheme.surface))
            ctx.draw(
                Text("AI")
                    .font(PixelTheme.mono(7, weight: .heavy))
                    .foregroundColor(PixelTheme.textPrimary),
                at: CGPoint(x: r.midX, y: r.midY),
                anchor: .center
            )

        case .clock:
            ctx.fill(Path(r), with: .color(PixelTheme.surface))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            let tick = reduceMotion ? 0 : (Int(time) % 4)
            let handRect: CGRect
            switch tick {
            case 1: handRect = CGRect(x: r.midX - 0.5, y: r.midY - 1, width: 5, height: 1.5)
            case 2: handRect = CGRect(x: r.midX - 1, y: r.midY - 0.5, width: 1.5, height: 5)
            case 3: handRect = CGRect(x: r.midX - 4.5, y: r.midY - 1, width: 5, height: 1.5)
            default: handRect = CGRect(x: r.midX - 1, y: r.midY - 4.5, width: 1.5, height: 5)
            }
            ctx.fill(Path(handRect), with: .color(ink))
            ctx.fill(Path(CGRect(x: r.midX - 1, y: r.midY - 1, width: 2, height: 2)), with: .color(PixelTheme.crimson))

        case .framedPic:
            ctx.fill(Path(r), with: .color(PixelTheme.woodDark))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(r.insetBy(dx: 3, dy: 3)), with: .color(PixelTheme.roomProject))
            ctx.fill(Path(CGRect(x: r.minX + 5, y: r.minY + 5, width: 4, height: 4)), with: .color(PixelTheme.gold))
        }
    }
}
