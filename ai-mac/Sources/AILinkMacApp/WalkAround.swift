import AppKit
import SwiftUI
import AILinkMacCore

// MARK: - Department Zone Layout (Walled Pixel Rooms + Shared Corridor)

enum WalkRoomDoorEdge {
    case bottom
    case top
}

struct WalkDepartmentZone: Identifiable {
    var id: String { department }
    let department: String
    let rect: CGRect
    let color: Color
    let doorEdge: WalkRoomDoorEdge
    let doorWidth: CGFloat

    var doorMinX: CGFloat { rect.midX - doorWidth * 0.5 }
    var doorMaxX: CGFloat { rect.midX + doorWidth * 0.5 }
    var doorMidX: CGFloat { rect.midX }

    var interiorRect: CGRect {
        CGRect(
            x: rect.minX + 3,
            y: rect.minY + 10,
            width: max(1, rect.width - 6),
            height: max(1, rect.height - 13)
        )
    }

    var doorInsidePoint: CGPoint {
        switch doorEdge {
        case .bottom: return CGPoint(x: doorMidX, y: rect.maxY - 16)
        case .top: return CGPoint(x: doorMidX, y: rect.minY + 24)
        }
    }

    var doorOutsidePoint: CGPoint {
        switch doorEdge {
        case .bottom: return CGPoint(x: doorMidX, y: rect.maxY + 14)
        case .top: return CGPoint(x: doorMidX, y: rect.minY - 14)
        }
    }

    var wallRects: [CGRect] {
        let t: CGFloat = 3
        let topStripH: CGFloat = 10
        var rects: [CGRect] = [
            CGRect(x: rect.minX, y: rect.minY, width: t, height: rect.height),
            CGRect(x: rect.maxX - t, y: rect.minY, width: t, height: rect.height)
        ]

        switch doorEdge {
        case .bottom:
            rects.append(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: topStripH))
            let leftW = max(0, doorMinX - rect.minX)
            let rightW = max(0, rect.maxX - doorMaxX)
            if leftW > 0 {
                rects.append(CGRect(x: rect.minX, y: rect.maxY - t, width: leftW, height: t))
            }
            if rightW > 0 {
                rects.append(CGRect(x: doorMaxX, y: rect.maxY - t, width: rightW, height: t))
            }
        case .top:
            let leftW = max(0, doorMinX - rect.minX)
            let rightW = max(0, rect.maxX - doorMaxX)
            if leftW > 0 {
                rects.append(CGRect(x: rect.minX, y: rect.minY, width: leftW, height: topStripH))
            }
            if rightW > 0 {
                rects.append(CGRect(x: doorMaxX, y: rect.minY, width: rightW, height: topStripH))
            }
            rects.append(CGRect(x: rect.minX, y: rect.maxY - t, width: rect.width, height: t))
        }
        return rects
    }
}

struct WalkFloorPlan {
    let zones: [WalkDepartmentZone]
    let corridorRect: CGRect
    let wallRects: [CGRect]
}

struct WalkWorkerPlacement {
    let worker: OfficeWorker
    let deskCenter: CGPoint
    let zone: WalkDepartmentZone
}

enum WalkDepartmentLayout {
    static func normalized(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return trimmed.isEmpty ? "ENG" : trimmed
    }

    static func zoneColor(for department: String) -> Color {
        let d = normalized(department)
        if d == "BOSS" {
            return PixelTheme.roomRoof
        }
        let colors = PixelTheme.projectRoomColors
        guard !colors.isEmpty else { return PixelTheme.roomProject }
        return colors[OfficeDepartments.colorIndex(d) % colors.count]
    }

    /// One zone per department that has workers in the room, plus ENG always (max 5).
    static func activeDepartments(for workers: [OfficeWorker]) -> [String] {
        let present = Set(workers.map { normalized($0.department) })
        var ordered: [String] = []
        for dept in OfficeDepartments.all {
            if dept == "ENG" || present.contains(dept) {
                ordered.append(dept)
            }
        }
        for worker in workers {
            let dept = normalized(worker.department)
            if !ordered.contains(dept), ordered.count < 5 {
                ordered.append(dept)
            }
        }
        return Array(ordered.prefix(5))
    }

    static func floorPlan(for workers: [OfficeWorker], departments: [String]? = nil, size: CGSize) -> WalkFloorPlan {
        let depts: [String]
        if let departments, !departments.isEmpty {
            var seen: [String] = []
            for raw in departments {
                let d = normalized(raw)
                if !seen.contains(d) {
                    seen.append(d)
                }
                if seen.count >= 5 { break }
            }
            depts = seen
        } else {
            depts = activeDepartments(for: workers)
        }
        let fallbackCorridor = CGRect(
            x: 12,
            y: max(120, size.height * 0.55),
            width: max(20, size.width - 24),
            height: 54
        )
        guard !depts.isEmpty, size.width > 40, size.height > 120 else {
            return WalkFloorPlan(zones: [], corridorRect: fallbackCorridor, wallRects: [])
        }

        let sideMargin: CGFloat = 12
        let topY: CGFloat = 54
        let bottomMargin: CGFloat = 6
        let availW = max(80, size.width - sideMargin * 2)
        let availH = max(120, size.height - topY - bottomMargin)
        let hGap: CGFloat = 4
        let hallwayH: CGFloat = 30

        var zones: [WalkDepartmentZone] = []
        let corridorRect: CGRect

        if depts.count <= 3 {
            let roomH = max(84, availH - hallwayH)
            corridorRect = CGRect(
                x: sideMargin,
                y: topY + roomH,
                width: availW,
                height: hallwayH
            )
            let cols = CGFloat(depts.count)
            let colW = max(56, (availW - hGap * (cols - 1)) / cols)
            for (cIdx, dept) in depts.enumerated() {
                let rx = sideMargin + CGFloat(cIdx) * (colW + hGap)
                let rect = CGRect(x: rx, y: topY, width: colW, height: roomH)
                let doorW = min(28, max(22, colW * 0.36))
                zones.append(WalkDepartmentZone(
                    department: dept,
                    rect: rect,
                    color: zoneColor(for: dept),
                    doorEdge: .bottom,
                    doorWidth: doorW
                ))
            }
        } else {
            let rowH = max(72, (availH - hallwayH) * 0.5)
            let corridorY = topY + rowH
            corridorRect = CGRect(
                x: sideMargin,
                y: corridorY,
                width: availW,
                height: hallwayH
            )

            let topCount = depts.count == 4 ? 2 : 3
            let topDepts = Array(depts.prefix(topCount))
            let botDepts = Array(depts.dropFirst(topCount))

            let topCols = CGFloat(topDepts.count)
            let topColW = max(56, (availW - hGap * (topCols - 1)) / topCols)
            for (cIdx, dept) in topDepts.enumerated() {
                let rx = sideMargin + CGFloat(cIdx) * (topColW + hGap)
                let rect = CGRect(x: rx, y: topY, width: topColW, height: rowH)
                let doorW = min(28, max(22, topColW * 0.36))
                zones.append(WalkDepartmentZone(
                    department: dept,
                    rect: rect,
                    color: zoneColor(for: dept),
                    doorEdge: .bottom,
                    doorWidth: doorW
                ))
            }

            let botCols = CGFloat(botDepts.count)
            let botColW = max(56, (availW - hGap * (botCols - 1)) / botCols)
            let botY = corridorY + hallwayH
            for (cIdx, dept) in botDepts.enumerated() {
                let rx = sideMargin + CGFloat(cIdx) * (botColW + hGap)
                let rect = CGRect(x: rx, y: botY, width: botColW, height: rowH)
                let doorW = min(28, max(22, botColW * 0.36))
                zones.append(WalkDepartmentZone(
                    department: dept,
                    rect: rect,
                    color: zoneColor(for: dept),
                    doorEdge: .top,
                    doorWidth: doorW
                ))
            }
        }

        let wallRects = zones.flatMap(\.wallRects)
        return WalkFloorPlan(zones: zones, corridorRect: corridorRect, wallRects: wallRects)
    }

    static func zones(for workers: [OfficeWorker], size: CGSize) -> [WalkDepartmentZone] {
        floorPlan(for: workers, size: size).zones
    }

    static func placeWorkers(_ workers: [OfficeWorker], in zones: [WalkDepartmentZone]) -> [WalkWorkerPlacement] {
        guard let fallbackZone = zones.first else { return [] }
        let zoneByDept = Dictionary(uniqueKeysWithValues: zones.map { ($0.department, $0) })

        var grouped: [String: [OfficeWorker]] = [:]
        for w in workers {
            let dept = normalized(w.department)
            let targetDept = zoneByDept[dept]?.department ?? fallbackZone.department
            grouped[targetDept, default: []].append(w)
        }

        var placements: [WalkWorkerPlacement] = []
        for zone in zones {
            let members = (grouped[zone.department] ?? []).sorted {
                if $0.deskIndex != $1.deskIndex { return $0.deskIndex < $1.deskIndex }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            guard !members.isEmpty else { continue }

            let innerPad: CGFloat = 8
            let usableW = max(48, zone.rect.width - innerPad * 2)
            let maxCols = max(1, min(members.count, Int(floor(usableW / 54))))
            let rowCount = Int(ceil(Double(members.count) / Double(maxCols)))

            let minDeskY: CGFloat = zone.doorEdge == .top
                ? (zone.rect.minY + 48)
                : (zone.rect.minY + 34)
            let maxDeskY: CGFloat = zone.doorEdge == .bottom
                ? max(minDeskY, zone.rect.maxY - 46)
                : max(minDeskY, zone.rect.maxY - 30)
            let preferredFirstY: CGFloat = zone.doorEdge == .top
                ? min(maxDeskY, zone.rect.minY + 56)
                : min(maxDeskY, zone.rect.minY + 44)
            let rowStep: CGFloat = rowCount > 1
                ? min(48, max(32, (maxDeskY - preferredFirstY) / CGFloat(rowCount - 1)))
                : 0

            for (idx, worker) in members.enumerated() {
                let row = idx / maxCols
                let col = idx % maxCols
                let itemsInRow = (row == rowCount - 1) ? (members.count - row * maxCols) : maxCols
                let spacing = usableW / CGFloat(max(1, itemsInRow))
                let cx = zone.rect.minX + innerPad + spacing * (CGFloat(col) + 0.5)
                let rawY = preferredFirstY + CGFloat(row) * rowStep
                let cy = min(max(minDeskY, rawY), maxDeskY)
                placements.append(WalkWorkerPlacement(worker: worker, deskCenter: CGPoint(x: cx, y: cy), zone: zone))
            }
        }
        return placements
    }
}

// MARK: - Walk Around Types

struct WalkDirection: OptionSet {
    let rawValue: Int
    static let up = WalkDirection(rawValue: 1 << 0)
    static let down = WalkDirection(rawValue: 1 << 1)
    static let left = WalkDirection(rawValue: 1 << 2)
    static let right = WalkDirection(rawValue: 1 << 3)
}

enum WalkFacing: String, Codable, Equatable {
    case down
    case up
    case left
    case right
}

enum WalkDoorSide: Equatable {
    case left
    case right
}

struct WalkSavedPoint: Codable, Equatable {
    var x: Double
    var y: Double
    var facing: WalkFacing
}

struct WalkWorkerTarget {
    let worker: OfficeWorker
    let point: CGPoint
}

// MARK: - Geometry & Collision

enum WalkLayout {
    static let tileSize: CGFloat = 24
    static let tilesPerSecond: CGFloat = 4.0
    static let moveSpeed: CGFloat = tileSize * tilesPerSecond // 96 pt/s
    static let talkDistance: CGFloat = 48
    static let doorCooldown: TimeInterval = 0.50

    static func walkableBounds(for size: CGSize) -> CGRect {
        let minX: CGFloat = 12
        let minY: CGFloat = 58
        let maxX = max(minX + 16, size.width - 12)
        let maxY = max(minY + 16, size.height - 14)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func deskRect(at center: CGPoint) -> CGRect {
        CGRect(x: center.x - 24, y: center.y - 10, width: 48, height: 18)
    }

    static func playerCollisionRect(at pos: CGPoint) -> CGRect {
        CGRect(x: pos.x - 7, y: pos.y - 4, width: 14, height: 12)
    }

    static func collidesWithDesks(at pos: CGPoint, deskRects: [CGRect]) -> Bool {
        let body = playerCollisionRect(at: pos)
        return deskRects.contains { body.intersects($0) }
    }

    static func doorY(for size: CGSize, floorPlan: WalkFloorPlan? = nil) -> CGFloat {
        if let plan = floorPlan {
            return plan.corridorRect.midY
        }
        return max(130, min(size.height - 54, size.height * 0.65))
    }

    static func doorTriggerRect(side: WalkDoorSide, size: CGSize, floorPlan: WalkFloorPlan? = nil) -> CGRect {
        let cy = doorY(for: size, floorPlan: floorPlan)
        switch side {
        case .left:
            return CGRect(x: 0, y: cy - 22, width: 24, height: 44)
        case .right:
            return CGRect(x: max(0, size.width - 24), y: cy - 22, width: 24, height: 44)
        }
    }

    static func elevatorTriggerRect(size: CGSize, hasNextRoom: Bool) -> CGRect {
        let doorX = hasNextRoom ? size.width - 98 : size.width - 38
        return CGRect(x: doorX - 8, y: size.height - 38, width: 42, height: 33)
    }

    static func clamp(_ pos: CGPoint, to bounds: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(pos.x, bounds.minX), bounds.maxX),
            y: min(max(pos.y, bounds.minY), bounds.maxY)
        )
    }

    static func clampOutOfDoors(_ pos: CGPoint, size: CGSize) -> CGPoint {
        let bounds = walkableBounds(for: size)
        let safeMinX = min(bounds.maxX, max(bounds.minX, 34))
        let safeMaxX = max(safeMinX, min(bounds.maxX, size.width - 34))
        return CGPoint(
            x: min(max(pos.x, safeMinX), safeMaxX),
            y: min(max(pos.y, bounds.minY), bounds.maxY)
        )
    }

    static func resolveOutOfObstacles(_ pos: CGPoint, bounds: CGRect, obstacles: [CGRect]) -> CGPoint {
        var current = clamp(pos, to: bounds)
        for _ in 0..<3 {
            var moved = false
            for rect in obstacles {
                let body = playerCollisionRect(at: current)
                guard body.intersects(rect) else { continue }
                let pushLeft = (rect.minX - 7.5) - current.x
                let pushRight = (rect.maxX + 7.5) - current.x
                let pushUp = (rect.minY - 8.5) - current.y
                let pushDown = (rect.maxY + 4.5) - current.y
                let candidates = [
                    CGPoint(x: current.x + pushLeft, y: current.y),
                    CGPoint(x: current.x + pushRight, y: current.y),
                    CGPoint(x: current.x, y: current.y + pushUp),
                    CGPoint(x: current.x, y: current.y + pushDown)
                ].map { clamp($0, to: bounds) }
                if let best = candidates
                    .filter({ !collidesWithDesks(at: $0, deskRects: obstacles) })
                    .min(by: { hypot($0.x - current.x, $0.y - current.y) < hypot($1.x - current.x, $1.y - current.y) }) {
                    current = best
                    moved = true
                }
            }
            if !moved { break }
        }
        return current
    }

