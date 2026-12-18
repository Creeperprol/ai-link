import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct SendFileView: View {
    @ObservedObject var client: AILinkClient
    let initialTarget: FileTarget

    @Environment(\.dismiss) private var dismiss

    @State private var showFileImporter = false
    @State private var selectedPhoto: PhotosPickerItem?

    @State private var fileName = ""
    @State private var fileData: Data?
    @State private var pickError: String?

    @State private var targetKind: FileTargetKind = .inbox
    @State private var selectedStudioId = ""
    @State private var selectedSessionId = ""
    @State private var note = ""

    @State private var uploading = false
    @State private var sentChunks = 0
    @State private var totalChunks = 0
    @State private var resultOk: Bool?
    @State private var resultMessage: String?

    private let maxBytes = 20 * 1024 * 1024

    init(client: AILinkClient, initialTarget: FileTarget = FileTarget(kind: .inbox)) {
        self.client = client
        self.initialTarget = initialTarget
    }

    private var isTooBig: Bool {
        (fileData?.count ?? 0) > maxBytes
    }

    private var resolvedTarget: FileTarget? {
        switch targetKind {
        case .inbox:
            return FileTarget(kind: .inbox, id: nil)
        case .studio:
            guard !selectedStudioId.isEmpty else { return nil }
            return FileTarget(kind: .studio, id: selectedStudioId)
        case .session:
            guard !selectedSessionId.isEmpty else { return nil }
            return FileTarget(kind: .session, id: selectedSessionId)
        }
    }

    private var canSend: Bool {
        !uploading && fileData != nil && !isTooBig && resolvedTarget != nil
    }

    private var uploadProgress: Double {
        guard totalChunks > 0 else { return 0 }
        return Double(sentChunks) / Double(totalChunks)
    }

    var body: some View {
        VStack(spacing: 0) {
            RoomBannerStrip(doorSign: "FILE · DROP", title: "SEND FILE", wallColor: PixelTheme.roomProject) {
                PixelButton("×", tone: .neutral) {
                    dismiss()
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    pickerCard
                    targetCard
                    noteCard
                    sendCard
                    receivedCard
                }
                .padding(14)
            }
            .background(PixelTheme.bg)
        }
        .onAppear {
            targetKind = initialTarget.kind
            if initialTarget.kind == .studio, let id = initialTarget.id {
                selectedStudioId = id
            } else if let firstStudio = client.studios.first?.id {
                selectedStudioId = firstStudio
            }
            if initialTarget.kind == .session, let id = initialTarget.id {
                selectedSessionId = id
            } else if let firstPeer = client.status?.peers.first?.id {
                selectedSessionId = firstPeer
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task { await handlePhotoPick(item) }
        }
    }

    // MARK: - Cards

    private var pickerCard: some View {
        PixelCard(backgroundColor: PixelTheme.surface) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("1 · PICK FILE (≤ 20 MB)")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    if let data = fileData {
                        PixelBadge(
                            isTooBig ? "TOO BIG" : formatBytes(data.count),
                            color: isTooBig ? PixelTheme.crimson : PixelTheme.mint,
                            filled: isTooBig
                        )
                    }
                }

                HStack(spacing: 8) {
                    PixelButton("FILES", icon: .folder, tone: .accent(PixelTheme.sky), isDisabled: uploading) {
                        showFileImporter = true
                    }

                    PhotosPicker(selection: $selectedPhoto, matching: .any(of: [.images, .videos])) {
                        HStack(spacing: 6) {
                            PixelIcon(kind: .plus, color: PixelTheme.textPrimary, pixelSize: 1.5)
                            Text("PHOTOS")
                                .font(PixelTheme.mono(11, weight: .bold))
                                .tracking(0.4)
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(PixelTheme.roomHR)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                        .background(Rectangle().fill(PixelTheme.shadow).offset(x: 2, y: 2))
                    }
                    .disabled(uploading)
                }

                if !fileName.isEmpty {
                    HStack(spacing: 6) {
                        Text(fileName)
                            .font(PixelTheme.mono(11, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(8)
                    .background(PixelTheme.bg)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                }

                if isTooBig {
                    Text("File is over 20 MB. Pick a smaller file.")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.crimson)
                }

                if let pickError {
                    Text(pickError)
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(PixelTheme.crimson)
                }
            }
        }
    }

    private var targetCard: some View {
        PixelCard(backgroundColor: PixelTheme.surface) {
            VStack(alignment: .leading, spacing: 10) {
                Text("2 · TARGET ON MAC")
                    .font(PixelTheme.mono(10, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(PixelTheme.textPrimary)

                HStack(spacing: 6) {
                    targetKindChip("STUDIO", kind: .studio, color: PixelTheme.roomProject)
                    targetKindChip("SESSION", kind: .session, color: PixelTheme.sky)
                    targetKindChip("MAC INBOX", kind: .inbox, color: PixelTheme.roomHR)
                }

                switch targetKind {
                case .studio:
                    if client.studios.isEmpty {
                        Text("No Mac studio rooms found.")
                            .font(PixelTheme.mono(10))
                            .foregroundStyle(PixelTheme.textMuted)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(client.studios) { studio in
                                    let sel = selectedStudioId == studio.id
                                    Button {
                                        selectedStudioId = studio.id
                                    } label: {
                                        Text(studio.name)
                                            .font(PixelTheme.mono(10, weight: .bold))
                                            .foregroundStyle(PixelTheme.textPrimary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(sel ? PixelTheme.roomProject : PixelTheme.bg)
                                            .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2 : 1.5))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                case .session:
                    let peers = client.status?.peers ?? []
                    if peers.isEmpty {
                        Text("No running sessions found.")
                            .font(PixelTheme.mono(10))
                            .foregroundStyle(PixelTheme.textMuted)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(peers) { peer in
                                    let sel = selectedSessionId == peer.id
                                    Button {
                                        selectedSessionId = peer.id
                                    } label: {
                                        HStack(spacing: 5) {
                                            PixelBadge(peer.cli, color: PixelTheme.cliColor(peer.cli))
                                            Text(client.displayName(for: peer))
                                                .font(PixelTheme.mono(10, weight: .bold))
                                                .foregroundStyle(PixelTheme.textPrimary)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(sel ? PixelTheme.sky.opacity(0.35) : PixelTheme.bg)
                                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2 : 1.5))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                case .inbox:
                    Text("Saves to ~/AI Link Inbox on your Mac.")
                        .font(PixelTheme.mono(10))
                        .foregroundStyle(PixelTheme.textMuted)
                }
            }
        }
    }

    private var noteCard: some View {
        PixelCard(backgroundColor: PixelTheme.surface) {
            VStack(alignment: .leading, spacing: 6) {
                Text("3 · NOTE (OPTIONAL)")
                    .font(PixelTheme.mono(10, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(PixelTheme.textPrimary)

                TextField("e.g. Use this logo on the landing page", text: $note)
                    .textFieldStyle(.plain)
                    .font(PixelTheme.mono(11))
                    .foregroundStyle(PixelTheme.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(PixelTheme.bg)
                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
            }
        }
    }

    private var sendCard: some View {
        PixelCard(backgroundColor: PixelTheme.surface) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    PixelButton(
                        uploading ? "UPLOADING…" : "SEND TO MAC",
                        icon: .play,
                        tone: .accent(PixelTheme.mint),
                        isDisabled: !canSend
                    ) {
                        Task { await startUpload() }
                    }
                    Spacer()
                    if totalChunks > 0 {
                        Text("\(sentChunks)/\(totalChunks) MB")
                            .font(PixelTheme.mono(10, weight: .bold))
                            .foregroundStyle(PixelTheme.textPrimary)
                    }
                }

                if uploading || totalChunks > 0 {
                    PixelBar(value: uploadProgress, segments: 12, blockWidth: 16, blockHeight: 12)
                }

                if let resultMessage {
                    Text(resultMessage)
                        .font(PixelTheme.mono(10, weight: .bold))
                        .foregroundStyle(resultOk == true ? PixelTheme.mint : PixelTheme.crimson)
                }
            }
        }
    }

    private var receivedCard: some View {
        let files = client.status?.files ?? []
        return PixelCard(backgroundColor: PixelTheme.surface) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("RECEIVED ON MAC")
                        .font(PixelTheme.mono(10, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(PixelTheme.textPrimary)
                    Spacer()
                    PixelBadge("\(files.count)", color: PixelTheme.lavender)
                }

                if files.isEmpty {
                    Text("No files received on Mac yet.")
                        .font(PixelTheme.mono(10))
                        .foregroundStyle(PixelTheme.textMuted)
                } else {
                    ForEach(files) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                PixelBadge(
                                    item.ok ? "OK" : "ERR",
                                    color: item.ok ? PixelTheme.mint : PixelTheme.crimson,
                                    filled: true
                                )
                                Text(item.name)
                                    .font(PixelTheme.mono(10, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text(formatBytes(item.size))
                                    .font(PixelTheme.mono(9, weight: .medium))
                                    .foregroundStyle(PixelTheme.textMuted)
                            }
                            Text(item.path)
                                .font(PixelTheme.mono(9))
                                .foregroundStyle(PixelTheme.textMuted)
                                .lineLimit(1)
                        }
                        .padding(7)
                        .background(PixelTheme.bg)
                        .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 1.5))
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func targetKindChip(_ title: String, kind: FileTargetKind, color: Color) -> some View {
        let sel = targetKind == kind
        return Button {
            targetKind = kind
        } label: {
            Text(title)
                .font(PixelTheme.mono(10, weight: .bold))
                .foregroundStyle(PixelTheme.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(sel ? color : PixelTheme.bg)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: sel ? 2 : 1.5))
        }
        .buttonStyle(.plain)
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        pickError = nil
        resultMessage = nil
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                fileName = url.lastPathComponent
                fileData = data
            } catch {
                pickError = "Could not read file: \(error.localizedDescription)"
            }
        case .failure(let error):
            pickError = "File picker failed: \(error.localizedDescription)"
        }
    }

    private func handlePhotoPick(_ item: PhotosPickerItem) async {
        pickError = nil
        resultMessage = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                pickError = "Could not load selected photo."
                return
            }
            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
            fileName = "photo-\(Int(Date().timeIntervalSince1970)).\(ext)"
            fileData = data
        } catch {
            pickError = "Photo load failed: \(error.localizedDescription)"
        }
    }

    private func startUpload() async {
        guard let data = fileData, let target = resolvedTarget, !fileName.isEmpty else { return }
        uploading = true
        resultOk = nil
        resultMessage = nil
        sentChunks = 0
        totalChunks = max(1, (data.count + 1024 * 1024 - 1) / (1024 * 1024))

        let (ok, message) = await client.sendFile(
            name: fileName,
            data: data,
            target: target,
            note: note
        ) { sent, total in
            sentChunks = sent
            totalChunks = total
        }

        uploading = false
        resultOk = ok
        resultMessage = message
        if ok {
            note = ""
        }
    }

    private func formatBytes(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
