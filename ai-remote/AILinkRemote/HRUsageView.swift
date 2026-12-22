import SwiftUI

struct HRUsageView: View {
    @ObservedObject var client: AILinkClient

    private let cliOrder = ["agy", "codex", "claude"]

    var body: some View {
        VStack(spacing: 0) {
            RoomBannerStrip(
                doorSign: "1F · HR",
                title: "Money Manager",
                wallColor: PixelTheme.roomHR
            )

            ScrollView {
                if let u = client.status?.usage, !(u.limits.isEmpty && u.sessions.isEmpty && (u.accounts ?? []).isEmpty) {
                    VStack(alignment: .leading, spacing: 16) {
                        if let accts = u.accounts, !accts.isEmpty {
                            hrStage(accts)
                            BudgetSummaryCard(accounts: accts)
                            accountsSection(accts)
                        }

                        if !u.limits.isEmpty && (u.accounts ?? []).isEmpty {
                            VStack(spacing: 10) {
                                ForEach(u.limits) { l in
                                    limitCard(l)
                                }
                            }
                        }

                        if !u.sessions.isEmpty {
                            SpendLedgerCard(sessions: u.sessions, peers: client.status?.peers ?? [])
                        }

                        if let at = u.updatedAt, at > 0 {
                            Text("UPDATED \(agoText(at).uppercased())")
                                .font(PixelTheme.mono(9, weight: .medium))
                                .foregroundStyle(PixelTheme.textMuted)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(14)
                } else {
                    PixelEmptyHint(
                        kind: .codex,
                        title: "No budget data yet",
                        text: "Wallet balances and session spend appear once a Claude, Codex, or agy session on your Mac has refreshed."
                    )
                    .padding(14)
                }
            }
            .background(PixelTheme.bg)
            .refreshable {
                await client.fetchStatus()
            }
        }
        .navigationTitle("HR · Money Manager")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// Angled 2D HR finance room: budget vault bars per wallet (hidden in flat 2d mode).
    private func hrStage(_ accts: [UsageAccount]) -> some View {
        let shown = Array(accts.prefix(10))
        return IsoStage(floor: CGSize(width: 150, height: 90), wallHeight: 40, wall: PixelTheme.roomHR, floorColor: PixelTheme.wood, height: 156,
                        draw: { ctx, iso, _ in
            var bw = ctx
            bw.concatenate(iso.backWallAffine(y0: 0, height: 40))
            let sign = CGRect(x: 40, y: 8, width: 70, height: 16)
            bw.fill(Path(sign), with: .color(PixelTheme.surface))
            bw.stroke(Path(sign), with: .color(PixelTheme.border), lineWidth: 2)
            ctx.draw(Text("BUDGETS").font(PixelTheme.mono(9, weight: .heavy)).foregroundColor(PixelTheme.textPrimary),
                     at: iso.project(75, 0, 40 - 16), anchor: .center)
            for (i, a) in shown.enumerated() {
                let spent = budgetSpent(a) ?? 0
                let left = max(0, 100 - spent)
                let col = i % 5, row = i / 5
                let bot = PixelBotKind(kindString: a.cli)
                let x = 16 + CGFloat(col) * 26, y = 22 + CGFloat(row) * 30
                iso.box(&ctx, x: x, y: y, w: 14, d: 14, h: 6 + CGFloat(left) * 0.40, color: bot.accentColor, lineWidth: 1.5)
                if left < 15 {
                    let warn = iso.project(x + 7, y + 7, 14 + CGFloat(left) * 0.40)
                    ctx.fill(Path(CGRect(x: warn.x - 2, y: warn.y - 2, width: 4, height: 4)), with: .color(PixelTheme.crimson))
                }
            }
        }, overlay: { _ in EmptyView() })
    }

    // MARK: - Accounts Grouped by CLI (AGY, CODEX, CLAUDE)

    @ViewBuilder
    private func accountsSection(_ accts: [UsageAccount]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(cliOrder, id: \.self) { cli in
                let groupAccounts = accts.filter { $0.cli.lowercased() == cli }
                if !groupAccounts.isEmpty {
                    cliAccountGroup(cli: cli, accounts: groupAccounts)
                }
            }

            let otherAccounts = accts.filter { !cliOrder.contains($0.cli.lowercased()) }
            if !otherAccounts.isEmpty {
                cliAccountGroup(cli: "other", accounts: otherAccounts)
            }
        }
    }

    private func cliAccountGroup(cli: String, accounts: [UsageAccount]) -> some View {
        let kind = PixelBotKind(kindString: cli)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Rectangle()
                    .fill(kind.accentColor)
                    .frame(width: 8, height: 8)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                Text("\(cli.uppercased()) WALLETS")
                    .font(PixelTheme.mono(11, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(PixelTheme.textPrimary)
                PixelBadge("\(accounts.count)", color: PixelTheme.textMuted)
            }

            ForEach(accounts) { a in
                accountCard(a)
            }
        }
    }

    private func accountCard(_ a: UsageAccount) -> some View {
        let kind = PixelBotKind(kindString: a.cli)
        let title = (a.displayName?.isEmpty == false ? a.displayName! : a.account)
        let isHighlighted = a.inTmux || a.isActiveAgy == true
        let spent = budgetSpent(a)
        let left = spent.map { max(0, 100 - $0) }
        let lowFunds = (left ?? 100) < 15

        return IsoCard(borderColor: lowFunds ? PixelTheme.crimson : (isHighlighted ? kind.accentColor : PixelTheme.border), padding: 11) {
            VStack(alignment: .leading, spacing: 9) {
                walletStrip(account: a, kind: kind, left: left)

                HStack(spacing: 10) {
                    PixelSpriteView(kind: kind, state: a.inTmux ? .working : .idle, pixelSize: 2.0)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(title)
                                .font(PixelTheme.mono(12, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .lineLimit(1)
                            if title != a.account {
                                Text(a.account)
                                    .font(PixelTheme.mono(9, weight: .regular))
                                    .foregroundStyle(PixelTheme.textMuted)
                                    .lineLimit(1)
                            }
                            if a.isActiveAgy == true {
                                PixelBadge("ACTIVE", color: kind.accentColor, filled: true)
                            }
                            if let plan = a.plan, !plan.isEmpty {
                                PixelBadge(plan.uppercased(), color: PixelTheme.lavender)
                            }
                            if a.inTmux {
                                PixelBadge("IN TMUX", color: kind.accentColor, filled: true)
                            }
                        }

                        if let email = a.email, !email.isEmpty {
                            Text(email)
                                .font(PixelTheme.mono(10, weight: .regular))
                                .foregroundStyle(PixelTheme.textMuted)
                                .lineLimit(1)
                        } else {
                            let seenText = agoText(a.at)
                            Text(a.inTmux ? "Active in tmux" : (seenText.isEmpty ? "Standby" : "Last active \(seenText)"))
                                .font(PixelTheme.mono(9, weight: .regular))
                                .foregroundStyle(PixelTheme.textMuted)
                        }
                    }
                    Spacer()
                }

                if a.limits.isEmpty {
                    Text("No budget telemetry seen yet")
                        .font(PixelTheme.mono(10, weight: .regular))
                        .foregroundStyle(PixelTheme.textMuted)
                } else {
                    let groups = limitGroups(a.limits)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(groups, id: \.key) { group in
                            if let headerTitle = group.title {
                                Text(headerTitle)
                                    .font(PixelTheme.mono(9, weight: .heavy))
                                    .tracking(0.5)
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(group.tint.opacity(0.25))
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                                    .padding(.top, group.key == groups.first?.key ? 0 : 4)
                            }
                            ForEach(group.limits) { limit in
                                BudgetRow(limit: limit)
                            }
                        }
                    }
                }
            }
        }
    }

    private func walletStrip(account: UsageAccount, kind: PixelBotKind, left: Double?) -> some View {
        HStack(spacing: 6) {
            Text("💳").font(.system(size: 12))
            Text("\(account.cli.uppercased()) WALLET")
                .font(PixelTheme.mono(9.5, weight: .heavy))
                .tracking(0.8)
                .foregroundStyle(PixelTheme.textPrimary)
            Text(planLabel(account))
                .font(PixelTheme.mono(8, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary.opacity(0.72))
                .lineLimit(1)
            Spacer(minLength: 4)
            if let left {
                BudgetWarningChip(left: left)
                Text("\(Int(left.rounded()))% LEFT")
                    .font(PixelTheme.mono(9.5, weight: .heavy))
                    .foregroundStyle(PixelTheme.textPrimary)
            } else {
                Text("NO DATA")
                    .font(PixelTheme.mono(8.5, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary.opacity(0.72))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(kind.accentColor.opacity(0.55))
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
    }

    // MARK: - Limit Grouping & Labels

    private struct LimitGroup {
        let key: String
        let title: String?
        let tint: Color
        let limits: [AccountLimit]
    }

    private func limitGroups(_ limits: [AccountLimit]) -> [LimitGroup] {
        var order: [String] = []
        var byKey: [String: [AccountLimit]] = [:]

        for raw in limits {
            let parsed = splitGroupAndName(raw)
            let k = parsed.group
            if byKey[k] == nil { order.append(k) }
            byKey[k, default: []].append(parsed.limit)
        }

        return order.map { k in
            let title: String?
            let tint: Color
            switch k.lowercased() {
            case "gem", "gemini":
                title = "GEMINI MODELS"
                tint = PixelTheme.sky
            case "c+g", "claude+gpt", "clau/gpt":
                title = "CLAUDE + GPT MODELS"
                tint = PixelTheme.coral
            case "":
                title = nil
                tint = PixelTheme.border
            default:
                title = k.uppercased()
                tint = PixelTheme.lavender
            }
            return LimitGroup(key: k, title: title, tint: tint, limits: byKey[k] ?? [])
        }
    }

    private func splitGroupAndName(_ l: AccountLimit) -> (group: String, limit: AccountLimit) {
        if let g = l.group, !g.isEmpty {
            return (g, l)
        }
        let parts = l.name.split(separator: " ", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            let prefix = parts[0].lowercased()
            if prefix == "gem" || prefix == "gemini" || prefix == "c+g" || prefix == "claude+gpt" || prefix == "clau/gpt" {
                let normalized = AccountLimit(name: parts[1], pct: l.pct, resetsAt: l.resetsAt, group: parts[0], off: l.off)
                return (parts[0], normalized)
            }
        }
        return ("", l)
    }

    // MARK: - Fallback Limit Card

    private func limitCard(_ l: UsageLimit) -> some View {
        let title = ["five_hour": "5-HOUR BUDGET", "seven_day": "WEEKLY BUDGET", "spend_limit": "SPEND BUDGET"][l.kind] ?? l.kind.uppercased()
        let spent = min(100, max(0, l.percentUsed))
        let left = 100 - spent
        let payday = paydayCountdown(l.resetsAt)
        return IsoCard(borderColor: left < 15 ? PixelTheme.crimson : PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title)
                        .font(PixelTheme.mono(11, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                    Spacer()
                    BudgetWarningChip(left: left)
                    Text("\(Int(left.rounded()))% LEFT")
                        .font(PixelTheme.mono(16, weight: .heavy))
                        .foregroundStyle(spendColor(left: left))
                }
                SpendBar(spent: spent, height: 14)
                HStack {
                    Text("SPENT \(Int(spent.rounded()))%")
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    if !payday.isEmpty {
                        Text("💰 payday \(payday)")
                            .font(PixelTheme.mono(9, weight: .medium))
                            .foregroundStyle(PixelTheme.textMuted)
                    }
                }
            }
        }
    }
}

// MARK: - Money Management Helpers & Dashboard Cards (CONTRACT §20)

private func limitDisplayLabel(_ name: String) -> String {
    switch name.lowercased() {
    case "5h", "five_hour": return "5-HOUR"
    case "wk", "week", "weekly", "seven_day": return "WEEKLY"
    case "mo", "month", "monthly": return "MONTHLY"
    case "dy", "day", "daily", "1d": return "DAILY"
    case "$", "spend_limit": return "SPEND"
    default: return name.uppercased()
    }
}

private func budgetSpent(_ account: UsageAccount) -> Double? {
    let live = account.limits.filter { $0.off != true }
    guard let worst = live.map(\.pct).max() else { return nil }
    return min(100, max(0, worst))
}

private func planLabel(_ account: UsageAccount) -> String {
    let names = account.limits.filter { $0.off != true }.map { limitDisplayLabel($0.name) }
    var seen: [String] = []
    for n in names where !seen.contains(n) { seen.append(n) }
    return seen.isEmpty ? "PLAN ?" : seen.prefix(3).joined(separator: " + ")
}

private func spendColor(left: Double) -> Color {
    if left < 15 { return PixelTheme.crimson }
    if left < 40 { return PixelTheme.gold }
    return PixelTheme.mint
}

private func paydayCountdown(_ ms: Double?) -> String {
    guard let ms, ms > 0 else { return "" }
    let s = ms / 1000 - Date().timeIntervalSince1970
    if s <= 0 { return "now" }
    let h = Int(s / 3600)
    let m = Int(s.truncatingRemainder(dividingBy: 3600) / 60)
    if h >= 24 {
        let f = DateFormatter()
        f.dateFormat = "EEE HH:mm"
        return f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }
    return h > 0 ? "\(h)h \(m)m" : "\(m)m"
}

private struct BudgetWarningChip: View {
    let left: Double
    var body: some View {
        if left <= 0 {
            PixelBadge("EMPTY", color: PixelTheme.crimson, filled: true)
        } else if left < 15 {
            PixelBadge("⚠ LOW", color: PixelTheme.crimson, filled: true)
        } else if left < 40 {
            PixelBadge("WATCH", color: PixelTheme.gold)
        }
    }
}

private struct SpendBar: View {
    let spent: Double
    var height: CGFloat = 11
    var body: some View {
        let frac = min(1, max(0, spent / 100))
        let left = 100 - spent
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(PixelTheme.bg)
                Rectangle()
                    .fill(spendColor(left: left))
                    .frame(width: max(0, geo.size.width * frac))
                Canvas { ctx, size in
                    for i in 1..<10 {
                        let x = size.width * CGFloat(i) / 10
                        ctx.fill(Path(CGRect(x: x - 0.5, y: size.height - 3, width: 1, height: 3)), with: .color(PixelTheme.border.opacity(0.45)))
                    }
                }
                Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5)
            }
        }
        .frame(height: height)
    }
}

private struct BudgetRow: View {
    let limit: AccountLimit