    static func moveWithCollision(
        from start: CGPoint,
        delta: CGPoint,
        bounds: CGRect,
        obstacles: [CGRect]
    ) -> CGPoint {
        var next = start

        let tryX = clamp(CGPoint(x: next.x + delta.x, y: next.y), to: bounds)
        if !collidesWithDesks(at: tryX, deskRects: obstacles) {
            next.x = tryX.x
        }

        let tryY = clamp(CGPoint(x: next.x, y: next.y + delta.y), to: bounds)
        if !collidesWithDesks(at: tryY, deskRects: obstacles) {
            next.y = tryY.y
        }

        return next
    }

    static func defaultSpawn(size: CGSize, floorPlan: WalkFloorPlan, obstacles: [CGRect]) -> CGPoint {
        let center = CGPoint(x: size.width * 0.5, y: floorPlan.corridorRect.midY)
        return resolveOutOfObstacles(center, bounds: walkableBounds(for: size), obstacles: obstacles)
    }

    static func doorEntrySpawn(side: WalkDoorSide, size: CGSize, floorPlan: WalkFloorPlan, obstacles: [CGRect]) -> CGPoint {
        let x: CGFloat = (side == .left) ? 38 : max(38, size.width - 38)
        let y = doorY(for: size, floorPlan: floorPlan)
        return resolveOutOfObstacles(CGPoint(x: x, y: y), bounds: walkableBounds(for: size), obstacles: obstacles)
    }

    static func elevatorEntryStart(size: CGSize, floorPlan: WalkFloorPlan, obstacles: [CGRect]) -> CGPoint {
        let bounds = walkableBounds(for: size)
        let raw = CGPoint(x: max(bounds.minX + 20, bounds.maxX - 62), y: max(bounds.minY + 20, bounds.maxY - 28))
        return resolveOutOfObstacles(raw, bounds: bounds, obstacles: obstacles)
    }

    static func elevatorWalkInTarget(from start: CGPoint, size: CGSize, floorPlan: WalkFloorPlan, obstacles: [CGRect]) -> CGPoint {
        let bounds = walkableBounds(for: size)
        let raw = CGPoint(x: max(bounds.minX + 28, start.x - 52), y: max(bounds.minY + 28, start.y - 30))
        return resolveOutOfObstacles(raw, bounds: bounds, obstacles: obstacles)
    }

    static func waypoints(
        from start: CGPoint,
        to target: CGPoint,
        in plan: WalkFloorPlan
    ) -> [CGPoint] {
        let startZone = plan.zones.first { $0.rect.contains(start) }
        let targetZone = plan.zones.first { $0.rect.contains(target) }

        if startZone?.id == targetZone?.id {
            return [target]
        }

        var path: [CGPoint] = []
        if let sz = startZone {
            let outPt = CGPoint(x: sz.doorMidX, y: plan.corridorRect.midY)
            // Skip inside waypoint if already closer to the exit than the inside anchor.
            if hypot(start.x - outPt.x, start.y - outPt.y) >
                hypot(sz.doorInsidePoint.x - outPt.x, sz.doorInsidePoint.y - outPt.y) {
                path.append(sz.doorInsidePoint)
            }
            path.append(outPt)
        }
        if let tz = targetZone {
            let inHall = CGPoint(x: tz.doorMidX, y: plan.corridorRect.midY)
            path.append(inHall)
            path.append(tz.doorInsidePoint)
        }
        path.append(target)
        return path
    }

    static func nearestTalkWorker(from pos: CGPoint, workers: [WalkWorkerTarget]) -> OfficeWorker? {
        guard let best = workers.min(by: {
            hypot($0.point.x - pos.x, $0.point.y - pos.y) < hypot($1.point.x - pos.x, $1.point.y - pos.y)
        }) else {
            return nil
        }
        let dist = hypot(best.point.x - pos.x, best.point.y - pos.y)
        return dist <= talkDistance ? best.worker : nil
    }
}

// MARK: - WalkController

@MainActor
final class WalkController: ObservableObject {
    @Published private(set) var playerPos: CGPoint = .zero
    @Published private(set) var facing: WalkFacing = .down
    @Published private(set) var isMoving: Bool = false
    @Published private(set) var walkPhase: Double = 0
    @Published private(set) var walkTarget: CGPoint? = nil

    var onSwitchRoom: ((Int) -> Void)?
    var onOpenElevator: (() -> Void)?

    private static let storageKey = "walkAroundPositionsV1"

    private var savedPositions: [String: WalkSavedPoint] = [:]
    private var activeRoomId: String = ""
    private var floorSize: CGSize = .zero
    private var currentFloorPlan = WalkFloorPlan(zones: [], corridorRect: .zero, wallRects: [])
    private var obstacleRects: [CGRect] = []
    private var workerTargets: [WalkWorkerTarget] = []
    private var walkWaypoints: [CGPoint] = []
    private var hasPrevRoom: Bool = false
    private var hasNextRoom: Bool = false

    private var heldDirections: WalkDirection = []
    private var pendingEntrySide: WalkDoorSide? = nil
    private var lastDoorTriggerTime: TimeInterval = 0
    private var lastStepTime: TimeInterval = 0
    private var timer: Timer? = nil

    init() {
        if let raw = UserDefaults.standard.string(forKey: Self.storageKey),
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: WalkSavedPoint].self, from: data) {
            savedPositions = decoded
        }
    }

    deinit {
        timer?.invalidate()
    }

    // Read-only position for Canvas rendering before async room initialization settles.
    func displayedPosition(
        for roomId: String,
        size: CGSize,
        floorPlan: WalkFloorPlan,
        deskCenters: [CGPoint],
        propObstacles: [CGRect] = []
    ) -> CGPoint {
        let obstacles = deskCenters.map { WalkLayout.deskRect(at: $0) } + floorPlan.wallRects + propObstacles
        let bounds = WalkLayout.walkableBounds(for: size)
        if activeRoomId == roomId && playerPos != .zero {
            return WalkLayout.clamp(playerPos, to: bounds)
        }
        return WalkLayout.elevatorEntryStart(size: size, floorPlan: floorPlan, obstacles: obstacles)
    }

    func updateRuntimeScene(
        size: CGSize,
        floorPlan: WalkFloorPlan,
        deskCenters: [CGPoint],
        propObstacles: [CGRect] = [],
        workers: [WalkWorkerTarget],
        hasPrevRoom: Bool,
        hasNextRoom: Bool
    ) {
        self.floorSize = size
        self.currentFloorPlan = floorPlan
        self.obstacleRects = deskCenters.map { WalkLayout.deskRect(at: $0) } + floorPlan.wallRects + propObstacles
        self.workerTargets = workers
        self.hasPrevRoom = hasPrevRoom
        self.hasNextRoom = hasNextRoom
    }

    func syncRoomAndBounds(
        roomId: String,
        size: CGSize,
        floorPlan: WalkFloorPlan,
        deskCenters: [CGPoint],
        propObstacles: [CGRect] = [],
        reduceMotion: Bool = false
    ) {
        guard size.width > 10, size.height > 10 else { return }
        let obstacles = deskCenters.map { WalkLayout.deskRect(at: $0) } + floorPlan.wallRects + propObstacles
        let bounds = WalkLayout.walkableBounds(for: size)
        self.floorSize = size
        self.currentFloorPlan = floorPlan
        self.obstacleRects = obstacles

        if activeRoomId != roomId {
            if !activeRoomId.isEmpty && playerPos != .zero {
                savePosition(playerPos, facing: facing, for: activeRoomId)
            }
            activeRoomId = roomId
            heldDirections = []
            walkWaypoints = []
            walkTarget = nil
            isMoving = false
            stopLoop()

            let entry = pendingEntrySide
            pendingEntrySide = nil

            if let entry {
                playerPos = WalkLayout.doorEntrySpawn(side: entry, size: size, floorPlan: floorPlan, obstacles: obstacles)
                facing = (entry == .left) ? .right : .left
                savePosition(playerPos, facing: facing, for: roomId)
            } else {
                // Elevator arrival: start at bottom-right elevator door and walk a few steps in
                let startPos = WalkLayout.elevatorEntryStart(size: size, floorPlan: floorPlan, obstacles: obstacles)
                let walkIn = WalkLayout.elevatorWalkInTarget(from: startPos, size: size, floorPlan: floorPlan, obstacles: obstacles)
                facing = .left
                if reduceMotion {
                    playerPos = walkIn
                    savePosition(walkIn, facing: facing, for: roomId)
                } else {
                    playerPos = startPos
                    savePosition(startPos, facing: facing, for: roomId)
                    setWalkTarget(walkIn)
                }
            }
        } else if playerPos == .zero {
            let initial: CGPoint
            if let saved = savedPositions[roomId] {
                initial = WalkLayout.resolveOutOfObstacles(CGPoint(x: saved.x, y: saved.y), bounds: bounds, obstacles: obstacles)
                facing = saved.facing
            } else {
                initial = WalkLayout.defaultSpawn(size: size, floorPlan: floorPlan, obstacles: obstacles)
                facing = .down
            }
            playerPos = initial
            savePosition(initial, facing: facing, for: roomId)
        } else {
            let adjusted = WalkLayout.resolveOutOfObstacles(playerPos, bounds: bounds, obstacles: obstacles)
            if adjusted != playerPos {
                playerPos = adjusted
                savePosition(adjusted, facing: facing, for: roomId)
            }
        }
    }

    func nearestWorker(in workers: [WalkWorkerTarget], from pos: CGPoint) -> OfficeWorker? {
        WalkLayout.nearestTalkWorker(from: pos, workers: workers)
    }

    func setWalkTarget(_ rawPoint: CGPoint) {
        guard floorSize.width > 10, floorSize.height > 10 else { return }
        let bounds = WalkLayout.walkableBounds(for: floorSize)
        let resolved = WalkLayout.resolveOutOfObstacles(rawPoint, bounds: bounds, obstacles: obstacleRects)
        heldDirections = []
        let path = WalkLayout.waypoints(from: playerPos, to: resolved, in: currentFloorPlan)
        walkWaypoints = path
        walkTarget = path.last
        if hypot(resolved.x - playerPos.x, resolved.y - playerPos.y) > 3 {
            startLoopIfNeeded()
        } else {
            walkWaypoints = []
            walkTarget = nil
            isMoving = false
        }
    }

    func clearWalkTarget() {
        walkWaypoints = []
        walkTarget = nil
        if heldDirections.isEmpty {
            isMoving = false
            stopLoop()
        }
    }

    func openElevatorPicker() {
        heldDirections = []
        walkWaypoints = []
        walkTarget = nil
        isMoving = false
        stopLoop()
        Sfx.play(.click)
        onOpenElevator?()
    }

    func clearKeys() {
        heldDirections = []
        if walkWaypoints.isEmpty && walkTarget == nil {
            isMoving = false
            stopLoop()
        }
    }

    func handleKeyPress(_ keyPress: KeyPress, onTalk: (OfficeWorker) -> Void) -> KeyPress.Result {
        // Never intercept system/menu shortcuts (Cmd+W, Cmd+Q, etc.).
        if !keyPress.modifiers.isDisjoint(with: [.command, .control, .option]) {
            return .ignored
        }

        if keyPress.key == .return || keyPress.key == .space {
            if keyPress.phase == .down,
               let target = WalkLayout.nearestTalkWorker(from: playerPos, workers: workerTargets) {
                clearKeys()
                clearWalkTarget()
                Sfx.play(.click)
                onTalk(target)
                return .handled
            }
            return .ignored
        }

        guard let dir = direction(for: keyPress) else {
            return .ignored
        }

        switch keyPress.phase {
        case .down, .repeat:
            walkWaypoints = []
            walkTarget = nil
            heldDirections.insert(dir)
            startLoopIfNeeded()
        case .up:
            heldDirections.remove(dir)
            if heldDirections.isEmpty && walkTarget == nil {
                isMoving = false
                stopLoop()
                saveCurrentPosition()
            }
        default:
            break
        }
        return .handled
    }

    static var isoViewActive: Bool {
        ViewStyle.isIso(UserDefaults.standard.string(forKey: ViewStyle.key) ?? ViewStyle.iso)
    }

    func stopLoop() {
        timer?.invalidate()
        timer = nil
    }

    private func direction(for keyPress: KeyPress) -> WalkDirection? {
        switch keyPress.key {
        case .upArrow: return .up
        case .downArrow: return .down
        case .leftArrow: return .left
        case .rightArrow: return .right
        default:
            switch keyPress.characters.lowercased() {
            case "w": return .up
            case "s": return .down
            case "a": return .left
            case "d": return .right
            default: return nil
            }
        }
    }

    private func startLoopIfNeeded() {
        isMoving = true
        guard timer == nil else { return }
        lastStepTime = Date().timeIntervalSinceReferenceDate
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.step()
            }
        }
    }

    private func step() {
        let now = Date().timeIntervalSinceReferenceDate
        let dt = CGFloat(min(0.08, max(0.005, now - lastStepTime)))
        lastStepTime = now

        guard floorSize.width > 10, floorSize.height > 10 else {
            isMoving = false
            stopLoop()
            return
        }

        let bounds = WalkLayout.walkableBounds(for: floorSize)
        var vx: CGFloat = 0
        var vy: CGFloat = 0

        var nextStepTarget: CGPoint? = nil
        if !heldDirections.isEmpty {
            if heldDirections.contains(.left) { vx -= 1 }
            if heldDirections.contains(.right) { vx += 1 }
            if heldDirections.contains(.up) { vy -= 1 }
            if heldDirections.contains(.down) { vy += 1 }
            let mag = hypot(vx, vy)
            if mag > 0 {
                vx /= mag
                vy /= mag
            }
            if WalkController.isoViewActive {
                // §19: arrows are SCREEN directions; collision / bounds stay in floor space.
                let f = Iso.floorStep(screenDX: vx, screenDY: vy)
                vx = f.x
                vy = f.y
            }
        } else if let wp = walkWaypoints.first {
            let dx = wp.x - playerPos.x
            let dy = wp.y - playerPos.y
            let dist = hypot(dx, dy)
            if dist <= 3 {
                playerPos = WalkLayout.moveWithCollision(
                    from: playerPos,
                    delta: CGPoint(x: dx, y: dy),
                    bounds: bounds,
                    obstacles: obstacleRects
                )
                walkWaypoints.removeFirst()
                if walkWaypoints.isEmpty {
                    walkTarget = nil
                    isMoving = false
                    stopLoop()
                    saveCurrentPosition()
                }
                checkDoorTrigger(now: now)
                return
            }
            nextStepTarget = wp
            vx = dx / dist
            vy = dy / dist
        } else {
            walkTarget = nil
            isMoving = false
            stopLoop()
            return
        }

        guard vx != 0 || vy != 0 else {
            isMoving = false
            if walkWaypoints.isEmpty {
                walkTarget = nil
                stopLoop()
            }
            return
        }

        if WalkController.isoViewActive {
            updateFacing(vx: vx - vy, vy: (vx + vy) * 0.5)
        } else {
            updateFacing(vx: vx, vy: vy)
        }

        let stepDist = WalkLayout.moveSpeed * dt
        var delta = CGPoint(x: vx * stepDist, y: vy * stepDist)
        if let wp = nextStepTarget {
            let remX = wp.x - playerPos.x
            let remY = wp.y - playerPos.y
            if abs(delta.x) > abs(remX) { delta.x = remX }
            if abs(delta.y) > abs(remY) { delta.y = remY }
        }

        let next = WalkLayout.moveWithCollision(
            from: playerPos,
            delta: delta,
            bounds: bounds,
            obstacles: obstacleRects
        )
        let movedDist = hypot(next.x - playerPos.x, next.y - playerPos.y)
        playerPos = next

        if movedDist > 0.1 {
            Sfx.play(.footstep)
            walkPhase += Double(dt) * 7.0
            isMoving = true
            saveCurrentPosition()
        } else if !walkWaypoints.isEmpty {
            // Stop auto-walking if blocked directly against a desk or wall.
            walkWaypoints = []
            walkTarget = nil
            isMoving = false
            stopLoop()
            saveCurrentPosition()
        }

        checkDoorTrigger(now: now)
    }

    private func updateFacing(vx: CGFloat, vy: CGFloat) {
        if abs(vx) >= abs(vy) {
            facing = vx < 0 ? .left : .right
        } else {
            facing = vy < 0 ? .up : .down
        }
    }

    private func checkDoorTrigger(now: TimeInterval) {
        guard now - lastDoorTriggerTime > WalkLayout.doorCooldown else { return }

        if WalkLayout.elevatorTriggerRect(size: floorSize, hasNextRoom: hasNextRoom).contains(playerPos) {
            lastDoorTriggerTime = now
            openElevatorPicker()
            return
        }

        if hasPrevRoom {
            let leftRect = WalkLayout.doorTriggerRect(side: .left, size: floorSize, floorPlan: currentFloorPlan)
            if leftRect.contains(playerPos) {
                triggerDoorSwitch(delta: -1, entrySide: .right, now: now)
                return
            }
        }

        if hasNextRoom {
            let rightRect = WalkLayout.doorTriggerRect(side: .right, size: floorSize, floorPlan: currentFloorPlan)
            if rightRect.contains(playerPos) {
                triggerDoorSwitch(delta: +1, entrySide: .left, now: now)
                return
            }
        }
    }

    private func triggerDoorSwitch(delta: Int, entrySide: WalkDoorSide, now: TimeInterval) {
        Sfx.play(.door)
        lastDoorTriggerTime = now
        pendingEntrySide = entrySide
        heldDirections = []
        walkWaypoints = []
        walkTarget = nil
        isMoving = false
        stopLoop()

        if !activeRoomId.isEmpty {
            let safePos = WalkLayout.clampOutOfDoors(playerPos, size: floorSize)
            savePosition(safePos, facing: facing, for: activeRoomId)
        }
        onSwitchRoom?(delta)
    }

    private func saveCurrentPosition() {
        guard !activeRoomId.isEmpty, playerPos != .zero else { return }
        savePosition(playerPos, facing: facing, for: activeRoomId)
    }

    private func savePosition(_ point: CGPoint, facing: WalkFacing, for roomId: String) {
        savedPositions[roomId] = WalkSavedPoint(x: Double(point.x), y: Double(point.y), facing: facing)
        if let data = try? JSONEncoder().encode(savedPositions),
           let json = String(data: data, encoding: .utf8) {
            UserDefaults.standard.set(json, forKey: Self.storageKey)
        }
    }
}

