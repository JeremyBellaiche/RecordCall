import AVFoundation
import RecordCallCore
import SwiftUI

/// Lecture de l'audio d'une réunion.
@MainActor
final class PlayerModel: ObservableObject {
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isAvailable = false
    /// Vitesse d'écoute, conservée d'une réunion à l'autre et d'un lancement à l'autre.
    @Published private(set) var speed: Float = {
        let saved = UserDefaults.standard.float(forKey: "playbackSpeed")
        return PlaybackSpeed.all.contains(saved) ? saved : 1
    }()

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var url: URL?

    func load(_ url: URL?) {
        guard url != self.url || player == nil else { return }
        pause()
        self.url = url
        player = url.flatMap { try? AVAudioPlayer(contentsOf: $0) }
        player?.enableRate = true
        player?.rate = speed
        player?.prepareToPlay()
        duration = player?.duration ?? 0
        currentTime = 0
        isAvailable = player != nil
    }

    func toggle() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard let player else { return }
        if player.currentTime >= player.duration - 0.05 { player.currentTime = 0 }
        player.rate = speed
        player.play()
        isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        timer?.invalidate()
        timer = nil
    }

    func cycleSpeed() {
        speed = PlaybackSpeed.next(after: speed)
        player?.rate = speed
        UserDefaults.standard.set(speed, forKey: "playbackSpeed")
    }

    func seek(to seconds: Double) {
        guard let player else { return }
        player.currentTime = min(max(0, seconds), player.duration)
        currentTime = player.currentTime
    }

    private func tick() {
        guard let player else { return }
        currentTime = player.currentTime
        if !player.isPlaying { pause() }
    }
}
