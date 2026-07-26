import AVFoundation
import UIKit

final class LoopingVideoView: UIView {
    override static var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    private var player: AVPlayer?
    private var readyForDisplayObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var currentURL: URL?

    private var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(url: URL?) {
        guard let url else {
            stop()
            return
        }

        guard currentURL != url else {
            play()
            return
        }

        stop()
        currentURL = url
        alpha = 0.0

        let item = AVPlayerItem(url: url)
        item.appliesPerFrameHDRDisplayMetadata = false
        item.preferredForwardBufferDuration = 0.35

        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = false

        self.player = player
        playerLayer.player = player
        readyForDisplayObservation = playerLayer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            DispatchQueue.main.async {
                UIView.animate(withDuration: 0.12) {
                    self?.alpha = 1.0
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak player] _ in
            player?.seek(to: .zero)
            player?.play()
        }

        player.play()
    }

    func play() {
        player?.play()
    }

    func stop() {
        readyForDisplayObservation = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player?.pause()
        playerLayer.player = nil
        player = nil
        currentURL = nil
        alpha = 0.0
    }

    private func setup() {
        alpha = 0.0
        backgroundColor = .secondarySystemBackground
        playerLayer.videoGravity = .resizeAspectFill

        if #available(iOS 26.0, *) {
            playerLayer.preferredDynamicRange = .standard
        }
    }
}
