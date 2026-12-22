import SwiftUI
import AILinkMacCore

extension PixelBotState {
    init(_ state: CrewState) {
        switch state {
        case .idle: self = .idle
        case .working: self = .working
        case .waiting: self = .waiting
        }
    }
}

// MARK: - CrewView (LOBBY Reception Directory)

public struct CrewView: View {
    @ObservedObject public var monitor: LinkMonitor
    public let onSelectWorker: (OfficeWorker) -> Void
    public let onOpenStudio: () -> Void
    public let onRideTo: (BuildingPlace) -> Void

    public init(
        monitor: LinkMonitor,
        onSelectWorker: @escaping (OfficeWorker) -> Void = { _ in },
        onOpenStudio: @escaping () -> Void = {},
        onRideTo: @escaping (BuildingPlace) -> Void = { _ in }
    ) {
        self.monitor = monitor
        self.onSelectWorker = onSelectWorker
        self.onOpenStudio = onOpenStudio
        self.onRideTo = onRideTo
    }

    private var waitingCount: Int {
        monitor.allWorkers.filter { $0.state == .waiting }.count
    }

    private var directoryFloors: [LobbyDirectoryFloor] {
        let rooms = monitor.officeRooms
        let workers = monitor.allWorkers
        let bosses = workers.filter(\.isBoss)
        let meetingMembers = monitor.room?.members ?? []
        let meetingWorkers = workers.filter { meetingMembers.contains($0.name) }
        var floors = [
            LobbyDirectoryFloor(
                floor: BuildingPlace.boss.floorNumber(in: rooms), name: "BOSS",
                workerCount: bosses.count, waiting: bosses.contains { $0.state == .waiting }, place: .boss
            ),
            LobbyDirectoryFloor(
                floor: BuildingPlace.meeting.floorNumber(in: rooms), name: "MEETING · SERVER",
                workerCount: meetingMembers.count, waiting: meetingWorkers.contains { $0.state == .waiting }, place: .meeting
            ),
        ]
        floors.append(contentsOf: rooms.enumerated().reversed().map { index, room in
            let roomWorkers = workers.filter { $0.roomId == room.id && !$0.isBoss }
            return LobbyDirectoryFloor(
                floor: BuildingPlace.project(room.id).floorNumber(in: rooms), name: room.name,
                workerCount: roomWorkers.count, waiting: roomWorkers.contains { $0.state == .waiting }, place: .project(room.id)
            )
        })
        floors.append(LobbyDirectoryFloor(
            floor: BuildingPlace.lobby.floorNumber(in: rooms), name: "LOBBY · HR",
            workerCount: 0, waiting: false, place: .lobby
        ))
        return floors.sorted { $0.floor > $1.floor }
    }