    var body: some View {
        if limit.off == true {
            HStack(spacing: 8) {
                Text(limitDisplayLabel(limit.name))
                    .font(PixelTheme.mono(10, weight: .bold))
                    .foregroundStyle(PixelTheme.textMuted)
                    .frame(width: 62, alignment: .leading)
                PixelBadge("OFF", color: PixelTheme.textMuted)
                Spacer()
            }
        } else {
            let spent = min(100, max(0, limit.pct))
            let left = 100 - spent
            let payday = paydayCountdown(limit.resetsAt)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(limitDisplayLabel(limit.name))
                        .font(PixelTheme.mono(9.5, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                        .frame(width: 58, alignment: .leading)
                        .lineLimit(1)
                    SpendBar(spent: spent)
                        .frame(minWidth: 72)
                    Text("-\(Int(spent.rounded()))%")
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .frame(width: 34, alignment: .trailing)
                    Text(left <= 0 ? "EMPTY" : "\(Int(left.rounded()))% L")
                        .font(PixelTheme.mono(9, weight: .heavy))
                        .foregroundStyle(spendColor(left: left) == PixelTheme.mint ? PixelTheme.textPrimary : spendColor(left: left))
                        .frame(width: 44, alignment: .trailing)
                }
                if !payday.isEmpty {
                    Text("💰 next payday \(payday)")
                        .font(PixelTheme.mono(8.5, weight: .medium))
                        .foregroundStyle(left <= 0 ? PixelTheme.crimson : PixelTheme.textMuted)
                        .padding(.leading, 64)
                }
            }
        }
    }
}

private struct BudgetSummaryCard: View {
    let accounts: [UsageAccount]

