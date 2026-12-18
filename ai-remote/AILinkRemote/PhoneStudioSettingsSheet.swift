import SwiftUI

/// Phone mirror of the Mac `FloorSettingsView`: rename floor, set folder, inspect layout preview,
/// add/reorder/delete departments (up to 5, keeping at least 1), and delete the floor with confirmation.
struct PhoneStudioSettingsSheet: View {
    @ObservedObject var client: AILinkClient
    let studioId: String
    var onFloorDeleted: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    @State private var nameDraft = ""
    @State private var folderDraft = ""
    @State private var newDeptDraft = ""
    @State private var addError: String? = nil
    @State private var actionError: String? = nil
    @State private var confirmDeleteDept: String? = nil
    @State private var confirmDeleteFloor = false

    private var studio: OfficeStudio? {
        client.studios.first(where: { $0.id == studioId })
    }

    private var studioIndex: Int {
        client.studios.firstIndex(where: { $0.id == studioId }) ?? 0
    }

    private var departments: [String] {
        studio?.resolvedDepartments ?? ["ENG"]
    }

    private var workers: [OfficeStudioWorker] {
        studio?.workers ?? []
    }

    private var suggestedFolders: [String] {
        var seen: Set<String> = []
        var out: [String] = []
        let candidates = client.studios.map(\.folder) + (client.status?.peers.map(\.cwd) ?? [])
        for raw in candidates {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty, clean != (studio?.folder ?? ""), seen.insert(clean).inserted {
                out.append(clean)
            }
        }
        return Array(out.prefix(4))
    }

    private func workerCount(for dept: String) -> Int {
        let target = dept.uppercased()
        return workers.filter { w in
            let d = w.dept.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return (d.isEmpty ? "ENG" : d) == target
        }.count
    }