// MARK: - Daytime Pixel HQ Player & Door Drawing

enum WalkAroundRenderer {
    // Distinct cobalt-royal outfit so YOU stand out from coral/mint/sky/lavender bots.
    static let playerCoat = Color(hex: 0x3558E6)
    static let playerCoatDark = Color(hex: 0x243BA8)

    static let wallTopStrip = Color(hex: 0x453B62)
    static let wallTopHighlight = Color(hex: 0x625587)

    static func drawDepartmentZones(
        in ctx: inout GraphicsContext,
        floorPlan: WalkFloorPlan,
        hoveredDepartment: String?
    ) {
        // Narrow 1-tile hallway strip between/along department rooms
        let corr = floorPlan.corridorRect
        if corr.height > 12, corr.width > 24 {
            ctx.fill(Path(corr), with: .color(PixelTheme.woodDark.opacity(0.18)))
        }

        for zone in floorPlan.zones {
            let isHovered = hoveredDepartment == zone.department
            let interior = zone.interiorRect

            // 1. Own floor tile tint + per-department floor texture variety
            ctx.fill(Path(interior), with: .color(zone.color.opacity(isHovered ? 0.96 : 0.80)))
            drawDepartmentFloorTexture(in: &ctx, interior: interior, department: zone.department)

            // 2. Door threshold mat in the door gap
            let thresholdRect: CGRect = zone.doorEdge == .bottom
                ? CGRect(x: zone.doorMinX, y: zone.rect.maxY - 5, width: zone.doorWidth, height: 7)
                : CGRect(x: zone.doorMinX, y: zone.rect.minY, width: zone.doorWidth, height: 11)
            ctx.fill(Path(thresholdRect), with: .color(PixelTheme.roomHR.opacity(0.75)))
            ctx.stroke(Path(thresholdRect), with: .color(PixelTheme.border.opacity(0.45)), lineWidth: 1)

            // 3. Darker top wall strip (split at door gap if doorEdge == .top)
            if zone.doorEdge == .bottom {
                let topStrip = CGRect(x: zone.rect.minX, y: zone.rect.minY, width: zone.rect.width, height: 10)
                ctx.fill(Path(topStrip), with: .color(wallTopStrip))
                ctx.fill(Path(CGRect(x: zone.rect.minX + 2, y: zone.rect.minY + 2, width: max(0, zone.rect.width - 4), height: 2)), with: .color(wallTopHighlight))
                ctx.fill(Path(CGRect(x: zone.rect.minX, y: zone.rect.minY + 8, width: zone.rect.width, height: 2)), with: .color(PixelTheme.border))
            } else {
                let leftW = max(0, zone.doorMinX - zone.rect.minX)
                let rightW = max(0, zone.rect.maxX - zone.doorMaxX)
                if leftW > 0 {
                    let s = CGRect(x: zone.rect.minX, y: zone.rect.minY, width: leftW, height: 10)
                    ctx.fill(Path(s), with: .color(wallTopStrip))
                    ctx.fill(Path(CGRect(x: s.minX + 2, y: s.minY + 2, width: max(0, leftW - 2), height: 2)), with: .color(wallTopHighlight))
                    ctx.fill(Path(CGRect(x: s.minX, y: s.minY + 8, width: leftW, height: 2)), with: .color(PixelTheme.border))
                }
                if rightW > 0 {
                    let s = CGRect(x: zone.doorMaxX, y: zone.rect.minY, width: rightW, height: 10)
                    ctx.fill(Path(s), with: .color(wallTopStrip))
                    ctx.fill(Path(CGRect(x: s.minX, y: s.minY + 2, width: max(0, rightW - 2), height: 2)), with: .color(wallTopHighlight))
                    ctx.fill(Path(CGRect(x: s.minX, y: s.minY + 8, width: rightW, height: 2)), with: .color(PixelTheme.border))
                }
            }

            // 4. 3px ink (#2B2340) side & bottom walls (leaving door gap and top wall strip clean)
            for wall in zone.wallRects where wall.minY > zone.rect.minY || wall.height == zone.rect.height {
                ctx.fill(Path(wall), with: .color(PixelTheme.border))
            }
            // Top ink cap border
            if zone.doorEdge == .bottom {
                ctx.fill(Path(CGRect(x: zone.rect.minX, y: zone.rect.minY, width: zone.rect.width, height: 2.5)), with: .color(PixelTheme.border))
            } else {
                let leftW = max(0, zone.doorMinX - zone.rect.minX)
                let rightW = max(0, zone.rect.maxX - zone.doorMaxX)
                if leftW > 0 {
                    ctx.fill(Path(CGRect(x: zone.rect.minX, y: zone.rect.minY, width: leftW, height: 2.5)), with: .color(PixelTheme.border))
                }
                if rightW > 0 {
                    ctx.fill(Path(CGRect(x: zone.doorMaxX, y: zone.rect.minY, width: rightW, height: 2.5)), with: .color(PixelTheme.border))
                }
            }

            // Highlight outline when dragging a worker over this department room
            if isHovered {
                ctx.stroke(Path(zone.rect.insetBy(dx: 1, dy: 1)), with: .color(PixelTheme.gold), lineWidth: 3)
            }

            // 5. Department sign above the door
            let label = zone.department
            let signW = max(30, CGFloat(label.count) * 6.2 + 10)
            let signY: CGFloat = zone.doorEdge == .bottom ? (zone.rect.maxY - 19) : (zone.rect.minY - 2)
            let signRect = CGRect(x: zone.doorMidX - signW * 0.5, y: signY, width: signW, height: 14)
            ctx.fill(Path(signRect.offsetBy(dx: 1.5, dy: 1.5)), with: .color(PixelTheme.shadow))
            ctx.fill(Path(signRect), with: .color(isHovered ? PixelTheme.gold : PixelTheme.surface))
            ctx.stroke(Path(signRect), with: .color(PixelTheme.border), lineWidth: 1.5)
            ctx.draw(
                Text(label)
                    .font(PixelTheme.mono(8.5, weight: .bold))
                    .foregroundColor(PixelTheme.textPrimary),
                at: CGPoint(x: signRect.midX, y: signRect.midY),
                anchor: .center
            )
        }
    }

    private static func drawDepartmentFloorTexture(in ctx: inout GraphicsContext, interior: CGRect, department: String) {
        let dept = WalkDepartmentLayout.normalized(department)
        let ink = PixelTheme.border
        switch dept {
        case "DESIGN":
            // Subtle pixel checkerboard studio tiles
            let step: CGFloat = 16
            var row = 0
            var y = interior.minY
            while y < interior.maxY {
                var col = 0
                var x = interior.minX
                while x < interior.maxX {
                    if (row + col) % 2 == 0 {
                        let cell = CGRect(
                            x: x,
                            y: y,
                            width: min(step, interior.maxX - x),
                            height: min(step, interior.maxY - y)
                        )
                        ctx.fill(Path(cell), with: .color(PixelTheme.surface.opacity(0.22)))
                    }
                    x += step
                    col += 1
                }
                y += step
                row += 1
            }
        case "QA":
            // Inspection dot grid
            let step: CGFloat = 14
            var y = interior.minY + 8
            while y < interior.maxY - 4 {
                var x = interior.minX + 8
                while x < interior.maxX - 4 {
                    ctx.fill(Path(CGRect(x: x, y: y, width: 2, height: 2)), with: .color(ink.opacity(0.11)))
                    x += step
                }
                y += step
            }
        case "OPS":
            // Raised server-room floor strips with tiny vent ticks
            let stripH: CGFloat = 12
            var row = 0
            var y = interior.minY
            while y < interior.maxY {
                let h = min(stripH, interior.maxY - y)
                if row % 2 == 1 {
                    ctx.fill(Path(CGRect(x: interior.minX, y: y, width: interior.width, height: h)), with: .color(ink.opacity(0.05)))
                }
                ctx.fill(Path(CGRect(x: interior.minX, y: y + h - 1, width: interior.width, height: 1)), with: .color(ink.opacity(0.08)))
                y += stripH
                row += 1
            }
        case "RESEARCH":
            // Staggered warm parquet planks
            let plankH: CGFloat = 12
            let plankW: CGFloat = 24
            var row = 0
            var y = interior.minY
            while y < interior.maxY {
                let h = min(plankH, interior.maxY - y)
                ctx.fill(Path(CGRect(x: interior.minX, y: y + h - 1, width: interior.width, height: 1)), with: .color(PixelTheme.woodDark.opacity(0.18)))
                var x = interior.minX + (row % 2 == 0 ? 0 : plankW * 0.5)
                while x < interior.maxX {
                    if x > interior.minX {
                        ctx.fill(Path(CGRect(x: x, y: y, width: 1, height: h)), with: .color(PixelTheme.woodDark.opacity(0.16)))
                    }
                    x += plankW
                }
                y += plankH
                row += 1
            }
        default:
            // ENG / BOSS: crisp 16x16 grid + tiny tech corner nodes
            let tileStep: CGFloat = 16
            var gx = interior.minX + tileStep
            while gx < interior.maxX {
                ctx.fill(Path(CGRect(x: gx, y: interior.minY, width: 1, height: interior.height)), with: .color(ink.opacity(0.08)))
                gx += tileStep
            }
            var gy = interior.minY + tileStep
            while gy < interior.maxY {
                ctx.fill(Path(CGRect(x: interior.minX, y: gy, width: interior.width, height: 1)), with: .color(ink.opacity(0.08)))
                var x = interior.minX + tileStep
                while x < interior.maxX {
                    ctx.fill(Path(CGRect(x: x - 0.5, y: gy - 0.5, width: 2, height: 2)), with: .color(ink.opacity(0.12)))
                    x += tileStep
                }
                gy += tileStep
            }
        }
    }