    var body: some View {
        let rows = accounts.compactMap { a in budgetSpent(a).map { (a, $0) } }
        let total = Double(rows.count) * 100
        let spent = rows.reduce(0) { $0 + $1.1 }
        let left = max(0, total - spent)
        let leftPct = total > 0 ? left / total * 100 : 100
        let low = rows.filter { 100 - $0.1 < 15 }
        let soonest = accounts.flatMap(\.limits)
            .filter { $0.off != true && ($0.resetsAt ?? 0) > 0 }
            .compactMap(\.resetsAt)
            .min()

        IsoCard(borderColor: low.isEmpty ? PixelTheme.border : PixelTheme.crimson, backgroundColor: PixelTheme.roomHR.opacity(0.72), padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("🏦").font(.system(size: 14))
                    Text("COMPANY BUDGET")
                        .font(PixelTheme.mono(11, weight: .heavy))
                        .tracking(0.8)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    if let soonest {
                        let d = paydayCountdown(soonest)
                        if !d.isEmpty {
                            Text("PAYDAY \(d)")
                                .font(PixelTheme.mono(8.5, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(PixelTheme.surface)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        }
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("LEFT").font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
                        Text("\(Int(left.rounded())) CR")
                            .font(PixelTheme.mono(22, weight: .heavy))
                            .foregroundStyle(spendColor(left: leftPct))
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("SPENT").font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
                        Text("\(Int(spent.rounded())) CR")
                            .font(PixelTheme.mono(15, weight: .heavy))
                            .foregroundStyle(PixelTheme.textPrimary)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("CAP").font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
                        Text("\(Int(total.rounded())) CR")
                            .font(PixelTheme.mono(15, weight: .heavy))
                            .foregroundStyle(PixelTheme.textMuted)
                    }
                    Spacer()
                    if low.isEmpty {
                        PixelBadge("FUNDED", color: PixelTheme.mint)
                    } else {
                        PixelBadge("⚠ \(low.count) LOW", color: PixelTheme.crimson, filled: true)
                    }
                }

                SpendBar(spent: total > 0 ? spent / total * 100 : 0, height: 14)

                Text("1 wallet = 100 CR budget. Fullest live limit counts as spent.")
                    .font(PixelTheme.mono(8, weight: .regular))
                    .foregroundStyle(PixelTheme.textMuted)

                if !low.isEmpty {
                    let names = low.map { "\($0.0.displayName ?? $0.0.account) (\(Int((100 - $0.1).rounded()))%)" }.joined(separator: " · ")
                    Text("Near empty: \(names)")
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.crimson)
                }
            }
        }
    }
}

