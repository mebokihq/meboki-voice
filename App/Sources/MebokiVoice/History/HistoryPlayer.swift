import AVFoundation
import Combine

/// Plays one History recording at a time (Settings › History): play / pause, and where it is for the waveform
/// and the clock.
@MainActor
final class HistoryPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    /// The entry that is playing or paused part-way.
    @Published private(set) var currentID: UUID?
    @Published private(set) var isPlaying = false
    /// Seconds played of the current entry.
    @Published private(set) var position: Double = 0

    private var player: AVAudioPlayer?
    private var timer: Timer?

    func toggle(_ id: UUID, url: URL) {
        if currentID == id, let player {
            if player.isPlaying { pause() } else { resume() }
            return
        }
        stop()
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.prepareToPlay()
            player = p
            currentID = id
            resume()
        } catch {
            Log.write("history: playback failed: \(error)")
        }
    }

    func stop() {
        player?.stop()
        player = nil
        timer?.invalidate()
        timer = nil
        currentID = nil
        isPlaying = false
        position = 0
    }

    private func pause() {
        player?.pause()
        isPlaying = false
        timer?.invalidate()
    }

    private func resume() {
        guard let player else { return }
        player.play()
        isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.player else { return }
                self.position = p.currentTime
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.player.map(ObjectIdentifier.init) == finished else { return }
                self.stop()
            }
        }
    }
}