    static func drawDraggedWorkerGhost(
        in ctx: inout GraphicsContext,
        worker: OfficeWorker,
        at point: CGPoint,
        targetDepartment: String?
    ) {
        let bot = PixelBotKind(kindString: worker.cli)
        let x = point.x
        let y = point.y - 4

        ctx.fill(Path(CGRect(x: x - 9, y: point.y + 8, width: 18, height: 4)), with: .color(PixelTheme.border.opacity(0.35)))
        let headRect = CGRect(x: x - 9, y: y - 14, width: 18, height: 14)
        ctx.fill(Path(headRect), with: .color(bot.accentColor))
        ctx.fill(Path(CGRect(x: x - 7, y: y - 12, width: 14, height: 4)), with: .color(bot.highlightColor))
        ctx.stroke(Path(headRect), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.fill(Path(CGRect(x: x - 5, y: y - 7, width: 3, height: 3)), with: .color(PixelTheme.border))
        ctx.fill(Path(CGRect(x: x + 2, y: y - 7, width: 3, height: 3)), with: .color(PixelTheme.border))

        let bodyRect = CGRect(x: x - 7, y: y, width: 14, height: 7)
        ctx.fill(Path(bodyRect), with: .color(bot.shadowColor))
        ctx.stroke(Path(bodyRect), with: .color(PixelTheme.border), lineWidth: 1.5)

        if let targetDepartment {
            let tag = "→ \(targetDepartment)"
            let w = max(44, CGFloat(tag.count) * 6 + 10)
            let pill = CGRect(x: x - w * 0.5, y: y - 33, width: w, height: 15)
            ctx.fill(Path(pill.offsetBy(dx: 2, dy: 2)), with: .color(PixelTheme.shadow))
            ctx.fill(Path(pill), with: .color(PixelTheme.gold))
            ctx.stroke(Path(pill), with: .color(PixelTheme.border), lineWidth: 1.5)
            ctx.draw(
                Text(tag)
                    .font(PixelTheme.mono(8.5, weight: .bold))
                    .foregroundColor(PixelTheme.textPrimary),
                at: CGPoint(x: pill.midX, y: pill.midY),
                anchor: .center
            )
        }
    }

    static func drawDoors(
        in ctx: inout GraphicsContext,
        size: CGSize,
        floorPlan: WalkFloorPlan,
        prevRoomName: String?,
        nextRoomName: String?,
        playerPos: CGPoint,
        time: TimeInterval,
        reduceMotion: Bool
    ) {
        let cy = WalkLayout.doorY(for: size, floorPlan: floorPlan)

        if let prevRoomName {
            let trigger = WalkLayout.doorTriggerRect(side: .left, size: size, floorPlan: floorPlan)
            let near = hypot(trigger.midX - playerPos.x, trigger.midY - playerPos.y) < 52
            drawDoor(
                in: &ctx,
                side: .left,
                size: size,
                cy: cy,
                label: prevRoomName,
                highlighted: near,
                time: time,
                reduceMotion: reduceMotion
            )
        }

        if let nextRoomName {
            let trigger = WalkLayout.doorTriggerRect(side: .right, size: size, floorPlan: floorPlan)
            let near = hypot(trigger.midX - playerPos.x, trigger.midY - playerPos.y) < 52
            drawDoor(
                in: &ctx,
                side: .right,
                size: size,
                cy: cy,
                label: nextRoomName,
                highlighted: near,
                time: time,
                reduceMotion: reduceMotion
            )
        }

        // Bottom-right elevator door (offset left if a right-side room door is also present)
        drawElevatorDoor(
            in: &ctx,
            size: size,
            hasNextRoom: nextRoomName != nil,
            playerPos: playerPos,
            time: time,
            reduceMotion: reduceMotion
        )
    }

    private static func drawElevatorDoor(
        in ctx: inout GraphicsContext,
        size: CGSize,
        hasNextRoom: Bool,
        playerPos: CGPoint,
        time: TimeInterval,
        reduceMotion: Bool
    ) {
        guard size.width > 90, size.height > 90 else { return }
        let elevX: CGFloat = hasNextRoom ? (size.width - 98) : (size.width - 38)
        let frame = CGRect(x: elevX, y: size.height - 25, width: 26, height: 20)
        let near = hypot(frame.midX - playerPos.x, frame.midY - playerPos.y) < 56

        // Outer metallic elevator portal
        ctx.fill(Path(frame.offsetBy(dx: 2, dy: 2)), with: .color(PixelTheme.shadow))
        ctx.fill(Path(frame), with: .color(Color(hex: 0xD4DCE8)))
        ctx.stroke(Path(frame), with: .color(PixelTheme.border), lineWidth: 2)

        // Sliding double door seam + shine strips
        let inner = frame.insetBy(dx: 3, dy: 3)
        ctx.fill(Path(CGRect(x: inner.minX + 2, y: inner.minY + 2, width: 3, height: inner.height - 4)), with: .color(PixelTheme.surface.opacity(0.6)))
        ctx.fill(Path(CGRect(x: inner.midX + 2, y: inner.minY + 2, width: 3, height: inner.height - 4)), with: .color(PixelTheme.surface.opacity(0.6)))
        ctx.fill(Path(CGRect(x: inner.midX - 0.75, y: inner.minY, width: 1.5, height: inner.height)), with: .color(PixelTheme.border))

        // Lit indicator panel above elevator door (well clear of right room door)
        let ind = CGRect(x: frame.midX - 11, y: frame.minY - 10, width: 22, height: 8)
        ctx.fill(Path(ind), with: .color(PixelTheme.border))
        let lampOn = near || (!reduceMotion && Int(time * 2) % 4 == 0)
        ctx.fill(Path(CGRect(x: ind.minX + 2, y: ind.minY + 2, width: 4, height: 4)), with: .color(lampOn ? PixelTheme.gold : PixelTheme.mint))
        ctx.draw(
            Text("ELEV")
                .font(PixelTheme.mono(6, weight: .bold))
                .foregroundColor(PixelTheme.surface),
            at: CGPoint(x: ind.midX + 3, y: ind.midY),
            anchor: .center
        )
    }

    private static func drawDoor(
        in ctx: inout GraphicsContext,
        side: WalkDoorSide,
        size: CGSize,
        cy: CGFloat,
        label: String,
        highlighted: Bool,
        time: TimeInterval,
        reduceMotion: Bool
    ) {
        let frameX: CGFloat = (side == .left) ? 0 : size.width - 10
        let matX: CGFloat = (side == .left) ? 10 : size.width - 24

        let matRect = CGRect(x: matX, y: cy - 15, width: 14, height: 30)
        let matFill = highlighted ? PixelTheme.gold : PixelTheme.roomHR.opacity(0.85)
        ctx.fill(Path(matRect), with: .color(matFill))
        ctx.stroke(Path(matRect), with: .color(PixelTheme.border), lineWidth: 1.5)

        let frameRect = CGRect(x: frameX, y: cy - 20, width: 10, height: 40)
        ctx.fill(Path(frameRect), with: .color(PixelTheme.woodDark))
        ctx.stroke(Path(frameRect), with: .color(PixelTheme.border), lineWidth: 2)

        // Small brass handle pixel
        let knobX: CGFloat = (side == .left) ? 6 : size.width - 9
        ctx.fill(Path(CGRect(x: knobX, y: cy - 1, width: 3, height: 3)), with: .color(PixelTheme.gold))

        // Pixel arrow indicator on the mat
        let pulseShift: CGFloat = (!reduceMotion && highlighted && Int(time * 4) % 2 == 0) ? (side == .left ? -1 : 1) : 0
        let arrowText = side == .left ? "◀" : "▶"
        let arrowPos = CGPoint(x: matRect.midX + pulseShift, y: matRect.midY)
        ctx.draw(
            Text(arrowText)
                .font(PixelTheme.mono(9, weight: .heavy))
                .foregroundColor(PixelTheme.textPrimary),
            at: arrowPos,
            anchor: .center
        )

        // Tiny room sign above door mat (clear of bottom-right elevator/YOU)
        let shortName = String(label.prefix(8)).uppercased()
        let signPos = CGPoint(x: side == .left ? 24 : size.width - 26, y: cy - 31)
        ctx.draw(
            Text(shortName)
                .font(PixelTheme.mono(8, weight: .bold))
                .foregroundColor(PixelTheme.textPrimary),
            at: signPos,
            anchor: side == .left ? .leading : .trailing
        )
    }

    static func drawWalkTargetMarker(
        in ctx: inout GraphicsContext,
        target: CGPoint,
        time: TimeInterval,
        reduceMotion: Bool
    ) {
        let pulse: CGFloat = (!reduceMotion && Int(time * 6) % 2 == 0) ? 1 : 0
        let r = CGRect(x: target.x - 6 - pulse, y: target.y + 4 - pulse * 0.5, width: 12 + pulse * 2, height: 6 + pulse)
        ctx.stroke(Path(r), with: .color(PixelTheme.gold), lineWidth: 2)
    }

    static func drawPlayerAvatar(
        in ctx: inout GraphicsContext,
        at pos: CGPoint,
        facing: WalkFacing,
        isMoving: Bool,
        walkPhase: Double,
        reduceMotion: Bool
    ) {
        let walkFrame = isMoving ? (Int(walkPhase) % 2) : 0
        let bob: CGFloat = (!reduceMotion && isMoving && walkFrame == 1) ? -2 : 0
        let x = pos.x
        let y = pos.y + bob

        // Ground shadow
        ctx.fill(Path(CGRect(x: x - 9, y: pos.y + 8, width: 18, height: 4)), with: .color(PixelTheme.border.opacity(0.28)))

        // Small gold crown
        let crownBase = CGRect(x: x - 6, y: y - 18, width: 12, height: 4)
        ctx.fill(Path(crownBase), with: .color(PixelTheme.gold))
        ctx.fill(Path(CGRect(x: x - 6, y: y - 21, width: 3, height: 3)), with: .color(PixelTheme.gold))
        ctx.fill(Path(CGRect(x: x - 1.5, y: y - 21, width: 3, height: 3)), with: .color(PixelTheme.gold))
        ctx.fill(Path(CGRect(x: x + 3, y: y - 21, width: 3, height: 3)), with: .color(PixelTheme.gold))
        ctx.stroke(Path(crownBase), with: .color(PixelTheme.border), lineWidth: 1)

        // Head + ink outline
        let head = CGRect(x: x - 8, y: y - 14, width: 16, height: 13)
        ctx.fill(Path(head), with: .color(PixelTheme.surface))
        ctx.stroke(Path(head), with: .color(PixelTheme.border), lineWidth: 1.5)

        // Directional face / hair
        switch facing {
        case .up:
            // Back of head: dark hair cap
            ctx.fill(Path(CGRect(x: x - 7, y: y - 13, width: 14, height: 9)), with: .color(PixelTheme.border))
        case .down:
            ctx.fill(Path(CGRect(x: x - 5, y: y - 9, width: 2.5, height: 3)), with: .color(PixelTheme.border))
            ctx.fill(Path(CGRect(x: x + 2.5, y: y - 9, width: 2.5, height: 3)), with: .color(PixelTheme.border))
        case .left:
            ctx.fill(Path(CGRect(x: x - 6.5, y: y - 9, width: 2.5, height: 3)), with: .color(PixelTheme.border))
            ctx.fill(Path(CGRect(x: x - 1, y: y - 9, width: 2.5, height: 3)), with: .color(PixelTheme.border))
        case .right:
            ctx.fill(Path(CGRect(x: x - 1.5, y: y - 9, width: 2.5, height: 3)), with: .color(PixelTheme.border))
            ctx.fill(Path(CGRect(x: x + 4, y: y - 9, width: 2.5, height: 3)), with: .color(PixelTheme.border))
        }

        // Coat / torso with gold belt accent
        let coat = CGRect(x: x - 7, y: y - 1, width: 14, height: 8)
        ctx.fill(Path(coat), with: .color(playerCoat))
        ctx.fill(Path(CGRect(x: x - 6, y: y + 4, width: 12, height: 2)), with: .color(PixelTheme.gold))
        ctx.stroke(Path(coat), with: .color(PixelTheme.border), lineWidth: 1.5)

        // 2-frame walk cycle feet
        let legL: CGFloat = (walkFrame == 1) ? -2 : 0
        let legR: CGFloat = (walkFrame == 1) ? 2 : 0
        ctx.fill(Path(CGRect(x: x - 6, y: y + 7 + legL, width: 4, height: 4)), with: .color(playerCoatDark))
        ctx.stroke(Path(CGRect(x: x - 6, y: y + 7 + legL, width: 4, height: 4)), with: .color(PixelTheme.border), lineWidth: 1)
        ctx.fill(Path(CGRect(x: x + 2, y: y + 7 + legR, width: 4, height: 4)), with: .color(playerCoatDark))
        ctx.stroke(Path(CGRect(x: x + 2, y: y + 7 + legR, width: 4, height: 4)), with: .color(PixelTheme.border), lineWidth: 1)
    }
}

// MARK: - Player Nameplate & Talk Bubble

struct WalkPlayerNameplate: View {
    var body: some View {
        Text("YOU")
            .font(PixelTheme.mono(9, weight: .bold))
            .tracking(0.5)
            .foregroundStyle(PixelTheme.textPrimary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(PixelTheme.gold)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
    }
}

struct WalkTalkBubble: View {
    var body: some View {
        VStack(spacing: 0) {
            Text("⏎ TALK")
                .font(PixelTheme.mono(9, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(PixelTheme.textPrimary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(PixelTheme.gold)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                .background(
                    Rectangle()
                        .fill(PixelTheme.shadow)
                        .offset(x: 2, y: 2)
                )
            Rectangle()
                .fill(PixelTheme.border)
                .frame(width: 4, height: 3)
        }
    }
}

// MARK: - Idle Worker Stroll Manager

struct WalkWorkerPose {
    let worker: OfficeWorker
    let point: CGPoint
    let moving: Bool
    let facingLeft: Bool
}

@MainActor
final class WorkerStrollManager {
    private enum Phase {
        case seated(until: TimeInterval)
        case walkingToSpot(waypoints: [CGPoint], pauseDuration: TimeInterval, stuckTime: TimeInterval)
        case pausingAtSpot(until: TimeInterval)
        case walkingBack(waypoints: [CGPoint], stuckTime: TimeInterval)
    }

    private struct Agent {
        var pos: CGPoint
        var seatPos: CGPoint
        var facingLeft: Bool
        var phase: Phase
        var spotTag: String?
    }

    private var agents: [String: Agent] = [:]
    private var lastTick: TimeInterval = 0
    private var activeRoomId: String = ""
    private var stepCounter: Int = 0

    func updateAndPoses(
        roomId: String,
        placements: [WalkWorkerPlacement],
        decorScene: DecorScene,
        floorPlan: WalkFloorPlan,
        size: CGSize,
        time: TimeInterval,
        reduceMotion: Bool,
        extraObstacles: [CGRect] = [],
        extraSpots: [(String, CGPoint)] = []
    ) -> [WalkWorkerPose] {
        if activeRoomId != roomId {
            activeRoomId = roomId
            agents.removeAll()
            lastTick = time
        }

        let dt = lastTick > 0 ? CGFloat(min(0.22, max(0.01, time - lastTick))) : 0.14
        lastTick = time

        let liveIds = Set(placements.map(\.worker.id))
        agents = agents.filter { liveIds.contains($0.key) }

        if reduceMotion || size.width < 80 || size.height < 100 {
            return placements.map { p in
                let seat = CGPoint(x: p.deskCenter.x, y: p.deskCenter.y + 10)
                agents[p.worker.id] = Agent(
                    pos: seat,
                    seatPos: seat,
                    facingLeft: false,
                    phase: .seated(until: time + 4),
                    spotTag: nil
                )
                return WalkWorkerPose(worker: p.worker, point: seat, moving: false, facingLeft: false)
            }
        }

        let bounds = WalkLayout.walkableBounds(for: size)
        let allDeskRects = placements.map { WalkLayout.deskRect(at: $0.deskCenter) }
        let baseObstacles = floorPlan.wallRects + decorScene.solidRects + extraObstacles
        let spots = collectSpots(placements: placements, decorScene: decorScene, floorPlan: floorPlan, size: size, bounds: bounds, obstacles: baseObstacles + allDeskRects, extraSpots: extraSpots)

        var poses: [WalkWorkerPose] = []
        let walkSpeed: CGFloat = 44

        for (index, p) in placements.enumerated() {
            let seat = CGPoint(x: p.deskCenter.x, y: p.deskCenter.y + 10)
            let id = p.worker.id

            if var existing = agents[id] {
                if hypot(existing.seatPos.x - seat.x, existing.seatPos.y - seat.y) > 20 {
                    existing.seatPos = seat
                    existing.pos = seat
                    existing.phase = .seated(until: time + initialDelay(index: index))
                    existing.spotTag = nil
                } else {
                    existing.seatPos = seat
                }
                agents[id] = existing
            } else {
                agents[id] = Agent(
                    pos: seat,
                    seatPos: seat,
                    facingLeft: false,
                    phase: .seated(until: time + initialDelay(index: index)),
                    spotTag: nil
                )
            }

            guard var agent = agents[id] else { continue }

            // Busy workers stay seated at their desk with typing animation & screen glow
            if p.worker.state == .working {
                agent.pos = seat
                agent.facingLeft = false
                agent.spotTag = nil
                agent.phase = .seated(until: time + 4.5 + Double(index % 3))
                agents[id] = agent
                poses.append(WalkWorkerPose(worker: p.worker, point: seat, moving: false, facingLeft: false))
                continue
            }

            // Exclude worker's own desk only when very near their seat so sitting/standing stays smooth
            let nearOwnSeat = hypot(agent.pos.x - seat.x, agent.pos.y - seat.y) < 16
            let workerObstacles = nearOwnSeat
                ? baseObstacles + placements.enumerated().filter { $0.offset != index }.map { WalkLayout.deskRect(at: $0.element.deskCenter) }
                : baseObstacles + allDeskRects

            var isMoving = false

            switch agent.phase {
            case .seated(let until):
                agent.pos = seat
                agent.facingLeft = false
                if time >= until, !spots.isEmpty {
                    let claimed = Set(agents.values.compactMap(\.spotTag))
                    let available = spots.filter { spot in
                        !claimed.contains(spot.tag) && hypot(spot.point.x - seat.x, spot.point.y - seat.y) > 24
                    }
                    if let choice = pickSpot(from: available.isEmpty ? spots : available, index: index, time: time) {
                        let startExit = CGPoint(x: seat.x, y: min(bounds.maxY, seat.y + 8))
                        var path = WalkLayout.waypoints(from: startExit, to: choice.point, in: floorPlan)
                        if hypot(startExit.x - seat.x, startExit.y - seat.y) > 2 {
                            path.insert(startExit, at: 0)
                        }
                        agent.spotTag = choice.tag
                        agent.phase = .walkingToSpot(waypoints: path, pauseDuration: 2.8 + Double((stepCounter + index) % 3) * 0.9, stuckTime: 0)
                        stepCounter += 1
                        isMoving = true
                    } else {
                        agent.phase = .seated(until: time + 5.0)
                    }
                }

            case .walkingToSpot(var waypoints, let pauseDuration, var stuckTime):
                if let wp = waypoints.first {
                    let res = advance(from: agent.pos, toward: wp, speed: walkSpeed, dt: dt, bounds: bounds, obstacles: workerObstacles)
                    agent.pos = res.next
                    if let left = res.facingLeft { agent.facingLeft = left }
                    if res.arrived {
                        waypoints.removeFirst()
                    }
                    stuckTime = res.moved < 0.25 ? (stuckTime + TimeInterval(dt)) : 0
                    if waypoints.isEmpty || stuckTime > 1.3 {
                        agent.phase = .pausingAtSpot(until: time + pauseDuration)
                    } else {
                        agent.phase = .walkingToSpot(waypoints: waypoints, pauseDuration: pauseDuration, stuckTime: stuckTime)
                        isMoving = true
                    }
                } else {
                    agent.phase = .pausingAtSpot(until: time + pauseDuration)
                }

            case .pausingAtSpot(let until):
                if time >= until {
                    let returnEntry = CGPoint(x: seat.x, y: min(bounds.maxY, seat.y + 8))
                    var path = WalkLayout.waypoints(from: agent.pos, to: returnEntry, in: floorPlan)
                    path.append(seat)
                    agent.spotTag = nil
                    agent.phase = .walkingBack(waypoints: path, stuckTime: 0)
                    isMoving = true
                }

            case .walkingBack(var waypoints, var stuckTime):
                if let wp = waypoints.first {
                    let returnObstacles = waypoints.count == 1
                        ? baseObstacles + placements.enumerated().filter { $0.offset != index }.map { WalkLayout.deskRect(at: $0.element.deskCenter) }
                        : workerObstacles
                    let res = advance(from: agent.pos, toward: wp, speed: walkSpeed, dt: dt, bounds: bounds, obstacles: returnObstacles)
                    agent.pos = res.next
                    if let left = res.facingLeft { agent.facingLeft = left }
                    if res.arrived {
                        waypoints.removeFirst()
                    }
                    stuckTime = res.moved < 0.25 ? (stuckTime + TimeInterval(dt)) : 0
                    if waypoints.isEmpty || stuckTime > 1.6 {
                        agent.pos = seat
                        agent.facingLeft = false
                        agent.phase = .seated(until: time + 6.0 + Double((stepCounter + index) % 5) * 1.4)
                        stepCounter += 1
                    } else {
                        agent.phase = .walkingBack(waypoints: waypoints, stuckTime: stuckTime)
                        isMoving = true
                    }
                } else {
                    agent.pos = seat
                    agent.facingLeft = false
                    agent.phase = .seated(until: time + 7.0)
                }
            }

            agents[id] = agent
            poses.append(WalkWorkerPose(worker: p.worker, point: agent.pos, moving: isMoving, facingLeft: agent.facingLeft))
        }

        return poses
    }

    private struct Spot {
        let tag: String
        let point: CGPoint
    }

    private func initialDelay(index: Int) -> TimeInterval {
        2.0 + Double((index * 7) % 5) * 1.1
    }

    private func pickSpot(from spots: [Spot], index: Int, time: TimeInterval) -> Spot? {
        guard !spots.isEmpty else { return nil }
        let pickIdx = (Int(time * 3) + index * 3 + stepCounter) % spots.count
        return spots[abs(pickIdx)]
    }

    private func advance(
        from start: CGPoint,
        toward target: CGPoint,
        speed: CGFloat,
        dt: CGFloat,
        bounds: CGRect,
        obstacles: [CGRect]
    ) -> (next: CGPoint, arrived: Bool, moved: CGFloat, facingLeft: Bool?) {
        let dx = target.x - start.x
        let dy = target.y - start.y
        let dist = hypot(dx, dy)
        if dist <= 3.5 {
            return (target, true, dist, nil)
        }
        let stepDist = min(dist, speed * dt)
        let delta = CGPoint(x: (dx / dist) * stepDist, y: (dy / dist) * stepDist)
        let next = WalkLayout.moveWithCollision(from: start, delta: delta, bounds: bounds, obstacles: obstacles)
        let moved = hypot(next.x - start.x, next.y - start.y)
        let face: Bool? = abs(dx) > 0.5 ? (dx < 0) : nil
        return (next, hypot(target.x - next.x, target.y - next.y) <= 3.5, moved, face)
    }

    private func collectSpots(
        placements: [WalkWorkerPlacement],
        decorScene: DecorScene,
        floorPlan: WalkFloorPlan,
        size: CGSize,
        bounds: CGRect,
        obstacles: [CGRect],
        extraSpots: [(String, CGPoint)] = []
    ) -> [Spot] {
        var spots: [Spot] = []

        func addValid(_ tag: String, _ raw: CGPoint) {
            let pt = WalkLayout.resolveOutOfObstacles(raw, bounds: bounds, obstacles: obstacles)
            guard !WalkLayout.collidesWithDesks(at: pt, deskRects: obstacles) else { return }
            spots.append(Spot(tag: tag, point: pt))
        }

        for (i, prop) in decorScene.props.enumerated() {
            let r = prop.rect
            switch prop.kind {
            case .waterCooler:
                addValid("cooler-\(i)", CGPoint(x: r.midX, y: r.maxY + 9))
            case .coffeeMachine:
                addValid("coffee-\(i)", CGPoint(x: r.midX, y: r.maxY + 9))
            case .bookshelf:
                addValid("shelf-\(i)", CGPoint(x: r.midX, y: r.maxY + 9))
            default:
                break
            }
        }

        // Coworker desk visit spots
        for (i, p) in placements.enumerated() {
            addValid("desk-\(p.worker.id)", CGPoint(x: p.deskCenter.x + (i % 2 == 0 ? 26 : -26), y: p.deskCenter.y + 18))
        }

        for (tag, pt) in extraSpots {
            addValid(tag, pt)
        }

        return spots
    }
}

// MARK: - Rich Studio Floor Fill (Pods, Kitchen Island, Meeting Nook, Lounge, Wall Plants)

enum StudioRugKind {
    case elevatorPath
    case deskCluster
    case kitchen
    case lounge
    case meeting
    case game
}

struct StudioRug {
    let rect: CGRect
    let kind: StudioRugKind
}

enum StudioPropKind {
    case emptyDesk(seed: Int)
    case kitchenIsland
    case meetingNook
    case sofaLounge
    case bookshelf
    case floorLamp
    case waterCooler
    case whiteboard
    case printer
    case pingPongTable
    case arcadeCabinet(variant: Int)
    case armchair(colorIndex: Int)
    case wallPlant(variant: Int)
}

struct StudioProp {
    let kind: StudioPropKind
    let rect: CGRect
    let solid: Bool
}

struct StudioFillScene {
    let rugs: [StudioRug]
    let props: [StudioProp]
    let solidRects: [CGRect]
    let strollSpots: [(String, CGPoint)]
}

enum StudioFillBuilder {
    static func build(
        roomId: String,
        floorPlan: WalkFloorPlan,
        placements: [WalkWorkerPlacement],
        decorSolids: [CGRect],
        size: CGSize,
        hasPrevRoom: Bool,
        hasNextRoom: Bool
    ) -> StudioFillScene {
        guard size.width > 120, size.height > 140 else {
            return StudioFillScene(rugs: [], props: [], solidRects: [], strollSpots: [])
        }

        // Deterministic per-room seed
        var hash = roomId.unicodeScalars.reduce(UInt64(14695981039346656037)) {
            ($0 ^ UInt64($1.value)) &* 1099511628211
        }
        func nextSeed() -> Int {
            hash = hash &* 6364136223846793005 &+ 1442695040888963407
            return Int((hash >> 16) & 0x7FFF)
        }
        let flipLayout = (nextSeed() % 2) == 1

        var rugs: [StudioRug] = []
        var props: [StudioProp] = []
        var solids: [CGRect] = []
        var strollSpots: [(String, CGPoint)] = []

        // Keep-clear regions: worker desks, zone doors, room-switch doors, elevator entry, decor solids
        var keepClear: [CGRect] = placements.map {
            CGRect(x: $0.deskCenter.x - 34, y: $0.deskCenter.y - 26, width: 68, height: 60)
        }
        for z in floorPlan.zones {
            let doorY = z.doorEdge == .bottom ? z.rect.maxY - 52 : z.rect.minY - 4
            keepClear.append(CGRect(x: z.doorMidX - 38, y: doorY, width: 76, height: 60))
        }
        let corr = floorPlan.corridorRect
        if hasPrevRoom {
            keepClear.append(CGRect(x: 0, y: corr.minY - 8, width: 54, height: corr.height + 16))
        }
        if hasNextRoom {
            keepClear.append(CGRect(x: size.width - 54, y: corr.minY - 8, width: 54, height: corr.height + 16))
        }
        keepClear.append(CGRect(x: size.width - 84, y: size.height - 56, width: 84, height: 56))
        for r in decorSolids {
            keepClear.append(r.insetBy(dx: -8, dy: -8))
        }

        // 1. Carpet path from bottom-right elevator door to the corridor / floor center
        let elevDoorX = hasNextRoom ? (size.width - 98) : (size.width - 38)
        if size.height - 30 > corr.maxY + 4 {
            let pathX = max(corr.minX + 20, elevDoorX)
            let pathTop = corr.midY - 8
            let pathH = max(18, (size.height - 14) - pathTop)
            rugs.append(StudioRug(rect: CGRect(x: pathX, y: pathTop, width: 22, height: pathH), kind: .elevatorPath))
            let horizW = max(24, (pathX + 22) - max(corr.minX + 24, size.width * 0.5))
            rugs.append(StudioRug(rect: CGRect(x: pathX + 22 - horizW, y: pathTop, width: horizW, height: 16), kind: .elevatorPath))
        } else {
            let pathW = min(130, max(36, size.width * 0.20))
            rugs.append(StudioRug(rect: CGRect(x: max(18, elevDoorX - pathW + 4), y: size.height - 21, width: pathW, height: 12), kind: .elevatorPath))
        }

        func canPlace(_ r: CGRect, inside container: CGRect, margin: CGFloat = 10) -> Bool {
            guard r.width > 0, r.height > 0 else { return false }
            let paddedContainer = container.insetBy(dx: 6, dy: 8)
            guard paddedContainer.contains(r) else { return false }
            let expanded = r.insetBy(dx: -margin, dy: -margin)
            if keepClear.contains(where: { $0.intersects(expanded) }) { return false }
            if solids.contains(where: { $0.intersects(expanded) }) { return false }
            return true
        }

        @discardableResult
        func placeSolid(_ kind: StudioPropKind, _ rect: CGRect, inside container: CGRect, margin: CGFloat = 10) -> Bool {
            guard canPlace(rect, inside: container, margin: margin) else { return false }
            props.append(StudioProp(kind: kind, rect: rect, solid: true))
            solids.append(rect)
            return true
        }

        // Group placements by zone
        var placementsByZone: [String: [WalkWorkerPlacement]] = [:]
        for p in placements {
            placementsByZone[p.zone.id, default: []].append(p)
        }

        for z in floorPlan.zones {
            let inside = z.interiorRect
            let zWorkers = placementsByZone[z.id] ?? []

            // 2. Cluster rug under occupied worker desks at top (keeping worker desks untouched)
            if !zWorkers.isEmpty {
                let minX = (zWorkers.map { $0.deskCenter.x }.min() ?? inside.midX) - 34
                let maxX = (zWorkers.map { $0.deskCenter.x }.max() ?? inside.midX) + 34
                let minY = (zWorkers.map { $0.deskCenter.y }.min() ?? inside.midY) - 24
                let maxY = (zWorkers.map { $0.deskCenter.y }.max() ?? inside.midY) + 24
                let rug = CGRect(
                    x: max(inside.minX + 6, minX),
                    y: max(inside.minY + 14, minY),
                    width: min(inside.width - 12, maxX - minX),
                    height: min(inside.height - 20, maxY - minY)
                )
                if rug.width >= 48, rug.height >= 32 {
                    rugs.append(StudioRug(rect: rug, kind: .deskCluster))
                }
            }

            let wallInset: CGFloat = 12
            let topWorkClearY = max(inside.minY + 72, (zWorkers.map { $0.deskCenter.y }.max() ?? inside.minY + 34) + 36)

            // 3. Coffee break island
            if inside.width >= 165 && inside.height >= 120 {
                let kitchenOnLeft = !flipLayout
                let islandW: CGFloat = min(92, max(68, inside.width * 0.14))
                let islandH: CGFloat = 34
                let kx: CGFloat = kitchenOnLeft
                    ? inside.minX + wallInset
                    : max(inside.minX + wallInset, inside.maxX - islandW - wallInset - 26)
                let ky = round(max(topWorkClearY, inside.maxY - islandH - 18))
                let islandRect = CGRect(x: kx, y: ky, width: islandW, height: islandH)
                if placeSolid(.kitchenIsland, islandRect, inside: inside, margin: 8) {
                    let kRug = islandRect.insetBy(dx: -10, dy: -8).intersection(inside.insetBy(dx: 4, dy: 4))
                    if kRug.width >= 40, kRug.height >= 28 {
                        rugs.append(StudioRug(rect: kRug, kind: .kitchen))
                    }
                    strollSpots.append(("island-\(z.department)", CGPoint(x: islandRect.midX, y: max(inside.minY + 18, islandRect.minY - 12))))
                }
            }

            // 4. Library corner (bookshelves only)
            if inside.width >= 165 && inside.height >= 120 {
                let libOnRight = !flipLayout
                let shelfW: CGFloat = 36
                let shelfH: CGFloat = 26
                let groupW = shelfW * 2 + 6
                let lx: CGFloat = libOnRight
                    ? inside.maxX - wallInset - groupW
                    : inside.minX + wallInset
                let firstY = inside.maxY - shelfH - 18
                let lastY = inside.minY + 10
                for ly in stride(from: firstY, through: lastY, by: -10) {
                    let shelf1 = CGRect(x: lx, y: ly, width: shelfW, height: shelfH)
                    let shelf2 = CGRect(x: lx + shelfW + 6, y: ly, width: shelfW, height: shelfH)
                    guard canPlace(shelf1, inside: inside, margin: 8),
                          canPlace(shelf2, inside: inside, margin: 0) else { continue }
                    guard placeSolid(.bookshelf, shelf1, inside: inside, margin: 8),
                          placeSolid(.bookshelf, shelf2, inside: inside, margin: 0) else { break }
                    let libRug = CGRect(x: lx - 6, y: ly - 6, width: groupW + 12, height: shelfH + 12).intersection(inside.insetBy(dx: 4, dy: 4))
                    if libRug.width >= 36, libRug.height >= 24 {
                        rugs.append(StudioRug(rect: libRug, kind: .lounge))
                    }
                    strollSpots.append(("library-\(z.department)", CGPoint(x: shelf1.midX, y: max(inside.minY + 18, shelf1.minY - 12))))
                    break
                }
            }
        }

        return StudioFillScene(rugs: rugs, props: props, solidRects: solids, strollSpots: strollSpots)
    }

    private static func appendPodRug(for points: [CGPoint], into rugs: inout [StudioRug]) {
        guard !points.isEmpty else { return }
        let minX = (points.map(\.x).min() ?? 0) - 34
        let maxX = (points.map(\.x).max() ?? 0) + 34
        let minY = (points.map(\.y).min() ?? 0) - 26
        let maxY = (points.map(\.y).max() ?? 0) + 22
        rugs.append(StudioRug(
            rect: CGRect(x: minX, y: minY, width: max(68, maxX - minX), height: max(48, maxY - minY)),
            kind: .deskCluster
        ))
    }
}

extension WalkAroundRenderer {
    static func drawStudioRugs(in ctx: inout GraphicsContext, fill: StudioFillScene) {
        for rug in fill.rugs {
            let r = rug.rect
            switch rug.kind {
            case .elevatorPath:
                ctx.fill(Path(r), with: .color(PixelTheme.roomMeeting.opacity(0.65)))
                ctx.stroke(Path(r), with: .color(PixelTheme.border), lineWidth: 1.5)
                ctx.stroke(Path(r.insetBy(dx: 3, dy: 3)), with: .color(PixelTheme.surface.opacity(0.75)), lineWidth: 1)
            case .deskCluster:
                ctx.fill(Path(r), with: .color(PixelTheme.surface.opacity(0.32)))
                ctx.stroke(Path(r), with: .color(PixelTheme.border.opacity(0.55)), lineWidth: 1.5)
                ctx.stroke(Path(r.insetBy(dx: 3, dy: 3)), with: .color(PixelTheme.sky.opacity(0.28)), lineWidth: 1)
            case .kitchen:
                ctx.fill(Path(r), with: .color(PixelTheme.surface.opacity(0.82)))
                let step: CGFloat = 14
                var row = 0
                var y = r.minY
                while y < r.maxY {
                    var col = 0
                    var x = r.minX
                    while x < r.maxX {
                        if (row + col) % 2 == 0 {
                            let tile = CGRect(x: x, y: y, width: min(step, r.maxX - x), height: min(step, r.maxY - y))
                            ctx.fill(Path(tile), with: .color(PixelTheme.sky.opacity(0.22)))
                        }
                        x += step
                        col += 1
                    }
                    y += step
                    row += 1
                }
                ctx.stroke(Path(r), with: .color(PixelTheme.border), lineWidth: 1.5)
            case .lounge:
                ctx.fill(Path(r), with: .color(PixelTheme.roomHR.opacity(0.55)))
                ctx.stroke(Path(r), with: .color(PixelTheme.border), lineWidth: 1.5)
                ctx.stroke(Path(r.insetBy(dx: 4, dy: 4)), with: .color(PixelTheme.coral.opacity(0.65)), lineWidth: 1)
            case .meeting:
                ctx.fill(Path(r), with: .color(PixelTheme.roomMeeting.opacity(0.50)))
                ctx.stroke(Path(r), with: .color(PixelTheme.border), lineWidth: 1.5)
                ctx.stroke(Path(r.insetBy(dx: 4, dy: 4)), with: .color(PixelTheme.surface.opacity(0.75)), lineWidth: 1)
            case .game:
                ctx.fill(Path(r), with: .color(PixelTheme.lavender.opacity(0.32)))
                ctx.stroke(Path(r), with: .color(PixelTheme.border), lineWidth: 1.5)
                ctx.stroke(Path(r.insetBy(dx: 4, dy: 4)), with: .color(PixelTheme.gold.opacity(0.75)), lineWidth: 1)
            }
        }
    }

    static func drawStudioFillProps(in ctx: inout GraphicsContext, fill: StudioFillScene, time: TimeInterval, reduceMotion: Bool) {
        for prop in fill.props {
            drawStudioProp(prop, in: &ctx, time: time, reduceMotion: reduceMotion)
        }
    }

    private static func drawStudioProp(_ prop: StudioProp, in ctx: inout GraphicsContext, time: TimeInterval, reduceMotion: Bool) {
        let r = prop.rect
        let ink = PixelTheme.border

        switch prop.kind {
        case .emptyDesk(let seed):
            let cx = r.midX
            let cy = r.midY + 1
            // Office chair behind/below desk (scaled ~20% smaller)
            let chair = CGRect(x: cx - 6.5, y: cy + 7, width: 13, height: 8)
            ctx.fill(Path(chair), with: .color(PixelTheme.street))
            ctx.fill(Path(CGRect(x: chair.minX + 2, y: chair.minY + 1.5, width: 9, height: 4)), with: .color(PixelTheme.sky.opacity(0.65)))
            ctx.stroke(Path(chair), with: .color(ink), lineWidth: 1.5)

            // Desk body
            let deskRect = CGRect(x: cx - 20, y: cy - 8, width: 40, height: 15)
            ctx.fill(Path(deskRect), with: .color(PixelTheme.woodDark))
            ctx.fill(Path(CGRect(x: cx - 18, y: cy - 6, width: 36, height: 4)), with: .color(PixelTheme.wood))
            ctx.stroke(Path(deskRect), with: .color(ink), lineWidth: 1.5)

            // Keyboard + papers or mug per seed
            let kbRect = CGRect(x: cx - 6, y: cy - 5, width: 12, height: 3.5)
            ctx.fill(Path(kbRect), with: .color(PixelTheme.surfaceHover))
            ctx.stroke(Path(kbRect), with: .color(ink), lineWidth: 1)
            if seed % 2 == 0 {
                let paper = CGRect(x: cx - 16, y: cy - 6, width: 7, height: 5)
                ctx.fill(Path(paper), with: .color(PixelTheme.surface))
                ctx.stroke(Path(paper), with: .color(ink), lineWidth: 1)
            }
            if seed % 3 != 0 {
                let mug = CGRect(x: cx + 10, y: cy - 6, width: 4.5, height: 4.5)
                ctx.fill(Path(mug), with: .color(seed % 2 == 0 ? PixelTheme.coral : PixelTheme.gold))
                ctx.stroke(Path(mug), with: .color(ink), lineWidth: 1)
            }

            // Standby monitor
            let monRect = CGRect(x: cx - 8, y: cy - 19, width: 16, height: 11)
            ctx.fill(Path(monRect), with: .color(PixelTheme.surface))
            ctx.stroke(Path(monRect), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(monRect.insetBy(dx: 2, dy: 2)), with: .color(PixelTheme.glass))
            ctx.fill(Path(CGRect(x: monRect.minX + 3, y: monRect.minY + 4, width: 6, height: 1.5)), with: .color(PixelTheme.sky.opacity(0.65)))

        case .kitchenIsland:
            // Barstools along front
            let stoolCount = max(2, Int(r.width / 34))
            let step = r.width / CGFloat(stoolCount + 1)
            for i in 1...stoolCount {
                let sx = round(r.minX + step * CGFloat(i) - 5)
                let stool = CGRect(x: sx, y: r.maxY + 2, width: 10, height: 7)
                ctx.fill(Path(stool), with: .color(i % 2 == 0 ? PixelTheme.gold : PixelTheme.coral))
                ctx.stroke(Path(stool), with: .color(ink), lineWidth: 1.5)
            }

            // Island counter
            ctx.fill(Path(r), with: .color(PixelTheme.woodDark))
            ctx.fill(Path(CGRect(x: r.minX + 2, y: r.minY + 2, width: r.width - 4, height: r.height - 10)), with: .color(PixelTheme.surfaceHover))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.75)

            // Espresso machine on left of counter
            let machine = CGRect(x: r.minX + 6, y: r.minY + 4, width: 16, height: 14)
            ctx.fill(Path(machine), with: .color(PixelTheme.coral))
            ctx.stroke(Path(machine), with: .color(ink), lineWidth: 1.25)
            ctx.fill(Path(CGRect(x: machine.minX + 3, y: machine.minY + 3, width: 10, height: 5)), with: .color(PixelTheme.surface))
            if !reduceMotion && Int(time * 3) % 2 == 0 {
                ctx.fill(Path(CGRect(x: machine.midX - 1, y: machine.minY - 3, width: 2.5, height: 2.5)), with: .color(PixelTheme.surface))
            }

            // Sink basin + faucet
            let sink = CGRect(x: r.midX - 8, y: r.minY + 6, width: 16, height: 10)
            ctx.fill(Path(sink), with: .color(PixelTheme.glass))
            ctx.stroke(Path(sink), with: .color(ink), lineWidth: 1.25)
            ctx.fill(Path(CGRect(x: sink.midX - 1.5, y: sink.minY - 2.5, width: 3, height: 3)), with: .color(PixelTheme.street))

            // Snack tray / fruit bowl on right
            let tray = CGRect(x: r.maxX - 22, y: r.minY + 5, width: 16, height: 11)
            ctx.fill(Path(tray), with: .color(PixelTheme.roomHR))
            ctx.stroke(Path(tray), with: .color(ink), lineWidth: 1.25)
            ctx.fill(Path(CGRect(x: tray.minX + 2.5, y: tray.minY + 3, width: 4, height: 4)), with: .color(PixelTheme.plant))
            ctx.fill(Path(CGRect(x: tray.minX + 8.5, y: tray.minY + 4, width: 4, height: 4)), with: .color(PixelTheme.coral))

        case .meetingNook:
            // 4 chairs around table
            let cW: CGFloat = 11, cH: CGFloat = 9
            let chairs = [
                CGRect(x: r.minX - cW - 3, y: r.midY - cH * 0.5, width: cW, height: cH),
                CGRect(x: r.maxX + 3, y: r.midY - cH * 0.5, width: cW, height: cH),
                CGRect(x: r.midX - cW * 0.5, y: r.minY - cH - 3, width: cW, height: cH),
                CGRect(x: r.midX - cW * 0.5, y: r.maxY + 3, width: cW, height: cH)
            ]
            for c in chairs {
                ctx.fill(Path(c), with: .color(PixelTheme.sky.opacity(0.85)))
                ctx.stroke(Path(c), with: .color(ink), lineWidth: 1.5)
            }
            // Meeting table
            ctx.fill(Path(r), with: .color(PixelTheme.woodDark))
            ctx.fill(Path(CGRect(x: r.minX + 2, y: r.minY + 2, width: r.width - 4, height: r.height - 6)), with: .color(PixelTheme.wood))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.75)
            let paper = CGRect(x: r.midX - 8, y: r.midY - 5, width: 13, height: 8)
            ctx.fill(Path(paper), with: .color(PixelTheme.surface))
            ctx.stroke(Path(paper), with: .color(ink), lineWidth: 1)
            ctx.fill(Path(CGRect(x: paper.minX + 2, y: paper.minY + 2.5, width: 8, height: 1.5)), with: .color(PixelTheme.sky))
            ctx.fill(Path(CGRect(x: r.minX + 6, y: r.midY - 3, width: 4, height: 4)), with: .color(PixelTheme.coral))

        case .sofaLounge:
            // Backrest + cushions + armrests
            ctx.fill(Path(r), with: .color(PixelTheme.coral))
            ctx.fill(Path(CGRect(x: r.minX + 4, y: r.minY + 3, width: r.width - 8, height: 6)), with: .color(Color(hex: 0xD94836)))
            ctx.fill(Path(CGRect(x: r.minX, y: r.minY + 4, width: 6, height: r.height - 4)), with: .color(Color(hex: 0xD94836)))
            ctx.fill(Path(CGRect(x: r.maxX - 6, y: r.minY + 4, width: 6, height: r.height - 4)), with: .color(Color(hex: 0xD94836)))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 2)
            ctx.fill(Path(CGRect(x: r.midX - 0.5, y: r.minY + 9, width: 1, height: r.height - 10)), with: .color(ink.opacity(0.6)))

            // Coffee table right in front of sofa
            let table = CGRect(x: r.minX + 10, y: r.maxY + 8, width: max(28, r.width - 20), height: 16)
            ctx.fill(Path(table), with: .color(PixelTheme.woodDark))
            ctx.fill(Path(CGRect(x: table.minX + 2, y: table.minY + 2, width: table.width - 4, height: table.height - 5)), with: .color(PixelTheme.wood))
            ctx.stroke(Path(table), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: table.minX + 6, y: table.minY + 4, width: 10, height: 6)), with: .color(PixelTheme.surface))
            ctx.fill(Path(CGRect(x: table.maxX - 11, y: table.minY + 4, width: 5, height: 5)), with: .color(PixelTheme.gold))

