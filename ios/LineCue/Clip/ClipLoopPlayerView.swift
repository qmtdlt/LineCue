import AVFoundation
import SwiftUI
import UIKit

/// Loops a local MP4 inside a SwiftUI container (muted in thumbnail, audible in full preview).
struct ClipLoopPlayerView: UIViewRepresentable {
    let url: URL
    var muted: Bool = true
    var videoGravity: AVLayerVideoGravity = .resizeAspectFill

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.playerLayer.videoGravity = videoGravity
        context.coordinator.load(url: url, muted: muted, into: view.playerLayer)
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.playerLayer.videoGravity = videoGravity
        context.coordinator.update(url: url, muted: muted, into: uiView.playerLayer)
    }

    static func dismantleUIView(_ uiView: PlayerContainerView, coordinator: Coordinator) {
        coordinator.stop()
        uiView.playerLayer.player = nil
    }

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    final class Coordinator {
        private var queuePlayer: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private var loadedURL: URL?

        func load(url: URL, muted: Bool, into layer: AVPlayerLayer) {
            stop()
            loadedURL = url
            if !muted {
                let session = AVAudioSession.sharedInstance()
                try? session.setCategory(.playback, mode: .moviePlayback)
                try? session.setActive(true)
            }
            let item = AVPlayerItem(url: url)
            let player = AVQueuePlayer(playerItem: item)
            player.isMuted = muted
            player.actionAtItemEnd = .none
            let looper = AVPlayerLooper(player: player, templateItem: item)
            layer.player = player
            self.queuePlayer = player
            self.looper = looper
            player.play()
        }

        func update(url: URL, muted: Bool, into layer: AVPlayerLayer) {
            if loadedURL != url {
                load(url: url, muted: muted, into: layer)
            } else {
                queuePlayer?.isMuted = muted
            }
        }

        func stop() {
            queuePlayer?.pause()
            looper?.disableLooping()
            looper = nil
            queuePlayer?.removeAllItems()
            queuePlayer = nil
            loadedURL = nil
        }
    }
}

/// Native iOS share sheet for MP4 video files (X, WeChat, AirDrop, Save Video, etc.).
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var onComplete: ((Bool) -> Void)?

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            onComplete?(completed)
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
