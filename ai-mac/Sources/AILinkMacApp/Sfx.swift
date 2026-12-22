import AVFoundation
import Foundation
import SwiftUI

@MainActor
enum Sfx {
    enum Sound: String, CaseIterable {
        case click
        case hop
        case footstep
        case door
        case typing
        case coin
        case done
        case error
        case mascot
        case whoosh
    }

    private static var players: [Sound: AVAudioPlayer] = [:]
    private static var dataCache: [Sound: Data] = [:]
    private static var activeExtras: [AVAudioPlayer] = []
    private static var didPreload = false
    private static var lastFootstepAt: TimeInterval = 0

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: "sfxOn") as? Bool ?? true
    }

    static func preload() {
        guard !didPreload else { return }
        didPreload = true
        for sound in Sound.allCases {
            _ = loadPlayer(for: sound)
        }
    }

    static func play(_ sound: Sound) {
        guard isEnabled else { return }
        if sound == .footstep {
            let now = Date().timeIntervalSinceReferenceDate
            guard now - lastFootstepAt >= 0.28 else { return }
            lastFootstepAt = now
        }
        guard let player = loadPlayer(for: sound) else { return }
        if !player.isPlaying {
            player.currentTime = 0
            player.volume = 0.5
            player.play()
        } else if let data = dataCache[sound], let extra = try? AVAudioPlayer(data: data) {
            extra.volume = 0.5
            extra.play()
            activeExtras.removeAll { !$0.isPlaying }
            activeExtras.append(extra)
        }
    }

    private static func loadPlayer(for sound: Sound) -> AVAudioPlayer? {
        if let existing = players[sound] {
            return existing
        }
        guard let url = soundURL(for: sound),
              let data = try? Data(contentsOf: url),
              let player = try? AVAudioPlayer(data: data) else {
            return nil
        }
        player.volume = 0.5
        player.prepareToPlay()
        dataCache[sound] = data
        players[sound] = player
        return player
    }

    private static func soundURL(for sound: Sound) -> URL? {
        // 1. Packaged .app bundle (Contents/Resources/AILinkMac_AILinkMacApp.bundle)
        if let bundleURL = Bundle.main.url(forResource: "AILinkMac_AILinkMacApp", withExtension: "bundle"),
           let resBundle = Bundle(url: bundleURL),
           let url = resBundle.url(forResource: sound.rawValue, withExtension: "caf", subdirectory: "Sounds")
            ?? resBundle.url(forResource: sound.rawValue, withExtension: "caf") {
            return url
        }
        // 2. Direct Contents/Resources/Sounds fallback inside .app
        if let url = Bundle.main.url(forResource: sound.rawValue, withExtension: "caf", subdirectory: "Sounds") {
            return url
        }
        // 3. SwiftPM build / swift run fallback
        if !Bundle.main.bundlePath.hasSuffix(".app") {
            return Bundle.module.url(forResource: sound.rawValue, withExtension: "caf", subdirectory: "Sounds")
                ?? Bundle.module.url(forResource: sound.rawValue, withExtension: "caf")
        }
        return nil
    }
}

struct SfxToggleButton: View {
    @AppStorage("sfxOn") private var sfxOn: Bool = true

    var body: some View {
        Button {
            sfxOn.toggle()
            if sfxOn { Sfx.play(.click) }
        } label: {
            Text(sfxOn ? "🔊" : "🔇")
                .font(PixelTheme.mono(11, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(sfxOn ? PixelTheme.surface : PixelTheme.bg)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                .background(
                    Rectangle()
                        .fill(PixelTheme.shadow)
                        .offset(x: 2, y: 2)
                )
        }
        .buttonStyle(.plain)
        .help(sfxOn ? "Sound effects on (click to mute)" : "Sound effects muted (click to unmute)")
    }
}

@MainActor
enum Bgm {
    private static var player: AVAudioPlayer?

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: "bgmOn") as? Bool ?? true
    }

    static func sync() {
        if isEnabled {
            if player == nil {
                guard let url = musicURL(),
                      let made = try? AVAudioPlayer(contentsOf: url) else { return }
                made.numberOfLoops = -1
                made.volume = 0.0
                made.prepareToPlay()
                player = made
            }
            if let player, !player.isPlaying {
                player.play()
                player.setVolume(0.22, fadeDuration: 0.6)
            }
        } else {
            player?.pause()
        }
    }

    private static func musicURL() -> URL? {
        if let bundleURL = Bundle.main.url(forResource: "AILinkMac_AILinkMacApp", withExtension: "bundle"),
           let resBundle = Bundle(url: bundleURL),
           let url = resBundle.url(forResource: "bgm", withExtension: "caf", subdirectory: "Sounds")
            ?? resBundle.url(forResource: "bgm", withExtension: "caf") {
            return url
        }
        if let url = Bundle.main.url(forResource: "bgm", withExtension: "caf", subdirectory: "Sounds") {
            return url
        }
        if !Bundle.main.bundlePath.hasSuffix(".app") {
            return Bundle.module.url(forResource: "bgm", withExtension: "caf", subdirectory: "Sounds")
                ?? Bundle.module.url(forResource: "bgm", withExtension: "caf")
        }
        return nil
    }
}

struct BgmToggleButton: View {
    @AppStorage("bgmOn") private var bgmOn: Bool = true

    var body: some View {
        Button {
            bgmOn.toggle()
            Bgm.sync()
        } label: {
            Text(bgmOn ? "🎵" : "✕♪")
                .font(PixelTheme.mono(11, weight: .bold))
                .foregroundStyle(bgmOn ? PixelTheme.textPrimary : PixelTheme.textMuted)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(bgmOn ? PixelTheme.surface : PixelTheme.bg)
                .overlay(Rectangle().strokeBorder(PixelTheme.border, lineWidth: 2))
                .background(
                    Rectangle()
                        .fill(PixelTheme.shadow)
                        .offset(x: 2, y: 2)
                )
        }
        .buttonStyle(.plain)
        .help(bgmOn ? "Background music on (click to mute)" : "Background music muted (click to play)")
        .onChange(of: bgmOn) { _, _ in
            Bgm.sync()
        }
    }
}