        case .bookshelf:
            ctx.fill(Path(r), with: .color(PixelTheme.woodDark))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 2)
            ctx.fill(Path(CGRect(x: r.minX + 2, y: r.midY, width: r.width - 4, height: 3)), with: .color(PixelTheme.wood))
            let colors = [PixelTheme.coral, PixelTheme.mint, PixelTheme.sky, PixelTheme.gold, PixelTheme.lavender]
            let count = max(3, Int((r.width - 8) / 6))
            for i in 0..<count {
                let bx = r.minX + 4 + CGFloat(i) * 6
                ctx.fill(Path(CGRect(x: bx, y: r.minY + 4, width: 4.5, height: r.height * 0.34)), with: .color(colors[i % colors.count]))
                ctx.fill(Path(CGRect(x: bx, y: r.midY + 4, width: 4.5, height: r.height * 0.32)), with: .color(colors[(i + 2) % colors.count]))
            }

        case .floorLamp:
            ctx.fill(Path(CGRect(x: r.minX - 4, y: r.minY - 3, width: r.width + 8, height: 14)), with: .color(PixelTheme.gold.opacity(0.24)))
            ctx.fill(Path(CGRect(x: r.midX - 1.5, y: r.minY + 10, width: 3, height: r.height - 14)), with: .color(ink))
            ctx.fill(Path(CGRect(x: r.minX + 2, y: r.maxY - 4, width: r.width - 4, height: 4)), with: .color(PixelTheme.woodDark))
            let shade = CGRect(x: r.minX, y: r.minY, width: r.width, height: 10)
            ctx.fill(Path(shade), with: .color(PixelTheme.gold))
            ctx.stroke(Path(shade), with: .color(ink), lineWidth: 1.5)

