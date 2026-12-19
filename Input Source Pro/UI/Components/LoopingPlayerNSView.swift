import AppKit
import AVFoundation
import SwiftUI

struct PlayerView: NSViewRepresentable {
    let url: URL

    func updateNSView(_ nsView: LoopingPlayerUIView, context _: Context) {
        nsView.update(url: url)
    }

    func makeNSView(context _: Context) -> LoopingPlayerUIView {
        return LoopingPlayerUIView(url: url)
    }

    static func dismantleNSView(_ nsView: LoopingPlayerUIView, coordinator _: ()) {
        nsView.stopAndDetach()
    }
}

class LoopingPlayerUIView: NSView {
    private let playerLayer = AVPlayerLayer()
    private var currentURL: URL

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    init(url: URL) {
        self.currentURL = url
        super.init(frame: .zero)

        // Setup the player
        let player = AVPlayer(url: url)
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspectFill

        wantsLayer = true
        layer?.addSublayer(playerLayer)

        // Setup looping
        player.actionAtItemEnd = .none
        registerEndObserver(for: player.currentItem)

        // Start the movie
        player.play()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func update(url: URL) {
        guard url != currentURL else { return }
        currentURL = url

        guard let player = playerLayer.player else { return }
        NotificationCenter.default.removeObserver(self, name: .AVPlayerItemDidPlayToEndTime, object: player.currentItem)
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        registerEndObserver(for: item)
        if window != nil {
            player.play()
        }
    }

    func stopAndDetach() {
        playerLayer.player?.pause()
        NotificationCenter.default.removeObserver(self)
        playerLayer.player = nil
    }

    private func registerEndObserver(for item: AVPlayerItem?) {
        guard let item else { return }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(playerItemDidReachEnd(notification:)),
            name: .AVPlayerItemDidPlayToEndTime,
            object: item
        )
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            playerLayer.player?.pause()
        } else {
            playerLayer.player?.play()
        }
    }

    @objc
    func playerItemDidReachEnd(notification _: Notification) {
        playerLayer.player?.seek(to: CMTime.zero)
    }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }
}
