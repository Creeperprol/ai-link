import SwiftUI

struct BossView: View {
    @ObservedObject var client: AILinkClient
    @State private var goal = ""
    @State private var sending = false

    private var projects: [BossProjectSummary] { client.status?.boss ?? [] }
    private let columns: [(String, [String])] = [
        ("TO DO", ["todo"]), ("DOING", ["doing"]), ("REVIEW", ["review"]), ("DONE", ["done", "failed"])
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                bossStage
                IsoCard(backgroundColor: PixelTheme.roomRoof.opacity(0.65)) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("GIVE YOUR BOSS A GOAL")
                            .font(PixelTheme.mono(10, weight: .heavy)).foregroundStyle(PixelTheme.textPrimary)
                        TextField("What should the team accomplish?", text: $goal, axis: .vertical)
                            .font(PixelTheme.mono(12)).lineLimit(2...5)
                            .padding(9).background(PixelTheme.surface)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        Button {
                            Task {
                                sending = true
                                if await client.sendBossGoal(goal) { goal = "" }
                                sending = false
                            }
                        } label: {
                            HStack {
                                PixelIcon(kind: .plus, color: PixelTheme.textPrimary, pixelSize: 1.5)
                                Text(sending ? "SENDING…" : "SEND GOAL")
                                    .font(PixelTheme.mono(10, weight: .heavy))
                            }
                            .frame(maxWidth: .infinity).padding(10)
                            .background(PixelTheme.gold)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        }
                        .buttonStyle(.plain).disabled(sending || goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        if let message = client.lastDeliveryMessage, !message.isEmpty {
                            Text(message).font(PixelTheme.mono(9)).foregroundStyle(PixelTheme.textMuted)
                        }
                    }
                }