        case .waterCooler:
            let jug = CGRect(x: r.minX + 3, y: r.minY, width: r.width - 6, height: 12)
            let body = CGRect(x: r.minX, y: r.minY + 11, width: r.width, height: r.height - 11)
            ctx.fill(Path(jug), with: .color(PixelTheme.worldSky))
            ctx.stroke(Path(jug), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(body), with: .color(PixelTheme.surface))
            ctx.stroke(Path(body), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(CGRect(x: body.minX + 4, y: body.minY + 4, width: 4, height: 4)), with: .color(PixelTheme.sky))
            ctx.fill(Path(CGRect(x: body.maxX - 8, y: body.minY + 4, width: 4, height: 4)), with: .color(PixelTheme.coral))

        case .whiteboard:
            // Standing legs + crisp whiteboard with chart
            ctx.fill(Path(CGRect(x: r.minX + 5, y: r.maxY - 5, width: 3, height: 5)), with: .color(ink))
            ctx.fill(Path(CGRect(x: r.maxX - 8, y: r.maxY - 5, width: 3, height: 5)), with: .color(ink))
            let board = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height - 4)
            ctx.fill(Path(board), with: .color(PixelTheme.surface))
            ctx.stroke(Path(board), with: .color(ink), lineWidth: 2)
            ctx.fill(Path(CGRect(x: board.minX + 4, y: board.minY + 4, width: board.width * 0.45, height: 2)), with: .color(PixelTheme.sky))
            ctx.fill(Path(CGRect(x: board.minX + 4, y: board.minY + 8, width: board.width * 0.68, height: 2)), with: .color(PixelTheme.coral))
            ctx.fill(Path(CGRect(x: board.minX + 4, y: board.minY + 12, width: board.width * 0.35, height: 2)), with: .color(PixelTheme.mint))

