import AVFoundation
import Foundation

/// Short UI sound effects. Respects the silent switch and mixes with music (.ambient).
/// Toggle: UserDefaults "sfxOn" (default true).
enum SoundFX {
    enum Sound: String, CaseIterable {
        case click, hop, footstep, door, typing, coin, done, error, mascot, whoosh
    }

    private static var players: [Sound: AVAudioPlayer] = [:]
    private static var sessionReady = false

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: "sfxOn") as? Bool ?? true
    }

    /// Safe to call from any thread.
    static func play(_ sound: Sound) {
        guard isEnabled else { return }
        if Thread.isMainThread {
            playOnMain(sound)
        } else {
            DispatchQueue.main.async { playOnMain(sound) }
        }
    }

    private static func playOnMain(_ sound: Sound) {
        if !sessionReady {
            sessionReady = true
            try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
        }
        let player: AVAudioPlayer
        if let cached = players[sound] {
            player = cached
        } else {
            guard let url = Bundle.main.url(forResource: sound.rawValue, withExtension: "caf", subdirectory: "Sounds")
                ?? Bundle.main.url(forResource: sound.rawValue, withExtension: "caf"),
                  let made = try? AVAudioPlayer(contentsOf: url) else { return }
            made.volume = 0.5
            made.prepareToPlay()
            players[sound] = made
            player = made
        }
        player.currentTime = 0
        player.play()
    }
}

/// Looping cozy lo-fi background music. Toggle: UserDefaults "bgmOn" (default true).
enum Bgm {
    private static var player: AVAudioPlayer?

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: "bgmOn") as? Bool ?? true
    }

    static func sync() {
        if Thread.isMainThread {
            syncOnMain()
        } else {
            DispatchQueue.main.async { syncOnMain() }
        }
    }

    private static func syncOnMain() {
        if isEnabled {
            try? AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            if player == nil {
                guard let url = Bundle.main.url(forResource: "bgm", withExtension: "caf", subdirectory: "Sounds")
                    ?? Bundle.main.url(forResource: "bgm", withExtension: "caf"),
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
}
