import UIKit

protocol VideoPlayableCell {
    var hasVideo: Bool { get }
    func startVideoPlayback()
    func stopVideoPlayback()
}

final class MemoryCell: UICollectionViewCell, VideoPlayableCell {
    static let reuseIdentifier = "MemoryCell"

    private let videoView = LoopingVideoView()
    private let imageView = UIImageView()
    private let dayLabel = UILabel()
    private let overlayView = UIView()
    private var videoURL: URL?

    var hasVideo: Bool {
        videoURL != nil
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        videoURL = nil
        videoView.stop()
        imageView.image = nil
        imageView.isHidden = true
        dayLabel.text = nil
    }

    func configure(memory: ScrollCalendarMemory, calendar: Calendar) {
        videoURL = memory.videoURL
        imageView.image = memory.image
        imageView.isHidden = memory.image == nil
        videoView.configure(url: nil)
        let day = calendar.component(.day, from: memory.date)
        dayLabel.text = "\(day)"
    }

    func startVideoPlayback() {
        videoView.configure(url: videoURL)
    }

    func stopVideoPlayback() {
        videoView.stop()
    }

    private func setup() {
        contentView.backgroundColor = .secondarySystemBackground
        contentView.clipsToBounds = true

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true

        overlayView.backgroundColor = UIColor.black.withAlphaComponent(0.12)

        dayLabel.textColor = .white
        dayLabel.font = .systemFont(ofSize: 24, weight: .bold)
        dayLabel.textAlignment = .right

        contentView.addSubview(imageView)
        contentView.addSubview(videoView)
        contentView.addSubview(overlayView)
        contentView.addSubview(dayLabel)

        videoView.translatesAutoresizingMaskIntoConstraints = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        overlayView.translatesAutoresizingMaskIntoConstraints = false
        dayLabel.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            videoView.topAnchor.constraint(equalTo: contentView.topAnchor),
            videoView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            videoView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            videoView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            overlayView.topAnchor.constraint(equalTo: contentView.topAnchor),
            overlayView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            overlayView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            overlayView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            dayLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            dayLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])
    }
}