        case .printer:
            // Stand + office printer + output sheet + green LED
            let stand = CGRect(x: r.minX + 2, y: r.maxY - 12, width: r.width - 4, height: 12)
            ctx.fill(Path(stand), with: .color(PixelTheme.woodDark))
            ctx.stroke(Path(stand), with: .color(ink), lineWidth: 1.5)
            let body = CGRect(x: r.minX, y: r.minY + 4, width: r.width, height: r.height - 14)
            ctx.fill(Path(body), with: .color(PixelTheme.surface))
            ctx.stroke(Path(body), with: .color(ink), lineWidth: 2)
            // Top paper tray + printed sheet
            let paper = CGRect(x: r.midX - 8, y: r.minY, width: 16, height: 6)
            ctx.fill(Path(paper), with: .color(PixelTheme.surfaceHover))
            ctx.stroke(Path(paper), with: .color(ink), lineWidth: 1)
            ctx.fill(Path(CGRect(x: body.minX + 4, y: body.minY + 5, width: 12, height: 4)), with: .color(ink))
            let ledOn = reduceMotion || Int(time * 2) % 2 == 0
            ctx.fill(Path(CGRect(x: body.maxX - 7, y: body.minY + 4, width: 3, height: 3)), with: .color(ledOn ? PixelTheme.mint : PixelTheme.gold))

        case .pingPongTable:
            // Table legs + green ping-pong top + white court line + net + paddles
            ctx.fill(Path(CGRect(x: r.minX + 6, y: r.maxY - 4, width: 4, height: 4)), with: .color(ink))
            ctx.fill(Path(CGRect(x: r.maxX - 10, y: r.maxY - 4, width: 4, height: 4)), with: .color(ink))
            let top = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height - 3)
            ctx.fill(Path(top), with: .color(PixelTheme.plant))
            ctx.stroke(Path(top), with: .color(PixelTheme.surface), lineWidth: 1.5)
            ctx.stroke(Path(top), with: .color(ink), lineWidth: 2)
            ctx.fill(Path(CGRect(x: top.minX + 2, y: top.midY - 0.75, width: top.width - 4, height: 1.5)), with: .color(PixelTheme.surface.opacity(0.85)))
            // Center net
            ctx.fill(Path(CGRect(x: top.midX - 1.5, y: top.minY - 2, width: 3, height: top.height + 4)), with: .color(PixelTheme.surface))
            ctx.stroke(Path(CGRect(x: top.midX - 1.5, y: top.minY - 2, width: 3, height: top.height + 4)), with: .color(ink), lineWidth: 1)
            // Paddles + ball
            ctx.fill(Path(CGRect(x: top.minX + 8, y: top.midY - 4, width: 6, height: 6)), with: .color(PixelTheme.coral))
            ctx.fill(Path(CGRect(x: top.maxX - 14, y: top.midY - 2, width: 6, height: 6)), with: .color(PixelTheme.sky))
            let ballShift: CGFloat = (!reduceMotion && Int(time * 3) % 2 == 0) ? 10 : -10
            ctx.fill(Path(CGRect(x: top.midX + ballShift - 2, y: top.midY - 3, width: 4, height: 4)), with: .color(PixelTheme.gold))

        case .arcadeCabinet(let variant):
            let bodyColor = variant == 0 ? PixelTheme.coral : PixelTheme.sky
            ctx.fill(Path(r), with: .color(bodyColor))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 2)
            // Marquee header + CRT screen + joystick deck
            let marquee = CGRect(x: r.minX + 3, y: r.minY + 3, width: r.width - 6, height: 5)
            ctx.fill(Path(marquee), with: .color(PixelTheme.gold))
            ctx.stroke(Path(marquee), with: .color(ink), lineWidth: 1)
            let screen = CGRect(x: r.minX + 3, y: r.minY + 10, width: r.width - 6, height: 11)
            ctx.fill(Path(screen), with: .color(ink))
            let glow = (!reduceMotion && (Int(time * 4) + variant) % 2 == 0) ? PixelTheme.mint : PixelTheme.gold
            ctx.fill(Path(CGRect(x: screen.minX + 3, y: screen.minY + 3, width: 4, height: 4)), with: .color(glow))
            ctx.fill(Path(CGRect(x: screen.maxX - 7, y: screen.minY + 5, width: 4, height: 3)), with: .color(PixelTheme.crimson))
            // Joystick & buttons
            let deck = CGRect(x: r.minX + 2, y: r.maxY - 10, width: r.width - 4, height: 6)
            ctx.fill(Path(deck), with: .color(PixelTheme.surfaceHover))
            ctx.stroke(Path(deck), with: .color(ink), lineWidth: 1)
            ctx.fill(Path(CGRect(x: deck.minX + 3, y: deck.minY + 1, width: 3, height: 3)), with: .color(PixelTheme.crimson))
            ctx.fill(Path(CGRect(x: deck.maxX - 7, y: deck.minY + 2, width: 2.5, height: 2.5)), with: .color(PixelTheme.mint))

        case .armchair(let colorIndex):
            let seatColor = colorIndex == 0 ? PixelTheme.sky : PixelTheme.gold
            ctx.fill(Path(r), with: .color(seatColor))
            ctx.fill(Path(CGRect(x: r.minX + 3, y: r.minY + 2, width: r.width - 6, height: 5)), with: .color(ink.opacity(0.2)))
            ctx.fill(Path(CGRect(x: r.minX, y: r.minY + 4, width: 4, height: r.height - 4)), with: .color(ink.opacity(0.18)))
            ctx.fill(Path(CGRect(x: r.maxX - 4, y: r.minY + 4, width: 4, height: r.height - 4)), with: .color(ink.opacity(0.18)))
            ctx.stroke(Path(r), with: .color(ink), lineWidth: 1.5)

        case .wallPlant(let variant):
            let potColor: Color = variant == 0 ? PixelTheme.coral : (variant == 1 ? PixelTheme.gold : PixelTheme.woodDark)
            let pot = CGRect(x: r.minX + 4, y: r.maxY - 10, width: r.width - 8, height: 10)
            ctx.fill(Path(pot), with: .color(potColor))
            ctx.stroke(Path(pot), with: .color(ink), lineWidth: 1.5)
            let leafLow = CGRect(x: r.minX, y: r.minY + 6, width: r.width, height: 11)
            let leafTop = CGRect(x: r.minX + 4, y: r.minY, width: r.width - 8, height: 9)
            ctx.fill(Path(leafLow), with: .color(PixelTheme.plant))
            ctx.stroke(Path(leafLow), with: .color(ink), lineWidth: 1.5)
            ctx.fill(Path(leafTop), with: .color(variant == 1 ? PixelTheme.mint : PixelTheme.plant))
            ctx.stroke(Path(leafTop), with: .color(ink), lineWidth: 1.5)
        }
    }
}

// MARK: - 2.5D (CONTRACT §19) renderer helpers

struct IsoItem {
    let key: CGFloat
    let draw: (inout GraphicsContext) -> Void
}

extension WalkAroundRenderer {
    /// Flat floor-plane part of the zones (call with ctx already concatenated with iso.floorAffine).
    static func drawIsoZonesFlat(in ctx: inout GraphicsContext, floorPlan: WalkFloorPlan, hoveredDepartment: String?) {
        let corr = floorPlan.corridorRect
        if corr.height > 12, corr.width > 24 {
            ctx.fill(Path(corr), with: .color(PixelTheme.woodDark.opacity(0.18)))
        }
        for zone in floorPlan.zones {
            let isHovered = hoveredDepartment == zone.department
            ctx.fill(Path(zone.interiorRect), with: .color(zone.color.opacity(isHovered ? 0.96 : 0.80)))
            drawDepartmentFloorTexture(in: &ctx, interior: zone.interiorRect, department: zone.department)
            let mat: CGRect = zone.doorEdge == .bottom
                ? CGRect(x: zone.doorMinX, y: zone.rect.maxY - 5, width: zone.doorWidth, height: 7)
                : CGRect(x: zone.doorMinX, y: zone.rect.minY, width: zone.doorWidth, height: 11)
            ctx.fill(Path(mat), with: .color(PixelTheme.roomHR.opacity(0.75)))
        }
    }

    /// §20: no heavy partitions. Each department gets a LOW light divider along its back edge only (door gap kept);
    /// the sides are just the floor-colour outline drawn flat.
    static func isoZoneWalls(_ iso: Iso, _ z: WalkDepartmentZone) -> [IsoItem] {
        var out: [IsoItem] = []
        let seg: CGFloat = 16
        let r = z.rect
        var x = r.minX
        while x < r.maxX {
            let wd = min(seg, r.maxX - x)
            let xx = x
            let inDoor = z.doorEdge == .top && xx + wd > z.doorMinX && xx < z.doorMaxX
            if !inDoor {
                out.append(IsoItem(key: Iso.depth(xx + wd * 0.5, r.minY + 3)) { c in
                    iso.box(&c, x: xx, y: r.minY, w: wd, d: 3, h: 7, color: PixelTheme.surface, lineWidth: 1.25, topColor: PixelTheme.surfaceHover)
                })
            }
            x += seg
        }
        return out
    }

    static func drawIsoZoneSign(in ctx: inout GraphicsContext, iso: Iso, zone z: WalkDepartmentZone, hovered: Bool) {
        let label = z.department
        let signW = max(30, CGFloat(label.count) * 6.2 + 10)
        let p = iso.project(z.rect.minX + signW * 0.5 + 8, z.rect.minY, 14)
        let signRect = CGRect(x: p.x - signW * 0.5, y: p.y - 7, width: signW, height: 14)
        ctx.fill(Path(signRect.offsetBy(dx: 1.5, dy: 1.5)), with: .color(PixelTheme.shadow))
        ctx.fill(Path(signRect), with: .color(hovered ? PixelTheme.gold : PixelTheme.surface))
        ctx.stroke(Path(signRect), with: .color(PixelTheme.border), lineWidth: 1.5)
        ctx.draw(Text(label).font(PixelTheme.mono(8.5, weight: .bold)).foregroundColor(PixelTheme.textPrimary),
                 at: CGPoint(x: signRect.midX, y: signRect.midY), anchor: .center)
    }