    private var directoryBoard: some View {
        PixelCard(borderColor: PixelTheme.border, backgroundColor: PixelTheme.roomHR.opacity(0.75), padding: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    PixelIcon(kind: .room, color: PixelTheme.textPrimary, pixelSize: 1.2)
                    Text("LOBBY DIRECTORY")
                        .font(PixelTheme.mono(10, weight: .heavy))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    Text("CLICK TO RIDE")
                        .font(PixelTheme.mono(8, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                }
                ForEach(directoryFloors) { row in
                    Button { onRideTo(row.place) } label: {
                        HStack(spacing: 6) {
                            Text("\(row.floor)F")
                                .font(PixelTheme.mono(9, weight: .heavy))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .frame(width: 24, alignment: .leading)
                            Text(row.name)
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(row.workerCount) WORKERS")
                                .font(PixelTheme.mono(8, weight: .medium))
                                .foregroundStyle(PixelTheme.textMuted)
                            if row.waiting {
                                Text("!")
                                    .font(PixelTheme.mono(9, weight: .heavy))
                                    .foregroundStyle(PixelTheme.surface)
                                    .frame(width: 13, height: 13)
                                    .background(PixelTheme.crimson)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                            }
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PixelTheme.surface.opacity(0.55))
                        .overlay(Rectangle().strokeBorder(PixelTheme.border.opacity(0.55), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ride to floor \(row.floor), \(row.name), \(row.workerCount) workers\(row.waiting ? ", worker waiting" : "")")
                }
            }
        }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                LobbyStage(monitor: monitor, onOpenWorker: onSelectWorker)
                directoryBoard
                headerBar

                if monitor.allWorkers.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(monitor.allWorkers) { worker in
                            ReceptionWorkerCard(
                                worker: worker,
                                roomName: roomName(for: worker),
                                accountLabel: accountDisplayName(for: worker),
                                onSelect: { onSelectWorker(worker) }
                            )
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
            .padding(14)
        }
    }

    private func accountDisplayName(for worker: OfficeWorker) -> String {
        monitor.accounts.first(where: {
            $0.cli.lowercased() == worker.cli.lowercased() &&
            $0.account.lowercased() == worker.account.lowercased()
        })?.displayName ?? worker.account
    }

    private func roomName(for worker: OfficeWorker) -> String {
        if let rid = worker.roomId,
           let room = monitor.officeRooms.first(where: { $0.id == rid }) {
            return room.name
        }
        return monitor.officeRooms.first?.name ?? "Studio"
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            PixelIcon(kind: .room, color: PixelTheme.textPrimary, pixelSize: 1.75)
            Text("WORKER DIRECTORY")
                .font(PixelTheme.mono(11, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(PixelTheme.textPrimary)

            PixelBadge("\(monitor.allWorkers.count)", color: PixelTheme.textMuted)

            if waitingCount > 0 {
                PixelBadge("!\(waitingCount) WAITING", color: PixelTheme.crimson, filled: true)
            }

            Spacer()

            PixelButton("GO TO STUDIO", icon: .play, tone: .accent(PixelTheme.sky)) {
                onOpenStudio()
            }
        }
    }

    private var emptyState: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 24) {
            VStack(spacing: 14) {
                PixelSpriteView(kind: .claude, state: .idle, pixelSize: 4)
                Text("NO WORKERS HIRED YET")
                    .font(PixelTheme.mono(12, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                Text("Open a Studio on Floor 2 or visit HR to hire your first assistant.")
                    .font(PixelTheme.mono(11, weight: .regular))
                    .foregroundStyle(PixelTheme.textMuted)
                    .multilineTextAlignment(.center)
                PixelButton("OPEN STUDIO", icon: .play, tone: .accent(PixelTheme.mint)) {
                    onOpenStudio()
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private struct LobbyDirectoryFloor: Identifiable {
    let floor: Int
    let name: String
    let workerCount: Int
    let waiting: Bool
    let place: BuildingPlace
    var id: Int { floor }
}

private struct ReceptionWorkerCard: View {
    let worker: OfficeWorker
    let roomName: String
    let accountLabel: String
    let onSelect: () -> Void

    private var botKind: PixelBotKind {
        PixelBotKind(kindString: worker.cli)
    }

    private var stateColor: Color {
        switch worker.state {
        case .waiting: return PixelTheme.crimson
        case .working: return PixelTheme.gold
        case .idle: return PixelTheme.textMuted
        }
    }

    private var stateLabel: String {
        switch worker.state {
        case .waiting: return "WAITING"
        case .working: return "WORKING"
        case .idle: return "IDLE"
        }
    }

    private var lastPreview: String {
        guard let last = worker.messages.last?.text.trimmingCharacters(in: .whitespacesAndNewlines),
              !last.isEmpty else {
            return "No messages yet · click to open chat"
        }
        return last.replacingOccurrences(of: "\n", with: " ")
    }

    var body: some View {
        Button(action: onSelect) {
            PixelCard(
                borderColor: worker.state == .waiting ? PixelTheme.crimson : PixelTheme.border,
                padding: 10,
                enableHover: true
            ) {
                HStack(spacing: 12) {
                    PixelSpriteView(
                        kind: botKind,
                        state: PixelBotState(worker.state),
                        pixelSize: 3
                    )

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(worker.name)
                                .font(PixelTheme.mono(13, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .lineLimit(1)

                            PixelBadge(worker.cli, color: botKind.accentColor)
                            PixelBadge(roomName, color: PixelTheme.roomProject)
                            PixelBadge(accountLabel, color: PixelTheme.roomHR)
                        }

                        Text(lastPreview)
                            .font(PixelTheme.mono(10, weight: .regular))
                            .foregroundStyle(PixelTheme.textMuted)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    VStack(alignment: .trailing, spacing: 6) {
                        PixelBadge(stateLabel, color: stateColor, filled: worker.state == .waiting)
                        Text("OPEN →")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                    }
                }
            }
        }
        .buttonStyle(PixelRowPressStyle(flashColor: botKind.accentColor))
    }
}

public struct PixelRowPressStyle: ButtonStyle {
    public let flashColor: Color

    public init(flashColor: Color) {
        self.flashColor = flashColor
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(
                Rectangle()
                    .fill(configuration.isPressed ? flashColor.opacity(0.28) : Color.clear)
                    .allowsHitTesting(false)
            )
            .offset(x: configuration.isPressed ? 1 : 0, y: configuration.isPressed ? 1 : 0)
    }
}

// MARK: - AccountsView (HR)

public struct AccountsView: View {
    @ObservedObject public var monitor: LinkMonitor
    @Binding public var showNewSheet: Bool
    public let onHiredInRoom: (String) -> Void

    @State private var confirmDeleteId: String?
    @State private var inlineError: String?
    @State private var hireTarget: UsageAccount?
    @State private var newAccountCli: String = "claude"
    @State private var newAccountNonce: Int = 0

    public init(
        monitor: LinkMonitor,
        showNewSheet: Binding<Bool>,
        onHiredInRoom: @escaping (String) -> Void = { _ in }
    ) {
        self.monitor = monitor
        self._showNewSheet = showNewSheet
        self.onHiredInRoom = onHiredInRoom
    }

    private let cliGroups = ["claude", "codex", "agy"]

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                PixelIcon(kind: .accounts, color: PixelTheme.textPrimary, pixelSize: 1.75)
                Text("HR · MONEY MANAGER")
                    .font(PixelTheme.mono(11, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(PixelTheme.textPrimary)
                Spacer()
                PixelButton("NEW ACCOUNT", icon: .plus, tone: .accent(PixelTheme.mint)) {
                    hireTarget = nil
                    newAccountCli = "claude"
                    newAccountNonce += 1
                    showNewSheet = true
                }
            }

            if let inlineError {
                PixelCard(borderColor: PixelTheme.crimson, padding: 8) {
                    HStack {
                        Text(inlineError)
                            .font(PixelTheme.mono(11, weight: .medium))
                            .foregroundStyle(PixelTheme.textPrimary)
                        Spacer()
                        Button("×") { self.inlineError = nil }
                            .buttonStyle(.plain)
                            .font(PixelTheme.mono(12, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                    }
                }
            }

            BudgetSummaryCard(accounts: monitor.accounts)

            if showNewSheet {
                NewAccountCreatorCard(
                    monitor: monitor,
                    isPresented: $showNewSheet,
                    initialCli: newAccountCli,
                    resetNonce: newAccountNonce
                )
            }

            if let target = hireTarget {
                HireFromAccountCard(
                    monitor: monitor,
                    cli: target.cli,
                    account: target.account,
                    onCancel: { hireTarget = nil },
                    onHired: { roomId in
                        hireTarget = nil
                        onHiredInRoom(roomId)
                    }
                )
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(cliGroups, id: \.self) { cli in
                        let groupAccounts = monitor.accounts.filter { $0.cli.lowercased() == cli }
                        if !groupAccounts.isEmpty || !monitor.accounts.isEmpty {
                            accountGroupSection(cli: cli, accounts: groupAccounts)
                        }
                    }

                    let otherAccounts = monitor.accounts.filter { !cliGroups.contains($0.cli.lowercased()) }
                    if !otherAccounts.isEmpty {
                        accountGroupSection(cli: "other", accounts: otherAccounts)
                    }

                    if !monitor.officeWorkers.isEmpty {
                        SpendLedgerCard(monitor: monitor)
                    }

                    if monitor.accounts.isEmpty && !showNewSheet {
                        PixelCard(borderColor: PixelTheme.border, padding: 20) {
                            VStack(spacing: 10) {
                                PixelSpriteView(kind: .codex, state: .idle, pixelSize: 3)
                                Text("NO ACCOUNTS CONFIGURED")
                                    .font(PixelTheme.mono(12, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                Text("Create an account profile to assign isolated credentials to office workers.")
                                    .font(PixelTheme.mono(11))
                                    .foregroundStyle(PixelTheme.textMuted)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .padding(14)
    }

    private func accountGroupSection(cli: String, accounts: [UsageAccount]) -> some View {
        let kind = PixelBotKind(kindString: cli)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Rectangle()
                    .fill(kind.accentColor)
                    .frame(width: 8, height: 8)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                Text(cli.uppercased())
                    .font(PixelTheme.mono(11, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(PixelTheme.textPrimary)
                PixelBadge("\(accounts.count)", color: PixelTheme.textMuted)
                Spacer()
                PixelButton("ADD ACCOUNT", icon: .plus, tone: .accent(kind.accentColor)) {
                    hireTarget = nil
                    newAccountCli = cli
                    newAccountNonce += 1
                    showNewSheet = true
                }
            }

            if accounts.isEmpty {
                Text("No \(cli) accounts yet")
                    .font(PixelTheme.mono(10, weight: .regular))
                    .foregroundStyle(PixelTheme.textMuted)
                    .padding(.vertical, 4)
            } else {
                ForEach(accounts) { account in
                    AccountCard(
                        monitor: monitor,
                        account: account,
                        botKind: kind,
                        isConfirmingDelete: confirmDeleteId == account.id,
                        onHireHere: {
                            showNewSheet = false
                            hireTarget = account
                        },
                        onRequestDelete: { confirmDeleteId = account.id },
                        onCancelDelete: { confirmDeleteId = nil },
                        onConfirmDelete: {
                            if let err = monitor.removeAccount(cli: account.cli, account: account.account) {
                                inlineError = err
                            }
                            confirmDeleteId = nil
                        }
                    )
                }
            }
        }
    }
}

private struct AccountCard: View {
    @ObservedObject var monitor: LinkMonitor
    let account: UsageAccount
    let botKind: PixelBotKind
    let isConfirmingDelete: Bool
    let onHireHere: () -> Void
    let onRequestDelete: () -> Void
    let onCancelDelete: () -> Void
    let onConfirmDelete: () -> Void

    @State private var isRenaming = false
    @State private var renameDraft = ""
    @State private var renameError: String?
    @FocusState private var renameFocused: Bool

    var body: some View {
        IsoCard(
            borderColor: isConfirmingDelete ? PixelTheme.crimson : (account.isActiveAgy ? botKind.accentColor : PixelTheme.border),
            padding: 10
        ) {
            VStack(alignment: .leading, spacing: 8) {
                walletStrip
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(botKind.accentColor)
                        .frame(width: 8, height: 8)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))

                    VStack(alignment: .leading, spacing: 2) {
                        if isRenaming {
                            HStack(spacing: 6) {
                                TextField("Display name", text: $renameDraft)
                                    .textFieldStyle(.plain)
                                    .font(PixelTheme.mono(12, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 4)
                                    .background(PixelTheme.bg)
                                    .overlay(Rectangle().strokeBorder(renameError != nil ? PixelTheme.crimson : PixelTheme.border, lineWidth: 2))
                                    .frame(maxWidth: 180)
                                    .focused($renameFocused)
                                    .onSubmit { submitRename() }
                                    .onExitCommand { cancelRename() }
                                    .onChange(of: renameDraft) { _, _ in renameError = nil }

                                PixelButton(icon: .check, tone: .accent(PixelTheme.mint)) {
                                    submitRename()
                                }
                                PixelButton("×", tone: .neutral) {
                                    cancelRename()
                                }
                            }
                        } else {
                            HStack(spacing: 6) {
                                Text(account.displayName)
                                    .font(PixelTheme.mono(13, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .lineLimit(1)
                                    .help("Double-click to rename")
                                    .onTapGesture(count: 2) { beginRename() }

                                if account.displayName != account.account {
                                    Text(account.account)
                                        .font(PixelTheme.mono(9, weight: .regular))
                                        .foregroundStyle(PixelTheme.textMuted)
                                        .lineLimit(1)
                                }

                                if account.isActiveAgy {
                                    PixelBadge("ACTIVE", color: botKind.accentColor, filled: true)
                                }

                                if let plan = account.plan, !plan.isEmpty {
                                    PixelBadge(plan.uppercased(), color: PixelTheme.lavender)
                                }
                            }
                        }

                        if let renameError {
                            Text(renameError)
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.crimson)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if let email = account.email, !email.isEmpty {
                            Text(email)
                                .font(PixelTheme.mono(10, weight: .regular))
                                .foregroundStyle(PixelTheme.textMuted)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    if !isRenaming {
                        Button(action: beginRename) {
                            HStack(spacing: 4) {
                                Image(systemName: "pencil")
                                    .font(.system(size: 9, weight: .bold))
                                Text("RENAME")
                                    .font(PixelTheme.mono(9, weight: .bold))
                            }
                            .foregroundStyle(PixelTheme.textPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(PixelTheme.bg)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                        .help("Rename display name")
                    }

                    if account.email == nil {
                        PixelButton("LOG IN", icon: .play, tone: .accent(PixelTheme.gold)) {
                            monitor.openLogin(cli: account.cli, account: account.account)
                        }
                        .help("Open a Terminal window to sign in to this account")
                    }

                    PixelButton("HIRE HERE", icon: .plus, tone: .accent(botKind.accentColor), action: onHireHere)

                    if account.account.lowercased() != "main" {
                        Button(action: onRequestDelete) {
                            Text("×")
                                .font(PixelTheme.mono(13, weight: .bold))
                                .foregroundStyle(isConfirmingDelete ? PixelTheme.crimson : PixelTheme.textMuted)
                                .padding(.horizontal, 4)
                        }
                        .buttonStyle(.plain)
                        .help("Remove account")
                    }
                }

                if isConfirmingDelete {
                    VStack(alignment: .leading, spacing: 6) {
                        let emailPart = (account.email?.isEmpty == false) ? " (\(account.email!))" : ""
                        Text("ARE YOU SURE? Delete \(account.cli)·\(account.account)\(emailPart)?")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            PixelButton("YES, DELETE", tone: .danger, action: onConfirmDelete)
                            PixelButton("CANCEL", tone: .neutral, action: onCancelDelete)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PixelTheme.crimson.opacity(0.14))
                    .overlay(Rectangle().strokeBorder(PixelTheme.crimson, lineWidth: 2))
                }

                if !account.limits.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(limitGroups(account.limits), id: \.key) { group in
                            if let title = group.title {
                                Text(title)
                                    .font(PixelTheme.mono(9, weight: .heavy))
                                    .tracking(0.5)
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(group.tint.opacity(0.25))
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                                    .padding(.top, group.key == limitGroups(account.limits).first?.key ? 0 : 4)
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

    /// Top of the "bank card": CLI colour strip, chip, plan name and how much is left in the wallet.
    private var walletStrip: some View {
        let spent = budgetSpent(account)
        let left = spent.map { max(0, 100 - $0) }
        return HStack(spacing: 8) {
            Text("💳")
                .font(.system(size: 13))
            Text("\(account.cli.uppercased()) WALLET")
                .font(PixelTheme.mono(10, weight: .heavy))
                .tracking(1)
                .foregroundStyle(PixelTheme.textPrimary)
            Text(planLabel(account))
                .font(PixelTheme.mono(8, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary.opacity(0.7))
            Spacer(minLength: 4)
            if let left {
                BudgetWarningChip(left: left)
                Text("\(Int(left.rounded()))% LEFT")
                    .font(PixelTheme.mono(10, weight: .heavy))
                    .foregroundStyle(PixelTheme.textPrimary)
            } else {
                Text("NO BUDGET DATA")
                    .font(PixelTheme.mono(9, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary.opacity(0.7))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(botKind.accentColor.opacity(0.55))
        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
    }

    private func beginRename() {
        renameDraft = account.displayName == account.account ? "" : account.displayName
        if renameDraft.isEmpty {
            renameDraft = account.account
        }
        renameError = nil
        isRenaming = true
        DispatchQueue.main.async {
            renameFocused = true
        }
    }

    private func cancelRename() {
        isRenaming = false
        renameError = nil
        renameFocused = false
    }

    private func submitRename() {
        if let err = monitor.renameAccount(cli: account.cli, account: account.account, to: renameDraft) {
            renameError = err
        } else {
            renameError = nil
            isRenaming = false
            renameFocused = false
        }
    }
}

private struct HireFromAccountCard: View {
    @ObservedObject var monitor: LinkMonitor
    let cli: String
    let account: String
    let onCancel: () -> Void
    let onHired: (String) -> Void

    @State private var workerName: String = ""
    @State private var nameSeed = 0
    @State private var selectedRoomId: String = ""
    @State private var folder: String = ""

    private var botKind: PixelBotKind {
        PixelBotKind(kindString: cli)
    }

    var body: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("HIRE WITH")
                        .font(PixelTheme.mono(11, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    PixelBadge(cli, color: botKind.accentColor)
                    PixelBadge(displayAccountName, color: PixelTheme.roomHR)
                    Spacer()
                    Button("×", action: onCancel)
                        .buttonStyle(.plain)
                        .font(PixelTheme.mono(14, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                }

                HStack(spacing: 8) {
                    Text("NAME")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                    TextField("Worker name", text: $workerName)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(11, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    Button {
                        nameSeed += 1
                        workerName = Parsers.suggestWorkerName(cli: cli, existing: monitor.officeWorkers.map(\.name), seed: nameSeed)
                    } label: {
                        Text("🎲").padding(.horizontal, 6).padding(.vertical, 4)
                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                }

                if !monitor.officeRooms.isEmpty {
                    HStack(spacing: 6) {
                        Text("ROOM")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textMuted)
                        ForEach(monitor.officeRooms) { room in
                            let sel = selectedRoomId == room.id
                            let colors = PixelTheme.projectRoomColors
                            let roomColor = colors.isEmpty ? PixelTheme.roomProject : colors[room.colorIndex % colors.count]
                            Button {
                                selectedRoomId = room.id
                                if !room.folder.isEmpty {
                                    folder = room.folder
                                }
                            } label: {
                                Text(room.name)
                                    .font(PixelTheme.mono(10, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(sel ? roomColor : PixelTheme.bg)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2 : 1.5))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer(minLength: 0)
                    }
                }

                FolderPicker(
                    title: "ROOM FOLDER",
                    folder: $folder,
                    recent: monitor.recentFolders
                )

                HStack {
                    Spacer()
                    PixelButton("CANCEL", tone: .neutral, action: onCancel)
                    PixelButton("HIRE IN ROOM", icon: .plus, tone: .accent(PixelTheme.mint)) {
                        let targetRoom = selectedRoomId.isEmpty ? (monitor.officeRooms.first?.id ?? "") : selectedRoomId
                        let targetDir = folder.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.path : folder
                        monitor.hireOfficeWorker(
                            name: workerName,
                            cli: cli,
                            workingDir: targetDir,
                            account: account,
                            roomId: targetRoom.isEmpty ? nil : targetRoom
                        )
                        onHired(targetRoom)
                    }
                }
            }
        }
        .onAppear {
            resetDefaults()
        }
        .onChange(of: "\(cli):\(account)") { _, _ in
            resetDefaults()
        }
    }

    private var displayAccountName: String {
        monitor.accounts.first(where: {
            $0.cli.lowercased() == cli.lowercased() &&
            $0.account.lowercased() == account.lowercased()
        })?.displayName ?? account
    }

    private func resetDefaults() {
        nameSeed = 0
        workerName = Parsers.suggestWorkerName(cli: cli, existing: monitor.officeWorkers.map(\.name), seed: 0)
        let initialRoom = monitor.officeRooms.first(where: { $0.id == monitor.selectedRoomId }) ?? monitor.officeRooms.first
        selectedRoomId = initialRoom?.id ?? ""
        let roomFolder = initialRoom?.folder ?? ""
        folder = roomFolder.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.path : roomFolder
    }
}

/// Usage limits split by model group (agy reports Gemini and Claude+GPT separately), in first-seen order.
private struct LimitGroup {
    let key: String
    let title: String?
    let tint: Color
    let limits: [AccountLimit]
}

private func limitGroups(_ limits: [AccountLimit]) -> [LimitGroup] {
    var order: [String] = []
    var byKey: [String: [AccountLimit]] = [:]
    for l in limits {
        let k = l.group ?? ""
        if byKey[k] == nil { order.append(k) }
        byKey[k, default: []].append(l)
    }
    return order.map { k in
        let title: String?
        let tint: Color
        switch k.lowercased() {
        case "gem", "gemini": title = "GEMINI MODELS"; tint = PixelTheme.sky
        case "c+g", "claude+gpt": title = "CLAUDE + GPT MODELS"; tint = PixelTheme.coral
        case "": title = nil; tint = PixelTheme.border
        default: title = k.uppercased(); tint = PixelTheme.lavender
        }
        return LimitGroup(key: k, title: title, tint: tint, limits: byKey[k] ?? [])
    }
}

/// "5h" -> "5-HOUR", "wk" -> "WEEKLY", "mo" -> "MONTHLY"; anything else as-is.
private func limitLabel(_ name: String) -> String {
    switch name.lowercased() {
    case "5h": return "5-HOUR"
    case "wk", "week", "weekly": return "WEEKLY"
    case "mo", "month", "monthly": return "MONTHLY"
    case "day", "1d": return "DAILY"
    default: return name.uppercased()
    }
}

private struct LimitRow: View {
    let limit: AccountLimit

    var body: some View {
        HStack(spacing: 8) {
            Text(limitLabel(limit.name))
                .font(PixelTheme.mono(10, weight: .medium))
                .foregroundStyle(PixelTheme.textMuted)
                .frame(width: 78, alignment: .leading)
                .lineLimit(1)

            if limit.off == true {
                PixelBadge("OFF", color: PixelTheme.textMuted)
                Spacer()
            } else {
                PixelBar(
                    value: limit.pct / 100.0,
                    segments: 10,
                    blockWidth: 8,
                    blockHeight: 8,
                    invertColorScale: true
                )

                if limit.pct >= 100 {
                    PixelBadge("FULL", color: PixelTheme.crimson, filled: true)
                } else {
                    Text("\(Int(limit.pct.rounded()))%")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .frame(width: 34, alignment: .leading)
                }
                let reset = Parsers.formatResetIn(limit.resetsAt)
                if !reset.isEmpty {
                    Text("resets in \(reset)")
                        .font(PixelTheme.mono(10, weight: .medium))
                        .foregroundStyle(limit.pct >= 100 ? PixelTheme.crimson : PixelTheme.textMuted)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Money management pieces (CONTRACT §20)

/// "Budget spent" of one account = the fullest of its live limits (that is the one that will block you first).
private func budgetSpent(_ account: UsageAccount) -> Double? {
    let live = account.limits.filter { $0.off != true }
    guard let worst = live.map(\.pct).max() else { return nil }
    return min(100, max(0, worst))
}

private func isoDate(_ raw: String) -> Date? {
    guard !raw.isEmpty else { return nil }
    let f = ISO8601DateFormatter()
    if let d = f.date(from: raw) { return d }
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: raw)
}

private func planLabel(_ account: UsageAccount) -> String {
    let names = account.limits.filter { $0.off != true }.map { limitLabel($0.name) }
    var seen: [String] = []
    for n in names where !seen.contains(n) { seen.append(n) }
    return seen.isEmpty ? "PLAN ?" : seen.prefix(3).joined(separator: " + ")
}

private func spendColor(left: Double) -> Color {
    if left < 15 { return PixelTheme.crimson }
    if left < 40 { return PixelTheme.gold }
    return PixelTheme.mint
}

private struct BudgetWarningChip: View {
    let left: Double
    var body: some View {
        if left <= 0 {
            PixelBadge("EMPTY", color: PixelTheme.crimson, filled: true)
        } else if left < 15 {
            PixelBadge("⚠ LOW FUNDS", color: PixelTheme.crimson, filled: true)
        } else if left < 40 {
            PixelBadge("WATCH", color: PixelTheme.gold)
        }
    }
}

/// Spending bar: spent (coloured) vs left (empty), with tick marks every 10%.
private struct SpendBar: View {
    let spent: Double   // 0...100
    var height: CGFloat = 12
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

/// One budget line of a wallet: "5-HOUR BUDGET   [#####-----]  SPENT 38%  LEFT 62%  next payday 2h 10m"
private struct BudgetRow: View {
    let limit: AccountLimit

    var body: some View {
        if limit.off == true {
            HStack(spacing: 8) {
                Text(limitLabel(limit.name))
                    .font(PixelTheme.mono(10, weight: .medium))
                    .foregroundStyle(PixelTheme.textMuted)
                    .frame(width: 78, alignment: .leading)
                PixelBadge("OFF", color: PixelTheme.textMuted)
                Spacer()
            }
        } else {
            let spent = min(100, max(0, limit.pct))
            let left = 100 - spent
            let payday = Parsers.formatResetIn(limit.resetsAt)
            HStack(spacing: 8) {
                Text(limitLabel(limit.name))
                    .font(PixelTheme.mono(10, weight: .medium))
                    .foregroundStyle(PixelTheme.textMuted)
                    .frame(width: 78, alignment: .leading)
                    .lineLimit(1)
                SpendBar(spent: spent)
                    .frame(minWidth: 90)
                Text("SPENT \(Int(spent.rounded()))%")
                    .font(PixelTheme.mono(9, weight: .bold))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .frame(width: 66, alignment: .leading)
                Text(left <= 0 ? "EMPTY" : "LEFT \(Int(left.rounded()))%")
                    .font(PixelTheme.mono(9, weight: .heavy))
                    .foregroundStyle(spendColor(left: left) == PixelTheme.mint ? PixelTheme.textPrimary : spendColor(left: left))
                    .frame(width: 62, alignment: .leading)
                if !payday.isEmpty {
                    Text("💰 payday \(payday)")
                        .font(PixelTheme.mono(9, weight: .medium))
                        .foregroundStyle(left <= 0 ? PixelTheme.crimson : PixelTheme.textMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// Top of HR: the company budget across every account.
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
            .filter { $0.off != true }
            .compactMap { l in isoDate(l.resetsAt ?? "").map { ($0, l.resetsAt) } }
            .min(by: { $0.0 < $1.0 })
        IsoCard(borderColor: low.isEmpty ? PixelTheme.border : PixelTheme.crimson, backgroundColor: PixelTheme.roomHR.opacity(0.7), padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("🏦").font(.system(size: 16))
                    Text("COMPANY BUDGET")
                        .font(PixelTheme.mono(12, weight: .heavy))
                        .tracking(1)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    if let soonest {
                        let d = Parsers.formatResetIn(soonest.1)
                        if !d.isEmpty {
                            Text("NEXT PAYDAY \(d)")
                                .font(PixelTheme.mono(9, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(PixelTheme.surface)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("LEFT").font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
                        Text("\(Int(left.rounded())) CR")
                            .font(PixelTheme.mono(26, weight: .heavy))
                            .foregroundStyle(spendColor(left: leftPct))
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("SPENT").font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
                        Text("\(Int(spent.rounded())) CR")
                            .font(PixelTheme.mono(18, weight: .heavy))
                            .foregroundStyle(PixelTheme.textPrimary)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("BUDGET").font(PixelTheme.mono(8, weight: .bold)).foregroundStyle(PixelTheme.textMuted)
                        Text("\(Int(total.rounded())) CR")
                            .font(PixelTheme.mono(18, weight: .heavy))
                            .foregroundStyle(PixelTheme.textMuted)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("\(rows.count) WALLETS")
                            .font(PixelTheme.mono(9, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                        if low.isEmpty {
                            PixelBadge("ALL FUNDED", color: PixelTheme.mint)
                        } else {
                            PixelBadge("⚠ \(low.count) NEAR EMPTY", color: PixelTheme.crimson, filled: true)
                        }
                    }
                }
                SpendBar(spent: total > 0 ? spent / total * 100 : 0, height: 16)
                Text("1 account = 100 CR of budget. The fullest limit of each account counts as spent.")
                    .font(PixelTheme.mono(8, weight: .regular))
                    .foregroundStyle(PixelTheme.textMuted)
                if !low.isEmpty {
                    Text("Low: " + low.map { "\($0.0.displayName) (\(Int((100 - $0.1).rounded()))% left)" }.joined(separator: " · "))
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.crimson)
                }
            }
        }
    }
}

/// Ledger: who used what. One line per worker, newest activity first (most messages = biggest spender).
private struct SpendLedgerCard: View {
    @ObservedObject var monitor: LinkMonitor

    private var rows: [OfficeWorker] {
        monitor.officeWorkers.sorted { $0.messages.count > $1.messages.count }
    }

    private func room(_ w: OfficeWorker) -> String {
        monitor.officeRooms.first(where: { $0.id == w.roomId })?.name ?? (w.isBoss ? "Boss office" : "Studio")
    }

    var body: some View {
        let total = rows.reduce(0) { $0 + $1.messages.count }
        IsoCard(borderColor: PixelTheme.border, padding: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("📒").font(.system(size: 13))
                    Text("LEDGER · WHO USED WHAT")
                        .font(PixelTheme.mono(11, weight: .heavy))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    Text("\(total) CALLS")
                        .font(PixelTheme.mono(9, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                }
                HStack(spacing: 6) {
                    Text("WORKER").frame(width: 120, alignment: .leading)
                    Text("PAID FROM").frame(width: 130, alignment: .leading)
                    Text("ROOM").frame(maxWidth: .infinity, alignment: .leading)
                    Text("CALLS").frame(width: 54, alignment: .trailing)
                    Text("STATUS").frame(width: 74, alignment: .trailing)
                }
                .font(PixelTheme.mono(8, weight: .heavy))
                .foregroundStyle(PixelTheme.textMuted)
                .padding(.horizontal, 5)
                Rectangle().fill(PixelTheme.border).frame(height: 1.5)
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, w in
                    let kind = PixelBotKind(kindString: w.cli)
                    HStack(spacing: 6) {
                        HStack(spacing: 5) {
                            Rectangle().fill(kind.accentColor).frame(width: 8, height: 8)
                                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1))
                            Text((w.isBoss ? "👔 " : "") + w.name).lineLimit(1)
                        }
                        .frame(width: 120, alignment: .leading)
                        Text("\(w.cli)·\(w.account)").lineLimit(1).frame(width: 130, alignment: .leading)
                        Text(room(w)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text("−\(w.messages.count)").frame(width: 54, alignment: .trailing)
                        Text(w.state == .working ? "● LIVE" : (w.state == .waiting ? "! WAITING" : "IDLE"))
                            .foregroundStyle(w.state == .waiting ? PixelTheme.crimson : (w.state == .working ? PixelTheme.gold : PixelTheme.textMuted))
                            .frame(width: 74, alignment: .trailing)
                    }
                    .font(PixelTheme.mono(10, weight: .medium))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(i % 2 == 0 ? PixelTheme.bg.opacity(0.6) : Color.clear)
                }
            }
        }
    }
}

// MARK: - NewAccountCreatorCard

private struct NewAccountCreatorCard: View {
    @ObservedObject var monitor: LinkMonitor
    @Binding var isPresented: Bool
    let initialCli: String
    let resetNonce: Int

    @State private var selectedCli: String = "claude"
    @State private var accountName: String = ""
    @State private var errorMessage: String?

    private let clis = ["claude", "codex", "agy"]

    var body: some View {
        PixelCard(borderColor: PixelTheme.border, padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("CREATE NEW ACCOUNT")
                        .font(PixelTheme.mono(12, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    Button("×") { isPresented = false }
                        .buttonStyle(.plain)
                        .font(PixelTheme.mono(14, weight: .bold))
                        .foregroundStyle(PixelTheme.textPrimary)
                }

                HStack(spacing: 6) {
                    ForEach(clis, id: \.self) { cli in
                        let kind = PixelBotKind(kindString: cli)
                        let selected = selectedCli == cli
                        PixelButton(
                            cli.uppercased(),
                            tone: selected ? .accent(kind.accentColor) : .neutral
                        ) {
                            selectedCli = cli
                            accountName = monitor.suggestedNextAccount(for: cli)
                            errorMessage = nil
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("ACCOUNT NAME")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.textMuted)
                    TextField("e.g. work-2", text: $accountName)
                        .textFieldStyle(.plain)
                        .font(PixelTheme.mono(12, weight: .medium))
                        .foregroundStyle(PixelTheme.textPrimary)
                        .padding(8)
                        .background(PixelTheme.bg)
                        .overlay(
                            Rectangle()
                                .strokeBorder(PixelTheme.border, lineWidth: 2)
                        )
                        .onChange(of: accountName) { _, _ in
                            errorMessage = nil
                        }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.crimson)
                }

                HStack(spacing: 8) {
                    PixelButton("CREATE ACCOUNT", icon: .plus, tone: .accent(PixelTheme.mint)) {
                        submit()
                    }
                    Spacer()
                    PixelButton("CANCEL", tone: .neutral) {
                        isPresented = false
                    }
                }
            }
        }
        .onAppear {
            selectedCli = initialCli
            accountName = monitor.suggestedNextAccount(for: initialCli)
            errorMessage = nil
        }
        .onChange(of: resetNonce) { _, _ in
            selectedCli = initialCli
            accountName = monitor.suggestedNextAccount(for: initialCli)
            errorMessage = nil
        }
    }

    private func submit() {
        let trimmed = accountName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Parsers.isValidAccountName(trimmed) else {
            errorMessage = "INVALID NAME: USE 1-24 CHARS [a-z0-9_-]"
            return
        }
        if let err = monitor.createAccount(cli: selectedCli, name: trimmed) {
            errorMessage = err
        } else {
            isPresented = false
        }
    }
}
