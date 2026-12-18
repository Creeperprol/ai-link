import SwiftUI
import AILinkMacCore

public struct FloorSettingsView: View {
    @ObservedObject public var monitor: LinkMonitor
    public let roomId: String
    public let onClose: () -> Void

    @State private var nameDraft = ""
    @State private var newDeptDraft = ""
    @State private var addError: String? = nil
    @State private var confirmDeleteDept: String? = nil
    @State private var confirmDeleteFloor = false

    public init(monitor: LinkMonitor, roomId: String, onClose: @escaping () -> Void = {}) {
        self.monitor = monitor
        self.roomId = roomId
        self.onClose = onClose
    }

    private var room: OfficeRoom? {
        monitor.officeRooms.first(where: { $0.id == roomId })
    }

    private var roomIndex: Int {
        monitor.officeRooms.firstIndex(where: { $0.id == roomId }) ?? 0
    }

    private var departments: [String] {
        monitor.roomDepartments(roomId)
    }

    private var roomWorkers: [OfficeWorker] {
        monitor.workers(inRoom: roomId)
    }

    private func workerCount(for dept: String) -> Int {
        let target = dept.uppercased()
        return roomWorkers.filter { w in
            let d = w.department.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return (d.isEmpty ? "ENG" : d) == target
        }.count
    }