    /// Room doors: left + right edge doorways (upright frames on the side strips) as painter items.
    static func isoDoorItems(_ iso: Iso, size: CGSize, floorPlan: WalkFloorPlan, prevRoomName: String?, nextRoomName: String?,
                             playerPos: CGPoint, time: TimeInterval, reduceMotion: Bool) -> [IsoItem] {
        var out: [IsoItem] = []
        let cy = WalkLayout.doorY(for: size, floorPlan: floorPlan)
        func doorway(at foot: CGPoint, label: String, arrow: String, near: Bool, _ c: inout GraphicsContext) {
            let frame = CGRect(x: foot.x - 11, y: foot.y - 46, width: 22, height: 46)
            c.fill(Path(frame), with: .color(PixelTheme.woodDark))
            c.stroke(Path(frame), with: .color(PixelTheme.border), lineWidth: 2)
            let door = frame.insetBy(dx: 3.5, dy: 4).offsetBy(dx: 0, dy: 2)
            c.fill(Path(door), with: .color(near ? PixelTheme.gold : PixelTheme.roomHR.opacity(0.9)))
            c.stroke(Path(door), with: .color(PixelTheme.border), lineWidth: 1.5)
            c.fill(Path(CGRect(x: door.maxX - 5, y: door.midY, width: 3, height: 3)), with: .color(PixelTheme.gold))
            c.draw(Text(String(label.prefix(8)).uppercased()).font(PixelTheme.mono(8, weight: .bold)).foregroundColor(PixelTheme.textPrimary),
                   at: CGPoint(x: foot.x, y: frame.minY - 7), anchor: .center)
            c.draw(Text(arrow).font(PixelTheme.mono(9, weight: .heavy)).foregroundColor(near ? PixelTheme.gold : PixelTheme.textPrimary),
                   at: CGPoint(x: foot.x, y: foot.y + 9), anchor: .center)
        }
        if let prev = prevRoomName {
            let trigger = WalkLayout.doorTriggerRect(side: .left, size: size, floorPlan: floorPlan)
            let near = hypot(trigger.midX - playerPos.x, trigger.midY - playerPos.y) < 52
            out.append(IsoItem(key: Iso.depth(2, cy - 24)) { c in
                doorway(at: iso.project(8, cy - 22), label: prev, arrow: "◀", near: near, &c)
            })
        }
        if let next = nextRoomName {
            let trigger = WalkLayout.doorTriggerRect(side: .right, size: size, floorPlan: floorPlan)
            let near = hypot(trigger.midX - playerPos.x, trigger.midY - playerPos.y) < 52
            out.append(IsoItem(key: Iso.depth(size.width - 2, cy - 24)) { c in
                doorway(at: iso.project(size.width - 8, cy - 22), label: next, arrow: "▶", near: near, &c)
            })
        }
        return out
    }

    static func isoElevatorRect(size: CGSize, hasNextRoom: Bool) -> CGRect {
        let elevX: CGFloat = hasNextRoom ? (size.width - 98) : (size.width - 38)
        return CGRect(x: elevX, y: size.height - 26, width: 26, height: 12)
    }

    static func isoElevatorScreenRect(_ iso: Iso, size: CGSize, hasNextRoom: Bool) -> CGRect {
        let r = isoElevatorRect(size: size, hasNextRoom: hasNextRoom)
        let a = iso.project(r.minX, r.maxY, 0)
        let b = iso.project(r.maxX, r.minY, 30)
        return CGRect(x: min(a.x, b.x) - 4, y: min(a.y, b.y) - 4, width: abs(b.x - a.x) + 8, height: abs(b.y - a.y) + 12)
    }

    static func drawIsoElevator(in ctx: inout GraphicsContext, iso: Iso, size: CGSize, hasNextRoom: Bool, playerPos: CGPoint, time: TimeInterval, reduceMotion: Bool) {
        let r = isoElevatorRect(size: size, hasNextRoom: hasNextRoom)
        let near = hypot(r.midX - playerPos.x, r.midY - playerPos.y) < 56
        iso.box(&ctx, rect: r, h: 30, color: Color(hex: 0xD4DCE8), lineWidth: 2)
        let door = iso.polygon([iso.project(r.minX + 3, r.maxY, 22), iso.project(r.maxX - 3, r.maxY, 22), iso.project(r.maxX - 3, r.maxY, 1), iso.project(r.minX + 3, r.maxY, 1)])
        ctx.fill(door, with: .color(Color(hex: 0xA9B6C9)))
        ctx.stroke(door, with: .color(PixelTheme.border), lineWidth: 1.5)
        var seam = Path()
        seam.move(to: iso.project(r.midX, r.maxY, 22)); seam.addLine(to: iso.project(r.midX, r.maxY, 1))
        ctx.stroke(seam, with: .color(PixelTheme.border), lineWidth: 1.5)
        let lampOn = near || (!reduceMotion && Int(time * 2) % 4 == 0)
        let lp = iso.project(r.midX, r.maxY, 26)
        ctx.fill(Path(CGRect(x: lp.x - 2.5, y: lp.y - 2.5, width: 5, height: 5)), with: .color(lampOn ? PixelTheme.gold : PixelTheme.mint))
        ctx.draw(Text("ELEV").font(PixelTheme.mono(6, weight: .bold)).foregroundColor(PixelTheme.border), at: CGPoint(x: lp.x, y: lp.y - 8), anchor: .center)
    }

    /// Floor-plane rugs drawn flat + an ink outline at proper width (call with ctx NOT transformed for the outline pass).
    static func drawIsoRugOutlines(in ctx: inout GraphicsContext, iso: Iso, fill: StudioFillScene) {
        for rug in fill.rugs {
            ctx.stroke(iso.floorPath(rug.rect), with: .color(PixelTheme.border.opacity(0.55)), lineWidth: 1.5)
        }
    }

    static func drawIsoStudioProp(_ prop: StudioProp, in ctx: inout GraphicsContext, iso: Iso, time: TimeInterval, reduceMotion: Bool) {
        let r = prop.rect
        switch prop.kind {
        case .emptyDesk(let seed):
            let cx = r.midX, cy = r.midY + 1
            iso.box(&ctx, x: cx - 6, y: cy + 8, w: 12, d: 8, h: 6, color: PixelTheme.street, lineWidth: 1.5)
            iso.box(&ctx, x: cx - 20, y: cy - 8, w: 40, d: 15, h: 9, color: PixelTheme.woodDark, topColor: PixelTheme.wood)
            iso.box(&ctx, x: cx - 8, y: cy - 7, w: 16, d: 3, h: 11, color: PixelTheme.surface, z: 9, lineWidth: 1.5)
            let f = iso.polygon([iso.project(cx - 6, cy - 4, 18), iso.project(cx + 6, cy - 4, 18), iso.project(cx + 6, cy - 4, 12), iso.project(cx - 6, cy - 4, 12)])
            ctx.fill(f, with: .color(PixelTheme.glass))
            if seed % 3 != 0 { iso.box(&ctx, x: cx + 10, y: cy - 3, w: 4, d: 4, h: 4, color: seed % 2 == 0 ? PixelTheme.coral : PixelTheme.gold, z: 9, lineWidth: 1) }
        case .kitchenIsland:
            let n = max(2, Int(r.width / 34))
            let step = r.width / CGFloat(n + 1)
            for i in 1...n {
                iso.box(&ctx, x: r.minX + step * CGFloat(i) - 5, y: r.maxY + 2, w: 10, d: 7, h: 7, color: i % 2 == 0 ? PixelTheme.gold : PixelTheme.coral, lineWidth: 1.5)
            }
            iso.box(&ctx, rect: r, h: 12, color: PixelTheme.woodDark, topColor: PixelTheme.surfaceHover)
            iso.box(&ctx, x: r.minX + 6, y: r.minY + 4, w: 14, d: 10, h: 9, color: PixelTheme.coral, z: 12, lineWidth: 1.25)
            iso.box(&ctx, x: r.midX - 7, y: r.minY + 6, w: 14, d: 9, h: 1, color: PixelTheme.glass, z: 12, lineWidth: 1)
            iso.box(&ctx, x: r.maxX - 22, y: r.minY + 5, w: 15, d: 10, h: 3, color: PixelTheme.roomHR, z: 12, lineWidth: 1)
        case .meetingNook:
            for c in [CGRect(x: r.minX - 14, y: r.midY - 4.5, width: 11, height: 9), CGRect(x: r.maxX + 3, y: r.midY - 4.5, width: 11, height: 9),
                      CGRect(x: r.midX - 5.5, y: r.minY - 12, width: 11, height: 9), CGRect(x: r.midX - 5.5, y: r.maxY + 3, width: 11, height: 9)] {
                iso.box(&ctx, rect: c, h: 7, color: PixelTheme.sky, lineWidth: 1.5)
            }
            iso.box(&ctx, rect: r, h: 9, color: PixelTheme.woodDark, topColor: PixelTheme.wood)
            iso.box(&ctx, x: r.midX - 8, y: r.midY - 4, w: 13, d: 8, h: 1, color: PixelTheme.surface, z: 9, lineWidth: 1)
        case .sofaLounge:
            iso.box(&ctx, rect: r, h: 10, color: PixelTheme.coral)
            iso.box(&ctx, x: r.minX, y: r.minY, w: r.width, d: max(4, r.height * 0.3), h: 12, color: Color(hex: 0xD94836), z: 10, lineWidth: 1.5)
            iso.box(&ctx, x: r.minX, y: r.minY, w: 6, d: r.height, h: 8, color: Color(hex: 0xD94836), z: 10, lineWidth: 1.5)
            iso.box(&ctx, x: r.maxX - 6, y: r.minY, w: 6, d: r.height, h: 8, color: Color(hex: 0xD94836), z: 10, lineWidth: 1.5)
            iso.box(&ctx, x: r.minX + 10, y: r.maxY + 8, w: max(28, r.width - 20), d: 16, h: 6, color: PixelTheme.woodDark, lineWidth: 1.5, topColor: PixelTheme.wood)
        case .bookshelf:
            iso.box(&ctx, rect: r, h: 30, color: PixelTheme.woodDark)
            let colors = [PixelTheme.coral, PixelTheme.mint, PixelTheme.sky, PixelTheme.gold, PixelTheme.lavender]
            for i in 0..<max(3, Int((r.width - 8) / 6)) {
                iso.box(&ctx, x: r.minX + 4 + CGFloat(i) * 6, y: r.minY + 1, w: 4.5, d: max(2, r.height - 2), h: 6, color: colors[i % 5], z: 30, lineWidth: 1)
            }
        case .floorLamp:
            iso.box(&ctx, x: r.midX - 5, y: r.midY - 5, w: 10, d: 10, h: 3, color: PixelTheme.woodDark, lineWidth: 1.5)
            iso.box(&ctx, x: r.midX - 1.5, y: r.midY - 1.5, w: 3, d: 3, h: 26, color: PixelTheme.border, z: 3, lineWidth: 0)
            iso.box(&ctx, x: r.midX - 6, y: r.midY - 6, w: 12, d: 12, h: 9, color: PixelTheme.gold, z: 27, lineWidth: 1.5)
        case .waterCooler:
            iso.box(&ctx, rect: r, h: 16, color: PixelTheme.surface, lineWidth: 1.5)
            iso.box(&ctx, x: r.minX + 2, y: r.minY + 1.5, w: max(3, r.width - 4), d: max(3, r.height - 3), h: 10, color: PixelTheme.worldSky, z: 16, lineWidth: 1.5)
        case .whiteboard:
            iso.box(&ctx, x: r.minX, y: r.minY, w: r.width, d: 3, h: 20, color: PixelTheme.surface, z: 4, lineWidth: 1.75)
            let l = iso.project(r.minX + 4, r.minY + 3, 21)
            ctx.fill(Path(CGRect(x: l.x, y: l.y, width: r.width * 0.28, height: 1.5)), with: .color(PixelTheme.sky))
            ctx.fill(Path(CGRect(x: l.x, y: l.y + 4, width: r.width * 0.4, height: 1.5)), with: .color(PixelTheme.coral))
        case .printer:
            iso.box(&ctx, x: r.minX + 2, y: r.minY + 2, w: r.width - 4, d: max(4, r.height - 4), h: 8, color: PixelTheme.woodDark, lineWidth: 1.5)
            iso.box(&ctx, x: r.minX, y: r.minY + 1, w: r.width, d: max(4, r.height - 2), h: 8, color: PixelTheme.surface, z: 8, lineWidth: 1.75)
            let ledOn = reduceMotion || Int(time * 2) % 2 == 0
            let lp = iso.project(r.maxX - 4, r.maxY - 1, 13)
            ctx.fill(Path(CGRect(x: lp.x - 1.5, y: lp.y - 1.5, width: 3, height: 3)), with: .color(ledOn ? PixelTheme.mint : PixelTheme.gold))
        case .pingPongTable:
            iso.box(&ctx, rect: r, h: 9, color: PixelTheme.plant, topColor: PixelTheme.plant)
            iso.box(&ctx, x: r.midX - 1.5, y: r.minY - 1, w: 3, d: r.height + 2, h: 5, color: PixelTheme.surface, z: 9, lineWidth: 1)
            let shift: CGFloat = (!reduceMotion && Int(time * 3) % 2 == 0) ? 10 : -10
            iso.box(&ctx, x: r.midX + shift - 2, y: r.midY - 2, w: 4, d: 4, h: 3, color: PixelTheme.gold, z: 9, lineWidth: 1)
        case .arcadeCabinet(let variant):
            iso.box(&ctx, rect: r, h: 32, color: variant == 0 ? PixelTheme.coral : PixelTheme.sky)
            let glow = (!reduceMotion && (Int(time * 4) + variant) % 2 == 0) ? PixelTheme.mint : PixelTheme.gold
            let scr = iso.polygon([iso.project(r.minX + 3, r.maxY, 27), iso.project(r.maxX - 3, r.maxY, 27), iso.project(r.maxX - 3, r.maxY, 15), iso.project(r.minX + 3, r.maxY, 15)])
            ctx.fill(scr, with: .color(PixelTheme.border))
            let g = iso.project(r.minX + 6, r.maxY, 22)
            ctx.fill(Path(CGRect(x: g.x, y: g.y - 2, width: 4, height: 4)), with: .color(glow))
        case .armchair(let colorIndex):
            iso.box(&ctx, rect: r, h: 8, color: colorIndex == 0 ? PixelTheme.sky : PixelTheme.gold)
            iso.box(&ctx, x: r.minX, y: r.minY, w: r.width, d: max(3, r.height * 0.3), h: 8, color: colorIndex == 0 ? PixelTheme.sky : PixelTheme.gold, z: 8, lineWidth: 1.5)
        case .wallPlant(let variant):
            let potColor: Color = variant == 0 ? PixelTheme.coral : (variant == 1 ? PixelTheme.gold : PixelTheme.woodDark)
            iso.box(&ctx, x: r.minX + 4, y: r.minY + 4, w: max(4, r.width - 8), d: max(4, r.height - 8), h: 8, color: potColor, lineWidth: 1.5)
            iso.box(&ctx, x: r.minX + 1, y: r.minY + 1, w: max(6, r.width - 2), d: max(6, r.height - 2), h: 11, color: PixelTheme.plant, z: 8, lineWidth: 1.5, topColor: variant == 1 ? PixelTheme.mint : PixelTheme.plant)
        }
    }
}
