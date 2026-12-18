import SwiftUI
import AILinkMacCore

struct BossTeamSheet: View {
    @ObservedObject var monitor: LinkMonitor
    let goal: String
    let bossId: String?
    let roomId: String?
    let onStart: (BossTeamOptions) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var maxWorkers: Int = 3
    @State private var maxParallel: Int = 3
    @State private var allowHire: Bool = true
    @State private var selectedIds: Set<String> = []

    private var candidates: [OfficeWorker] {
        let nonBoss = monitor.officeWorkers.filter { !$0.isBoss }
        if let roomId, !roomId.isEmpty {
            let inRoom = nonBoss.filter { $0.roomId == roomId }
            if !inRoom.isEmpty { return inRoom }
        }
        return nonBoss
    }

    private var groupedDepartments: [(dept: String, workers: [OfficeWorker])] {
        let byDept = Dictionary(grouping: candidates) { w in
            w.department.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "ENG"
                : w.department.uppercased()
        }
        var order = OfficeDepartments.all.filter { byDept[$0] != nil }
        let extras = byDept.keys.filter { !OfficeDepartments.all.contains($0) }.sorted()
        order.append(contentsOf: extras)
        return order.compactMap { dept in
            guard let list = byDept[dept] else { return nil }
            return (dept, list)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                PixelBadge("4F · TEAM", color: PixelTheme.border, filled: true)
                Text("Select Team")
                    .font(PixelTheme.mono(16, weight: .heavy))
                    .foregroundStyle(PixelTheme.textPrimary)
                Spacer()
                PixelButton("×", tone: .neutral) { dismiss() }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(PixelTheme.lavender.opacity(0.55))
            .overlay(alignment: .bottom) {
                Rectangle().fill(PixelTheme.border).frame(height: 2)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PixelCard(borderColor: PixelTheme.border, padding: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("GOAL")
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textMuted)
                            Text(goal)
                                .font(PixelTheme.mono(11, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    limitsCard
                    workersCard
                }
                .padding(14)
            }
            .background(PixelTheme.bg)

            HStack(spacing: 8) {
                Text(selectedIds.isEmpty ? "Any room worker (up to \(maxWorkers))" : "\(selectedIds.count) picked (limit \(maxWorkers))")
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textMuted)
                Spacer()
                PixelButton("CANCEL", tone: .neutral) { dismiss() }
                PixelButton("START", icon: .play, tone: .accent(PixelTheme.mint)) {
                    let opts = BossTeamOptions(
                        maxWorkers: maxWorkers,
                        workerIds: Array(selectedIds),
                        allowHire: allowHire,
                        maxParallel: min(maxParallel, maxWorkers)
                    )
                    onStart(opts)
                    dismiss()
                }
            }
            .padding(12)
            .background(PixelTheme.surface)
            .overlay(alignment: .top) {
                Rectangle().fill(PixelTheme.border).frame(height: 2)
            }
        }
        .frame(minWidth: 480, minHeight: 440)
    }

    private var limitsCard: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 16) {
                    stepperRow(
                        title: "WORKER LIMIT",
                        value: maxWorkers,
                        range: 1...8,
                        onDecrement: {
                            maxWorkers = max(1, maxWorkers - 1)
                            if maxParallel > maxWorkers { maxParallel = maxWorkers }
                        },
                        onIncrement: {
                            maxWorkers = min(8, maxWorkers + 1)
                        }
                    )

                    stepperRow(
                        title: "PARALLEL",
                        value: maxParallel,
                        range: 1...maxWorkers,
                        onDecrement: { maxParallel = max(1, maxParallel - 1) },
                        onIncrement: { maxParallel = min(maxWorkers, maxParallel + 1) }
                    )
                }

                Button { allowHire.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(allowHire ? "[x]" : "[ ]")
                        Text("Boss may hire new workers")
                    }
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(allowHire ? PixelTheme.gold.opacity(0.45) : PixelTheme.bg)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func stepperRow(
        title: String,
        value: Int,
        range: ClosedRange<Int>,
        onDecrement: @escaping () -> Void,
        onIncrement: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(PixelTheme.mono(10, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)
            PixelButton("-", tone: .neutral, action: onDecrement)
                .disabled(value <= range.lowerBound)
                .opacity(value <= range.lowerBound ? 0.45 : 1)
            Text("\(value)")
                .font(PixelTheme.mono(11, weight: .heavy))
                .foregroundStyle(PixelTheme.textPrimary)
                .frame(minWidth: 20)
            PixelButton("+", tone: .neutral, action: onIncrement)
                .disabled(value >= range.upperBound)
                .opacity(value >= range.upperBound ? 0.45 : 1)
        }
    }

    private var workersCard: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("PICK WORKERS")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    PixelButton("SELECT ALL", tone: .neutral) {
                        selectedIds = Set(candidates.map(\.id))
                    }
                    .disabled(candidates.isEmpty)
                    PixelButton("NONE", tone: .neutral) {
                        selectedIds.removeAll()
                    }
                    .disabled(selectedIds.isEmpty)
                }

                if candidates.isEmpty {
                    Text("No workers yet. Leave allow-hire on and the boss will hire as needed.")
                        .font(PixelTheme.mono(10))
                        .foregroundStyle(PixelTheme.textMuted)
                } else {
                    ForEach(groupedDepartments, id: \.dept) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.dept)
                                .font(PixelTheme.mono(9, weight: .bold))
                                .tracking(0.5)
                                .foregroundStyle(PixelTheme.textMuted)

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
                                ForEach(group.workers) { w in
                                    workerCell(w)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func workerCell(_ w: OfficeWorker) -> some View {
        let selected = selectedIds.contains(w.id)
        let bot = PixelBotKind(kindString: w.cli)
        let deptColor = PixelTheme.projectRoomColors[OfficeDepartments.colorIndex(w.department) % PixelTheme.projectRoomColors.count]
        return Button {
            if selected {
                selectedIds.remove(w.id)
            } else {
                selectedIds.insert(w.id)
            }
        } label: {
            HStack(spacing: 6) {
                PixelSpriteView(kind: bot, state: PixelBotState(w.state), pixelSize: 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(w.name)
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .lineLimit(1)
                    PixelBadge(w.department.isEmpty ? "ENG" : w.department, color: deptColor)
                }
                Spacer(minLength: 0)
            }
            .padding(6)
            .background(selected ? PixelTheme.gold.opacity(0.45) : PixelTheme.bg)
            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: selected ? 2 : 1.5))
        }
        .buttonStyle(.plain)
    }
}
