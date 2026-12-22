import SwiftUI

struct SettingsSheet: View {
    @ObservedObject var client: AILinkClient
    @Environment(\.dismiss) private var dismiss
    @AppStorage("notifyOn") private var notifyOn = true
    @AppStorage("sfxOn") private var sfxOn = true
    @AppStorage("bgmOn") private var bgmOn = true
    @AppStorage("appearance") private var appearance = "system"
    @State private var showTeamSheet = false

    private var colorScheme: ColorScheme? {
        switch appearance {
        case "day": return .light
        case "night": return .dark
        default: return nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PixelCard(borderColor: PixelTheme.border, padding: 12) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 6) {
                                DoorSignBadge(text: "ROOF · LINK")
                                PixelBadge(
                                    client.isConnected ? "CONNECTED" : "OFFLINE",
                                    color: client.isConnected ? PixelTheme.mint : PixelTheme.crimson,
                                    filled: true
                                )
                                Spacer()
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("SERVER URL")
                                    .font(PixelTheme.mono(9, weight: .bold))
                                    .foregroundStyle(PixelTheme.textMuted)
                                TextField("https://… or http://192.168.1.10:47812", text: $client.serverURL)
                                    .textFieldStyle(.plain)
                                    .font(PixelTheme.mono(11, weight: .regular))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(9)
                                    .background(PixelTheme.bg)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                                    #if os(iOS)
                                    .keyboardType(.URL)
                                    .textInputAutocapitalization(.never)
                                    #endif
                                    .autocorrectionDisabled()
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("ACCESS KEY")
                                    .font(PixelTheme.mono(9, weight: .bold))
                                    .foregroundStyle(PixelTheme.textMuted)
                                SecureField("Access key", text: $client.apiKey)
                                    .textFieldStyle(.plain)
                                    .font(PixelTheme.mono(11, weight: .regular))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                    .padding(9)
                                    .background(PixelTheme.bg)
                                    .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                                    .autocorrectionDisabled()
                            }

                            if let err = client.lastError, !err.isEmpty {
                                Text(err)
                                    .font(PixelTheme.mono(10, weight: .medium))
                                    .foregroundStyle(PixelTheme.crimson)
                            }
                        }
                    }

                    PixelCard(borderColor: PixelTheme.border, padding: 12) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("TMUX TEAM")
                                    .font(PixelTheme.mono(10, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                Text("\(client.teamPanes.count) live panes · models, add/remove, start")
                                    .font(PixelTheme.mono(9, weight: .regular))
                                    .foregroundStyle(PixelTheme.textMuted)
                            }
                            Spacer(minLength: 4)
                            PixelButton("TEAM", icon: .crew, tone: .accent(PixelTheme.roomProject)) {
                                showTeamSheet = true
                            }
                        }
                    }

                    PixelCard(borderColor: PixelTheme.border, padding: 12) {
                        Toggle(isOn: $notifyOn) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("NOTIFICATIONS")
                                    .font(PixelTheme.mono(10, weight: .bold))
                                    .foregroundStyle(PixelTheme.textPrimary)
                                Text("Turns of 30 s or more · max 1 per session every 3 min")
                                    .font(PixelTheme.mono(9, weight: .regular))
                                    .foregroundStyle(PixelTheme.textMuted)
                            }
                        }
                        .tint(PixelTheme.mint)
                    }

                    PixelCard(borderColor: PixelTheme.border, padding: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("APPEARANCE")
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                            Picker("Appearance", selection: $appearance) {
                                Text("Day").tag("day")
                                Text("Night").tag("night")
                                Text("System").tag("system")
                            }
                            .pickerStyle(.segmented)
                        }
                    }

                    PixelCard(borderColor: PixelTheme.border, padding: 12) {
                        Toggle(isOn: $sfxOn) {
                            Text("SOUND EFFECTS")
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        .tint(PixelTheme.mint)
                    }

                    PixelCard(borderColor: PixelTheme.border, padding: 12) {
                        Toggle(isOn: $bgmOn) {
                            Text("BACKGROUND MUSIC")
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                        }
                        .tint(PixelTheme.mint)
                        .onChange(of: bgmOn) { _, _ in
                            Bgm.sync()
                        }
                    }

                    PixelCard(borderColor: PixelTheme.border, padding: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("PAIRING GUIDE")
                                .font(PixelTheme.mono(10, weight: .bold))
                                .foregroundStyle(PixelTheme.textPrimary)
                            Text("Away from home: use your Cloudflare relay URL and the key in ~/.ai-link/cloud.json on your Mac. On the same Wi-Fi: http://<mac-ip>:47812 and ~/.ai-link/lan.key. Or open an ailink://pair link.")
                                .font(PixelTheme.mono(10, weight: .regular))
                                .foregroundStyle(PixelTheme.textMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack {
                        Spacer()
                        PixelButton("SAVE & CONNECT", icon: .check, tone: .accent(PixelTheme.mint)) {
                            Task { await client.fetchStatus() }
                            dismiss()
                        }
                    }
                }
                .padding(16)
            }
            .background(PixelTheme.bg)
            .navigationTitle("Connection")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .preferredColorScheme(colorScheme)
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 340)
        #endif
        .sheet(isPresented: $showTeamSheet) {
            TeamSheet(client: client)
        }
    }
}
