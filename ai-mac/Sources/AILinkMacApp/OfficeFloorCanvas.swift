import SwiftUI
import AILinkMacCore

/// Plain seat model shared by normal Studio floors (`OfficeView`) for both app workers and tmux panes.
public struct FloorSeat: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let cli: String
    public let state: String // "working", "idle", "waiting"
    public let department: String
    public let isBoss: Bool
    public let isTmux: Bool

    public init(
        id: String,
        name: String,
        cli: String,
        state: String,
        department: String,
        isBoss: Bool = false,
        isTmux: Bool = false
    ) {
        self.id = id
        self.name = name
        self.cli = cli
        self.state = state
        self.department = department
        self.isBoss = isBoss
        self.isTmux = isTmux
    }

    public init(worker: OfficeWorker) {
        let stateString: String
        switch worker.state {
        case .working: stateString = "working"
        case .waiting: stateString = "waiting"
        case .idle: stateString = "idle"
        }
        self.init(
            id: worker.id,
            name: worker.name,
            cli: worker.cli,
            state: stateString,
            department: worker.department,
            isBoss: worker.isBoss,
            isTmux: false
        )
    }

    public static func tmuxDepartment(for member: TmuxMember, override: String? = nil, hasAppBoss: Bool = false) -> String {
        if let raw = override?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), !raw.isEmpty {
            return raw
        }
        if member.role.lowercased() == "host" && !hasAppBoss { return "BOSS" }
        switch member.cli.lowercased() {
        case "claude": return "CODING"
        case "codex": return "BUILD"
        case "agy": return "CREATIVE"
        default: return "CODING"
        }
    }

    public init(tmuxMember: TmuxMember, departmentOverride: String? = nil, hasAppBoss: Bool = false) {
        let isHost = tmuxMember.role.lowercased() == "host" && !hasAppBoss
        let lowerState = tmuxMember.state.lowercased()
        let normalizedState: String
        if lowerState == "working" {
            normalizedState = "working"
        } else if lowerState == "waiting" {
            normalizedState = "waiting"
        } else {
            normalizedState = "idle"
        }
        self.init(
            id: tmuxMember.pane,
            name: tmuxMember.name,
            cli: tmuxMember.cli,
            state: normalizedState,
            department: Self.tmuxDepartment(for: tmuxMember, override: departmentOverride, hasAppBoss: hasAppBoss),
            isBoss: isHost,
            isTmux: true
        )
    }

    fileprivate var crewState: CrewState {
        switch state.lowercased() {
        case "working": return .working
        case "waiting": return .waiting
        default: return .idle
        }
    }

    fileprivate func asOfficeWorker(roomId: String, deskIndex: Int) -> OfficeWorker {
        OfficeWorker(
            id: id,
            name: name,
            role: isTmux ? "tmux" : (isBoss ? "Boss" : "Engineer"),
            department: department,
            cli: cli,
            workingDir: "",
            state: crewState,
            deskIndex: deskIndex,
            roomId: roomId,
            isBoss: isBoss
        )
    }
}

/// Shared living pixel office floor rendered inside `OfficeView`.
struct OfficeFloorCanvas: View {
    let roomId: String
    let seats: [FloorSeat]
    let departments: [String]
    var taskTitles: [String: String] = [:]
    let selectedSeatId: String?
    let carpetColor: Color
    let reduceMotion: Bool
    var prevRoomName: String? = nil
    var nextRoomName: String? = nil
    @ObservedObject var walk: WalkController
    var isFloorFocused: FocusState<Bool>.Binding
    let onSelect: (FloorSeat) -> Void
    let onClearSelection: () -> Void
    var onAssignDepartment: (FloorSeat, String) -> Void = { _, _ in }

    /// Optional backing `OfficeWorker` records so full app-worker fields are preserved.
    var backingWorkers: [String: OfficeWorker]? = nil

    var body: some View {
        let seatById = Dictionary(uniqueKeysWithValues: seats.map { ($0.id, $0) })
        let workers = seats.enumerated().map { idx, seat in
            backingWorkers?[seat.id] ?? seat.asOfficeWorker(roomId: roomId, deskIndex: idx)
        }
        LivingOfficeFloor(
            roomId: roomId,
            workers: workers,
            departments: departments,
            taskTitles: taskTitles,
            selectedWorkerId: selectedSeatId,
            carpetColor: carpetColor,
            reduceMotion: reduceMotion,
            prevRoomName: prevRoomName,
            nextRoomName: nextRoomName,
            walk: walk,
            isFloorFocused: isFloorFocused,
            onSelect: { worker in
                if let seat = seatById[worker.id] {
                    onSelect(seat)
                }
            },
            onClearSelection: onClearSelection,
            onAssignDepartment: { worker, department in
                if let seat = seatById[worker.id] {
                    onAssignDepartment(seat, department)
                }
            }
        )
    }
}