                if projects.isEmpty {
                    PixelCard {
                        VStack(spacing: 8) {
                            PixelSpriteView(kind: .other, state: .idle, pixelSize: 2.5)
                            Text("NO BOSS PROJECTS YET").font(PixelTheme.mono(10, weight: .bold))
                            Text("Send a goal and the Boss will plan, delegate, and report back.")
                                .font(PixelTheme.mono(9)).foregroundStyle(PixelTheme.textMuted).multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity)
                    }
                }
                ForEach(projects) { projectCard($0) }
            }
            .padding(14)
        }
        .background(PixelTheme.bg.ignoresSafeArea())
        .navigationTitle("BOSS OFFICE")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await client.fetchStatus() }
    }

    /// Angled 2D boss office diorama (hidden in 2d mode)
    private var bossStage: some View {
        IsoStage(floor: CGSize(width: 150, height: 100), wallHeight: 48, wall: PixelTheme.roomRoof, floorColor: PixelTheme.wood, height: 168, animated: true,
                 draw: { ctx, iso, t in
            var bw = ctx
            bw.concatenate(iso.backWallAffine(y0: 0, height: 48))
            let win = CGRect(x: 60, y: 8, width: 56, height: 30)
            bw.fill(Path(win), with: .color(PixelTheme.worldSky))
            bw.fill(Path(CGRect(x: win.minX + 6, y: win.maxY - 12, width: 8, height: 12)), with: .color(PixelTheme.border.opacity(0.35)))
            bw.fill(Path(CGRect(x: win.minX + 18, y: win.maxY - 18, width: 10, height: 18)), with: .color(PixelTheme.border.opacity(0.35)))
            bw.fill(Path(CGRect(x: win.minX + 32, y: win.maxY - 9, width: 9, height: 9)), with: .color(PixelTheme.border.opacity(0.35)))
            bw.fill(Path(CGRect(x: win.midX - 1, y: win.minY, width: 2, height: win.height)), with: .color(PixelTheme.surface))
            bw.stroke(Path(win), with: .color(PixelTheme.border), lineWidth: 2.5)
            iso.box(&ctx, x: 2, y: 14, w: 9, d: 38, h: 36, color: PixelTheme.woodDark)
            iso.slab(&ctx, CGRect(x: 40, y: 42, width: 80, height: 50), h: 2, color: PixelTheme.lavender.opacity(0.7))
            iso.box(&ctx, x: 52, y: 20, w: 62, d: 22, h: 11, color: PixelTheme.woodDark, topColor: PixelTheme.wood)
            for (i, mx) in [60.0, 92.0].enumerated() {
                iso.box(&ctx, x: mx, y: 24, w: 18, d: 3, h: 12, color: PixelTheme.surface, z: 11, lineWidth: 1.5)
                let sc = (i == 0) == (Int(t * 2) % 2 == 0) ? PixelTheme.gold : PixelTheme.mint
                let f = iso.polygon([iso.project(mx + 2, 27, 21), iso.project(mx + 16, 27, 21), iso.project(mx + 16, 27, 14), iso.project(mx + 2, 27, 14)])
                ctx.fill(f, with: .color(sc))
            }
            iso.box(&ctx, x: 128, y: 8, w: 10, d: 10, h: 8, color: PixelTheme.coral)
            iso.box(&ctx, x: 126, y: 6, w: 14, d: 14, h: 14, color: PixelTheme.plant, z: 8, topColor: PixelTheme.mint)
        }, overlay: { iso in
            let p = iso.project(84, 54)
            PixelSpriteView(kind: .other, state: .working, pixelSize: 2).position(x: p.x, y: p.y - 15)
        })
    }

    private var header: some View {
        HStack(spacing: 8) {
            PixelSpriteView(kind: .other, state: .working, pixelSize: 2)
            VStack(alignment: .leading, spacing: 3) {
                Text("BOSS OFFICE").font(PixelTheme.mono(15, weight: .heavy)).foregroundStyle(PixelTheme.textPrimary)
                Text("PLAN  ·  DELEGATE  ·  REVIEW")
                    .font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
            }
            Spacer()
            PixelBadge("FULL AUTO", color: PixelTheme.lavender, filled: true)
        }
        .padding(12).background(PixelTheme.roomRoof)
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
    }

    private func projectCard(_ project: BossProjectSummary) -> some View {
        PixelCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Text(project.goal).font(PixelTheme.mono(12, weight: .heavy)).foregroundStyle(PixelTheme.textPrimary)
                    Spacer(minLength: 4)
                    PixelBadge(project.status, color: statusColor(project.status), filled: true)
                }
                if !project.brief.isEmpty {
                    Text(project.brief).font(PixelTheme.mono(9)).foregroundStyle(PixelTheme.textMuted)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(columns, id: \.0) { title, states in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(title).font(PixelTheme.mono(8, weight: .heavy)).foregroundStyle(PixelTheme.textMuted)
                                let tasks = project.tasks.filter { states.contains($0.status.lowercased()) }
                                if tasks.isEmpty {
                                    Text("—").font(PixelTheme.mono(9)).foregroundStyle(PixelTheme.textMuted).frame(maxWidth: .infinity, minHeight: 34)
                                }
                                ForEach(tasks) { task in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(task.title).font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.textPrimary).fixedSize(horizontal: false, vertical: true)
                                        if !task.assignee.isEmpty {
                                            HStack(spacing: 4) {
                                                PixelSpriteView(kind: PixelBotKind(kindString: task.assignee), pixelSize: 0.8)
                                                Text(task.assignee).font(PixelTheme.mono(7)).foregroundStyle(PixelTheme.textMuted).lineLimit(1)
                                            }
                                        }
                                    }
                                    .padding(6).frame(width: 120, alignment: .leading)
                                    .background(task.status == "failed" ? PixelTheme.crimson.opacity(0.16) : PixelTheme.bg)
                                    .overlay(Rectangle().strokeBorder(task.status == "failed" ? PixelTheme.crimson : PixelTheme.border, lineWidth: 1))
                                }
                            }
                            .padding(7).frame(width: 136, alignment: .topLeading)
                            .background(PixelTheme.roomProject.opacity(0.45))
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                        }
                    }
                }
                if !project.report.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("BOSS REPORT").font(PixelTheme.mono(8, weight: .heavy)).foregroundStyle(PixelTheme.lavender)
                        Text(project.report).font(PixelTheme.mono(9)).foregroundStyle(PixelTheme.textPrimary).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(PixelTheme.roomRoof.opacity(0.45))
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                }
                if !project.log.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("ACTIVITY").font(PixelTheme.mono(8, weight: .heavy)).foregroundStyle(PixelTheme.textMuted)
                        ForEach(Array(project.log.suffix(8).enumerated()), id: \.offset) { _, line in
                            Text("· \(line)").font(PixelTheme.mono(8)).foregroundStyle(PixelTheme.textMuted).lineLimit(2)
                        }
                    }
                }
            }
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status.lowercased() {
        case "done": PixelTheme.mint
        case "failed": PixelTheme.crimson
        case "planning", "reviewing": PixelTheme.lavender
        default: PixelTheme.gold
        }
    }
}