private struct SpendLedgerCard: View {
    let sessions: [UsageSession]
    let peers: [PeerInfo]

    private func sessionCli(for s: UsageSession) -> String {
        if let c = s.cli?.lowercased(), !c.isEmpty { return c }
        if let peer = peers.first(where: { $0.id == s.id || $0.name == s.name }) {
            return peer.cli.lowercased()
        }
        let combined = "\(s.name) \(s.model)".lowercased()
        if combined.contains("agy") || combined.contains("gemini") { return "agy" }
        if combined.contains("codex") || combined.contains("gpt") || combined.contains("o3") || combined.contains("o4") { return "codex" }
        if combined.contains("claude") || combined.contains("opus") || combined.contains("sonnet") || combined.contains("haiku") { return "claude" }
        return "other"
    }

    private func human(_ n: Double) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", n / 1_000_000) : n >= 1000 ? String(format: "%.0fk", n / 1000) : "\(Int(n))"
    }

    var body: some View {
        let totalCost = sessions.compactMap(\.costUsd).reduce(0, +)
        let sorted = sessions.sorted { ($0.costUsd ?? $0.ctxPct) > ($1.costUsd ?? $1.ctxPct) }

        IsoCard(borderColor: PixelTheme.border, padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("📒").font(.system(size: 13))
                    Text("LEDGER · WHO USED WHAT")
                        .font(PixelTheme.mono(10.5, weight: .heavy))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    if totalCost > 0 {
                        PixelBadge(String(format: "$%.2f", totalCost), color: PixelTheme.mint, filled: true)
                    } else {
                        Text("\(sessions.count) SESS")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                    }
                }

                HStack(spacing: 6) {
                    Text("SESSION").frame(maxWidth: .infinity, alignment: .leading)
                    Text("MODEL").frame(width: 82, alignment: .leading)
                    Text("SPEND / CTX").frame(width: 80, alignment: .trailing)
                }
                .font(PixelTheme.mono(8, weight: .heavy))
                .foregroundStyle(PixelTheme.textMuted)
                .padding(.horizontal, 4)

                Rectangle().fill(PixelTheme.border).frame(height: 1.5)

                ForEach(Array(sorted.enumerated()), id: \.element.id) { i, s in
                    let kind = PixelBotKind(kindString: sessionCli(for: s))
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Rectangle()
                                .fill(kind.accentColor)
                                .frame(width: 7, height: 7)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                            Text(s.name).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text(s.model)
                            .font(PixelTheme.mono(8.5, weight: .medium))
                            .foregroundStyle(PixelTheme.textMuted)
                            .lineLimit(1)
                            .frame(width: 82, alignment: .leading)

                        VStack(alignment: .trailing, spacing: 1) {
                            if let c = s.costUsd {
                                Text(String(format: "−$%.2f", c))
                                    .font(PixelTheme.mono(9.5, weight: .heavy))
                                    .foregroundStyle(PixelTheme.textPrimary)
                            }
                            Text("\(Int(s.ctxPct))% · \(human(s.ctxUsed))")
                                .font(PixelTheme.mono(8, weight: .medium))
                                .foregroundStyle(PixelTheme.levelColor(s.ctxPct))
                        }
                        .frame(width: 80, alignment: .trailing)
                    }
                    .font(PixelTheme.mono(9.5, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
                    .background(i % 2 == 0 ? PixelTheme.bg.opacity(0.6) : Color.clear)
                }
            }
        }
    }
}
