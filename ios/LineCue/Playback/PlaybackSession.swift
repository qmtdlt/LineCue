import AVFoundation
import MediaPlayer
import UIKit

/// The same transport is used by the screen, headphones, Control Center and lock screen.
@MainActor
final class PlaybackSession {
    private let audio = AVAudioSession.sharedInstance()
    private var active = false
    private var commands: [(MPRemoteCommand, Any)] = []
    private var notifications: [NSObjectProtocol] = []
    private var info: [String: Any] = [:]

    deinit {
        for (command, token) in commands { command.removeTarget(token) }
        notifications.forEach(NotificationCenter.default.removeObserver)
    }

    func connect(to playback: Playback) {
        guard commands.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.preferredIntervals = [30]
        bind(center.playCommand, playback) { $0.resume() }
        bind(center.pauseCommand, playback) { $0.pause() }
        bind(center.togglePlayPauseCommand, playback) { $0.toggle() }
        bind(center.skipBackwardCommand, playback) { $0.skip(-15) }
        bind(center.skipForwardCommand, playback) { $0.skip(30) }
        let seek = center.changePlaybackPositionCommand
        seek.isEnabled = true
        let token = seek.addTarget { [weak playback] event in
            guard let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            Task { @MainActor in playback?.seek(to: time) }
            return .success
        }
        commands.append((seek, token))

        let nc = NotificationCenter.default
        notifications.append(nc.addObserver(
            forName: AVAudioSession.interruptionNotification, object: audio, queue: .main
        ) { [weak playback] note in
            guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            MainActor.assumeIsolated {
                if type == AVAudioSession.InterruptionType.began.rawValue {
                    playback?.interrupted()
                } else {
                    let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    playback?.interruptionEnded(canResume: AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume))
                }
            }
        })
        notifications.append(nc.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: audio, queue: .main
        ) { [weak playback] note in
            if let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                MainActor.assumeIsolated { playback?.pause() }
            }
        })
    }

    private func bind(
        _ command: MPRemoteCommand,
        _ playback: Playback,
        action: @escaping @MainActor (Playback) -> Void
    ) {
        command.isEnabled = true
        let token = command.addTarget { [weak playback] _ in
            Task { @MainActor in
                if let playback { action(playback) }
            }
            return .success
        }
        commands.append((command, token))
    }

    func activate() throws {
        guard !active else { return }
        try audio.setCategory(.playback, mode: .spokenAudio)
        try audio.setActive(true)
        active = true
    }

    func deactivate() {
        guard active else { return }
        active = false
        try? audio.setActive(false, options: .notifyOthersOnDeactivation)
    }

    func display(_ book: Book, chapter: Chapter, image: UIImage?) {
        info = [
            MPMediaItemPropertyTitle: chapter.title,
            MPMediaItemPropertyAlbumTitle: book.title,
            MPMediaItemPropertyArtist: book.author.isEmpty ? book.title : book.author,
            MPMediaItemPropertyPlaybackDuration: chapter.durationSec,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
        if let image {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
    }

    func update(position: Double, rate: Float) {
        guard !info.isEmpty else { return }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func disconnect() {
        for (command, token) in commands { command.removeTarget(token) }
        commands.removeAll()
        notifications.forEach(NotificationCenter.default.removeObserver)
        notifications.removeAll()
        info.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