    private func deptColor(_ dept: String) -> Color {
        let colors = PixelTheme.projectRoomColors
        guard !colors.isEmpty else { return PixelTheme.roomProject }
        return colors[OfficeDepartments.colorIndex(dept) % colors.count]
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Rectangle().fill(PixelTheme.border).frame(height: 2)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let actionError {
                        Text(actionError)
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.crimson)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.crimson, lineWidth: 1.5))
                    }

                    identityCard
                    layoutPreviewCard
                    departmentsCard
                    addDepartmentCard
                    deleteFloorCard
                }
                .padding(14)
            }
            .background(PixelTheme.bg)
        }
        .background(PixelTheme.bg)
        .onAppear {
            nameDraft = studio?.name ?? ""
            folderDraft = studio?.folder ?? ""
        }
        .onChange(of: studio?.name) { _, updated in
            if let updated, nameDraft.isEmpty {
                nameDraft = updated
            }
        }
        .onChange(of: studio?.folder) { _, updated in
            if let updated, folderDraft.isEmpty {
                folderDraft = updated
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        let colors = PixelTheme.projectRoomColors
        let wallColor = colors.isEmpty ? PixelTheme.roomProject : colors[(studio?.colorIndex ?? 0) % colors.count]

        return HStack(spacing: 10) {
            DoorSignBadge(text: "\(2 + studioIndex)F · SETTINGS")

            Text(studio?.name ?? "Floor")
                .font(PixelTheme.mono(15, weight: .heavy))
                .foregroundStyle(PixelTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Spacer(minLength: 4)

            PixelButton("DONE", tone: .neutral) {
                dismiss()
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

                VStack(alignment: .leading, spacing: 4) {
                    Text("NAME (MAX 14)")
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)

                    HStack(spacing: 8) {
                        TextField("Studio name", text: $nameDraft)
                            .textFieldStyle(.plain)
                            .font(PixelTheme.mono(11, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .autocorrectionDisabled(true)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(PixelTheme.bg)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                            .onSubmit { saveName() }

                        let cleanDraft = String(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(14))
                        let changed = !cleanDraft.isEmpty && cleanDraft != (studio?.name ?? "")
                        PixelButton("SAVE", tone: .accent(PixelTheme.mint), isDisabled: !changed) {
                            saveName()
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("FLOOR FOLDER (ON MAC)")
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)

                    HStack(spacing: 8) {
                        TextField("/Users/you/project", text: $folderDraft)
                            .textFieldStyle(.plain)
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(PixelTheme.bg)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                            .onSubmit { saveFolder() }

                        let cleanFolder = folderDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        let folderChanged = !cleanFolder.isEmpty && cleanFolder != (studio?.folder ?? "")
                        PixelButton("SET", tone: .accent(PixelTheme.sky), isDisabled: !folderChanged) {
                            saveFolder()
                        }
                    }

                    if !suggestedFolders.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(suggestedFolders, id: \.self) { path in
                                    let label = URL(fileURLWithPath: path).lastPathComponent
                                    Button {
                                        folderDraft = path
                                        saveFolder(explicit: path)
                                    } label: {
                                        Text(label.isEmpty ? path : label)
                                            .font(PixelTheme.mono(9, weight: .bold))
                                            .foregroundStyle(PixelTheme.textPrimary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 3)
                                            .background(PixelTheme.bg)
                                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
    }

    private func saveName() {
        let trimmed = String(nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(14))
        guard !trimmed.isEmpty else { return }
        nameDraft = trimmed
        runAction("rename", name: trimmed)
    }

    private func saveFolder(explicit: String? = nil) {
        let trimmed = (explicit ?? folderDraft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        folderDraft = trimmed
        runAction("folder", folder: trimmed)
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

                PhoneFloorLayoutPreviewCanvas(
                    departments: departments,
                    workerCounts: Dictionary(uniqueKeysWithValues: departments.map { ($0, workerCount(for: $0)) }),
                    colorForDept: deptColor
                )
                .frame(height: 144)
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
                    Text("Top-left to bottom-right")
                        .font(PixelTheme.mono(9, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                }

                VStack(spacing: 6) {
                    ForEach(Array(departments.enumerated()), id: \.element) { idx, dept in
                        let count = workerCount(for: dept)
                        let label = OfficeDepartments.label(dept)
                        let isConfirming = confirmDeleteDept == dept
                        let canDelete = departments.count > 1

                        VStack(alignment: .leading, spacing: 6) {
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

                                PixelBadge(
                                    "\(count) \(count == 1 ? "WORKER" : "WORKERS")",
                                    color: count > 0 ? PixelTheme.mint : PixelTheme.textMuted
                                )
                            }

                            HStack(spacing: 6) {
                                PixelButton("▲", tone: .neutral, isDisabled: idx == 0) {
                                    confirmDeleteDept = nil
                                    runAction("deptMove", dept: dept, delta: -1)
                                }
                                PixelButton("▼", tone: .neutral, isDisabled: idx >= departments.count - 1) {
                                    confirmDeleteDept = nil
                                    runAction("deptMove", dept: dept, delta: 1)
                                }

                                Spacer(minLength: 4)

                                if isConfirming {
                                    PixelButton("DEL?", tone: .danger) {
                                        confirmDeleteDept = nil
                                        runAction("deptRemove", dept: dept)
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
                    ScrollView(.horizontal, showsIndicators: false) {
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
                                        .padding(.vertical, 4)
                                        .background(deptColor(s))
                                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                                }
                                .buttonStyle(.plain)
                                .disabled(atLimit)
                                .opacity(atLimit ? 0.45 : 1)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Custom (1–12 chars, e.g. DATA)", text: $newDeptDraft)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled(true)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .disabled(atLimit)
                        .onChange(of: newDeptDraft) { _, _ in
                            addError = nil
                        }
                        .onSubmit {
                            addDept(newDeptDraft)
                        }

                    PixelButton(
                        "ADD",
                        icon: .plus,
                        tone: .accent(PixelTheme.mint),
                        isDisabled: atLimit || newDeptDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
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
        newDeptDraft = ""
        addError = nil
        confirmDeleteDept = nil
        runAction("deptAdd", dept: clean)
    }

    // MARK: - Delete Floor

    private var deleteFloorCard: some View {
        let canDeleteFloor = client.studios.count > 1

        return PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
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

                    Spacer(minLength: 4)
                }

                if canDeleteFloor {
                    HStack(spacing: 8) {
                        Spacer()
                        if confirmDeleteFloor {
                            PixelButton("CONFIRM?", tone: .danger) {
                                confirmDeleteFloor = false
                                Task {
                                    let ok = await client.studioAction("delete", id: studioId)
                                    if ok {
                                        dismiss()
                                        onFloorDeleted()
                                    } else {
                                        actionError = client.lastDeliveryMessage ?? "Delete failed"
                                    }
                                }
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

    private func runAction(
        _ action: String,
        name: String? = nil,
        folder: String? = nil,
        dept: String? = nil,
        delta: Int? = nil
    ) {
        actionError = nil
        Task {
            let ok = await client.studioAction(action, id: studioId, name: name, folder: folder, dept: dept, delta: delta)
            if !ok {
                actionError = client.lastDeliveryMessage
            }
        }
    }
}

// MARK: - Pixel Floor Layout Preview

private struct PhoneFloorLayoutPreviewCanvas: View {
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
                    ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: 22)), with: .color(PixelTheme.bg))
                    ctx.fill(Path(CGRect(x: 0, y: 20, width: size.width, height: 2)), with: .color(PixelTheme.border))
                    for dx in [-44.0, 12.0] {
                        let win = CGRect(x: size.width * 0.5 + dx, y: 4, width: 32, height: 13)
                        ctx.fill(Path(win), with: .color(PixelTheme.worldSky))
                        ctx.stroke(Path(win), with: .color(PixelTheme.border), lineWidth: 1.5)
                    }

                    ctx.fill(Path(CGRect(x: 0, y: 22, width: size.width, height: max(0, size.height - 22))), with: .color(PixelTheme.wood))

                    ctx.fill(Path(layout.corridor), with: .color(PixelTheme.woodDark.opacity(0.35)))
                    let rug = CGRect(
                        x: layout.corridor.minX + 12,
                        y: layout.corridor.midY - 4,
                        width: max(12, layout.corridor.width - 24),
                        height: 8
                    )
                    ctx.fill(Path(rug), with: .color(PixelTheme.roomMeeting.opacity(0.65)))
                    ctx.stroke(Path(rug), with: .color(PixelTheme.border), lineWidth: 1)

                    for z in layout.zones {
                        ctx.fill(Path(z.rect), with: .color(colorForDept(z.dept).opacity(0.88)))
                        ctx.stroke(Path(z.rect), with: .color(PixelTheme.border), lineWidth: 2)

                        let doorW: CGFloat = min(18, z.rect.width * 0.32)
                        let doorY = z.doorBottom ? z.rect.maxY - 2 : z.rect.minY - 1
                        ctx.fill(
                            Path(CGRect(x: z.rect.midX - doorW * 0.5, y: doorY, width: doorW, height: 4)),
                            with: .color(PixelTheme.wood)
                        )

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