    private func deptColor(_ dept: String) -> Color {
        let colors = PixelTheme.projectRoomColors
        guard !colors.isEmpty else { return PixelTheme.roomProject }
        return colors[OfficeDepartments.colorIndex(dept) % colors.count]
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Rectangle().fill(PixelTheme.border).frame(height: 2)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    identityCard
                    bossHireCard
                    layoutPreviewCard
                    departmentsCard
                    addDepartmentCard
                    deleteFloorCard
                }
                .padding(14)
            }
            .background(PixelTheme.bg)
        }
        .frame(minWidth: 480, idealWidth: 540, minHeight: 540, idealHeight: 620)
        .background(PixelTheme.bg)
        .onAppear {
            nameDraft = room?.name ?? ""
        }
        .onChange(of: room?.name) { _, updated in
            if let updated, nameDraft.isEmpty {
                nameDraft = updated
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        let colors = PixelTheme.projectRoomColors
        let wallColor = colors.isEmpty ? PixelTheme.roomProject : colors[(room?.colorIndex ?? 0) % colors.count]

        return HStack(spacing: 10) {
            Text("\(2 + roomIndex)F · SETTINGS")
                .font(PixelTheme.mono(9, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(PixelTheme.textPrimary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(PixelTheme.surface)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

            Text(room?.name ?? "Floor")
                .font(PixelTheme.mono(16, weight: .heavy))
                .foregroundStyle(PixelTheme.textPrimary)
                .lineLimit(1)

            Spacer()

            PixelButton("DONE", tone: .neutral) {
                onClose()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(wallColor)
    }

    // MARK: - Floor Name & Folder

    private var identityCard: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("FLOOR IDENTITY")
                    .font(PixelTheme.mono(11, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(PixelTheme.textPrimary)

                HStack(spacing: 8) {
                    Text("NAME")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                        .frame(width: 52, alignment: .leading)

                    TextField("Studio name (max 14)", text: $nameDraft)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .onSubmit {
                            saveName()
                        }

                    let cleanDraft = String(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(14))
                    let changed = !cleanDraft.isEmpty && cleanDraft != (room?.name ?? "")
                    PixelButton("SAVE", tone: .accent(PixelTheme.mint), isDisabled: !changed) {
                        saveName()
                    }
                }

                FolderPicker(
                    title: "FLOOR FOLDER",
                    folder: Binding(
                        get: { room?.folder ?? "" },
                        set: { monitor.setRoomFolder(roomId, folder: $0) }
                    ),
                    recent: monitor.recentFolders
                )
            }
        }
    }

    private func saveName() {
        let trimmed = String(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(14))
        guard !trimmed.isEmpty else { return }
        monitor.renameOfficeRoom(roomId, to: trimmed)
        nameDraft = trimmed
    }

    // MARK: - Boss Hire Limit

    private var bossHireCard: some View {
        let limit = max(0, min(8, room?.hireLimit ?? 0))
        let hired = monitor.hiredCount(roomId: roomId)

        return PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("BOSS CAN HIRE UP TO")
                            .font(PixelTheme.mono(11, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(PixelTheme.textPrimary)
                        Text(limit == 0
                             ? "0 = boss cannot hire"
                             : "Max extra workers boss may hire on this floor")
                            .font(PixelTheme.mono(9, weight: .regular))
                            .foregroundStyle(PixelTheme.textMuted)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 6) {
                        PixelButton("-", tone: .neutral, isDisabled: limit <= 0) {
                            monitor.setHireLimit(roomId: roomId, limit: max(0, limit - 1))
                        }

                        Text("\(limit)")
                            .font(PixelTheme.mono(13, weight: .heavy))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .frame(minWidth: 28)
                            .padding(.vertical, 4)
                            .background(PixelTheme.bg)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))

                        PixelButton("+", tone: .neutral, isDisabled: limit >= 8) {
                            monitor.setHireLimit(roomId: roomId, limit: min(8, limit + 1))
                        }
                    }
                }

                HStack {
                    Text("hired by boss: \(hired)")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(hired > 0 ? PixelTheme.sky : PixelTheme.textMuted)
                    Spacer()
                    if limit > 0 {
                        PixelBadge("\(hired)/\(limit) USED", color: hired >= limit ? PixelTheme.gold : PixelTheme.mint)
                    } else {
                        PixelBadge("OFF", color: PixelTheme.textMuted)
                    }
                }
            }
        }
    }

    // MARK: - Pixel Floor Layout Preview

    private var layoutPreviewCard: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("FLOOR LAYOUT PREVIEW")
                        .font(PixelTheme.mono(11, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    PixelBadge("\(departments.count)/5 DEPTS", color: PixelTheme.sky)
                }

                FloorLayoutPreviewCanvas(
                    departments: departments,
                    workerCounts: Dictionary(uniqueKeysWithValues: departments.map { ($0, workerCount(for: $0)) }),
                    colorForDept: deptColor
                )
                .frame(height: 150)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
            }
        }
    }

    // MARK: - Departments List (Reorder + Delete)

    private var departmentsCard: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("DEPARTMENTS")
                        .font(PixelTheme.mono(11, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    Text("Top-left to bottom-right order")
                        .font(PixelTheme.mono(9, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                }

                VStack(spacing: 6) {
                    ForEach(Array(departments.enumerated()), id: \.element) { idx, dept in
                        let count = workerCount(for: dept)
                        let label = OfficeDepartments.label(dept)
                        let isConfirming = confirmDeleteDept == dept
                        let canDelete = departments.count > 1

                        HStack(spacing: 8) {
                            Rectangle()
                                .fill(deptColor(dept))
                                .frame(width: 14, height: 14)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))

                            VStack(alignment: .leading, spacing: 1) {
                                Text(dept)
                                    .font(PixelTheme.mono(11, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                if label.uppercased() != dept.uppercased() {
                                    Text(label)
                                        .font(PixelTheme.mono(9, weight: .regular))
                                        .foregroundStyle(PixelTheme.textMuted)
                                }
                            }

                            Spacer(minLength: 4)

                            PixelBadge("\(count) \(count == 1 ? "WORKER" : "WORKERS")", color: count > 0 ? PixelTheme.mint : PixelTheme.textMuted)

                            HStack(spacing: 4) {
                                PixelButton("▲", tone: .neutral, isDisabled: idx == 0) {
                                    confirmDeleteDept = nil
                                    monitor.moveDepartment(dept, inRoom: roomId, by: -1)
                                }
                                PixelButton("▼", tone: .neutral, isDisabled: idx >= departments.count - 1) {
                                    confirmDeleteDept = nil
                                    monitor.moveDepartment(dept, inRoom: roomId, by: 1)
                                }
                            }

                            if isConfirming {
                                PixelButton("DEL?", tone: .danger) {
                                    confirmDeleteDept = nil
                                    _ = monitor.removeDepartment(dept, fromRoom: roomId)
                                }
                                PixelButton("NO", tone: .neutral) {
                                    confirmDeleteDept = nil
                                }
                            } else {
                                PixelButton("DELETE", tone: .neutral, isDisabled: !canDelete) {
                                    confirmDeleteDept = dept
                                }
                            }
                        }
                        .padding(8)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                }
            }
        }
    }

    // MARK: - Add Department

    private var addDepartmentCard: some View {
        let atLimit = departments.count >= 5
        let suggestions = OfficeDepartments.all.filter { !departments.contains($0) }

        return PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("ADD DEPARTMENT")
                        .font(PixelTheme.mono(11, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    if atLimit {
                        PixelBadge("MAX 5", color: PixelTheme.gold, filled: true)
                    }
                }

                if !suggestions.isEmpty {
                    HStack(spacing: 6) {
                        Text("PRESETS")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        ForEach(suggestions, id: \.self) { s in
                            Button {
                                addDept(s)
                            } label: {
                                Text("+ \(s)")
                                    .font(PixelTheme.mono(9, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(deptColor(s))
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                            }
                            .buttonStyle(.plain)
                            .disabled(atLimit)
                            .opacity(atLimit ? 0.45 : 1)
                        }
                        Spacer(minLength: 0)
                    }
                }

                HStack(spacing: 8) {
                    TextField("Custom dept (1–12 chars, e.g. DATA)", text: $newDeptDraft)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .disabled(atLimit)
                        .onChange(of: newDeptDraft) { _, _ in
                            addError = nil
                        }
                        .onSubmit {
                            addDept(newDeptDraft)
                        }

                    PixelButton("ADD", icon: .plus, tone: .accent(PixelTheme.mint), isDisabled: atLimit || newDeptDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                        addDept(newDeptDraft)
                    }
                }

                if let addError {
                    Text(addError)
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.crimson)
                }
            }
        }
    }

    private func addDept(_ raw: String) {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if clean.isEmpty {
            addError = "Enter a department name."
            return
        }
        if clean.count > 12 {
            addError = "Max 12 characters."
            return
        }
        if departments.contains(clean) {
            addError = "\(clean) already exists on this floor."
            return
        }
        if departments.count >= 5 {
            addError = "Max 5 departments per floor."
            return
        }
        if monitor.addDepartment(clean, toRoom: roomId) {
            newDeptDraft = ""
            addError = nil
            confirmDeleteDept = nil
        }
    }

    // MARK: - Delete Floor

    private var deleteFloorCard: some View {
        let canDeleteFloor = monitor.officeRooms.count > 1

        return PixelCard(borderColor: PixelTheme.border, padding: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("DELETE FLOOR")
                        .font(PixelTheme.mono(11, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Text(canDeleteFloor
                         ? "Workers on this floor move to the first remaining floor."
                         : "Cannot delete the last floor in the building.")
                        .font(PixelTheme.mono(10, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                }

                Spacer(minLength: 8)

                if canDeleteFloor {
                    if confirmDeleteFloor {
                        PixelButton("CONFIRM?", tone: .danger) {
                            confirmDeleteFloor = false
                            monitor.removeOfficeRoom(roomId)
                            onClose()
                        }
                        PixelButton("CANCEL", tone: .neutral) {
                            confirmDeleteFloor = false
                        }
                    } else {
                        PixelButton("DELETE FLOOR", tone: .danger) {
                            confirmDeleteFloor = true
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Pixel Floor Layout Preview

private struct FloorLayoutPreviewCanvas: View {
    let departments: [String]
    let workerCounts: [String: Int]
    let colorForDept: (String) -> Color

    private struct PreviewZone: Identifiable {
        var id: String { dept }
        let dept: String
        let rect: CGRect
        let doorBottom: Bool
    }

    private func computeZones(size: CGSize) -> (zones: [PreviewZone], corridor: CGRect) {
        let depts = Array(departments.prefix(5))
        let pad: CGFloat = 10
        let topY: CGFloat = 22
        let availW = max(60, size.width - pad * 2)
        let availH = max(60, size.height - topY - 8)
        let hGap: CGFloat = 4
        let hallH: CGFloat = 18

        var zones: [PreviewZone] = []
        let corridor: CGRect

        if depts.count <= 3 {
            let roomH = max(36, availH - hallH)
            corridor = CGRect(x: pad, y: topY + roomH, width: availW, height: hallH)
            let cols = CGFloat(max(1, depts.count))
            let colW = (availW - hGap * (cols - 1)) / cols
            for (i, d) in depts.enumerated() {
                let rect = CGRect(x: pad + CGFloat(i) * (colW + hGap), y: topY, width: colW, height: roomH)
                zones.append(PreviewZone(dept: d, rect: rect, doorBottom: true))
            }
        } else {
            let rowH = max(28, (availH - hallH) * 0.5)
            corridor = CGRect(x: pad, y: topY + rowH, width: availW, height: hallH)
            let topCount = depts.count == 4 ? 2 : 3
            let topDepts = Array(depts.prefix(topCount))
            let botDepts = Array(depts.dropFirst(topCount))

            let topColW = (availW - hGap * CGFloat(topDepts.count - 1)) / CGFloat(topDepts.count)
            for (i, d) in topDepts.enumerated() {
                let rect = CGRect(x: pad + CGFloat(i) * (topColW + hGap), y: topY, width: topColW, height: rowH)
                zones.append(PreviewZone(dept: d, rect: rect, doorBottom: true))
            }

            let botColW = (availW - hGap * CGFloat(botDepts.count - 1)) / CGFloat(botDepts.count)
            let botY = corridor.maxY
            for (i, d) in botDepts.enumerated() {
                let rect = CGRect(x: pad + CGFloat(i) * (botColW + hGap), y: botY, width: botColW, height: rowH)
                zones.append(PreviewZone(dept: d, rect: rect, doorBottom: false))
            }
        }

        return (zones, corridor)
    }

    var body: some View {
        GeometryReader { geo in
            let layout = computeZones(size: geo.size)

            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    // Back wall & sunny mini windows
                    ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 22)), with: .color(PixelTheme.bg))
                    ctx.fill(Path(CGRect(x: 0, y: 20, width: size.width, height: 2)), with: .color(PixelTheme.border))
                    for dx in [-44.0, 12.0] {
                        let win = CGRect(x: size.width * 0.5 + dx, y: 4, width: 32, height: 13)
                        ctx.fill(Path(win), with: .color(PixelTheme.worldSky))
                        ctx.stroke(Path(win), with: .color(PixelTheme.border), lineWidth: 1.5)
                    }

                    // Wood floor
                    ctx.fill(Path(CGRect(x: 0, y: 22, width: size.width, height: max(0, size.height - 22))), with: .color(PixelTheme.wood))

                    // Hallway runner rug
                    ctx.fill(Path(layout.corridor), with: .color(PixelTheme.woodDark.opacity(0.35)))
                    let rug = CGRect(
                        x: layout.corridor.minX + 12,
                        y: layout.corridor.midY - 4,
                        width: max(12, layout.corridor.width - 24),
                        height: 8
                    )
                    ctx.fill(Path(rug), with: .color(PixelTheme.roomMeeting.opacity(0.65)))
                    ctx.stroke(Path(rug), with: .color(PixelTheme.border), lineWidth: 1)

                    // Department zones + doors + mini desks
                    for z in layout.zones {
                        ctx.fill(Path(z.rect), with: .color(colorForDept(z.dept).opacity(0.88)))
                        ctx.stroke(Path(z.rect), with: .color(PixelTheme.border), lineWidth: 2)

                        // Door opening into corridor
                        let doorW: CGFloat = min(18, z.rect.width * 0.32)
                        let doorY = z.doorBottom ? z.rect.maxY - 2 : z.rect.minY - 1
                        ctx.fill(
                            Path(CGRect(x: z.rect.midX - doorW * 0.5, y: doorY, width: doorW, height: 4)),
                            with: .color(PixelTheme.wood)
                        )

                        // Mini desks based on worker count
                        let count = max(1, min(4, workerCounts[z.dept] ?? 0))
                        let deskW: CGFloat = 14
                        let gap: CGFloat = 4
                        let totalW = CGFloat(count) * deskW + CGFloat(count - 1) * gap
                        let startX = z.rect.midX - min(totalW, z.rect.width - 10) * 0.5
                        let deskY = z.doorBottom ? z.rect.midY + 2 : z.rect.midY + 4
                        for i in 0..<count {
                            let dx = startX + CGFloat(i) * (deskW + gap)
                            if dx + deskW <= z.rect.maxX - 4 {
                                let desk = CGRect(x: dx, y: deskY, width: deskW, height: 6)
                                ctx.fill(Path(desk), with: .color(PixelTheme.woodDark))
                                ctx.stroke(Path(desk), with: .color(PixelTheme.border), lineWidth: 1)
                            }
                        }
                    }
                }

                // Crisp department sign badges inside each zone
                ForEach(layout.zones) { z in
                    let count = workerCounts[z.dept] ?? 0
                    HStack(spacing: 3) {
                        Text(z.dept)
                            .font(PixelTheme.mono(8, weight: .heavy))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .lineLimit(1)
                        if count > 0 {
                            Text("\(count)")
                                .font(PixelTheme.mono(7.5, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 3)
                                .background(PixelTheme.gold)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(PixelTheme.surface)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    .position(x: z.rect.midX, y: z.rect.minY + 12)
                }
            }
        }
    }
}
