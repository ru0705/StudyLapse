import UIKit

final class CalendarDayCell: UICollectionViewCell, VideoPlayableCell {
    static let reuseIdentifier = "CalendarDayCell"

    private let videoView = LoopingVideoView()
    private let imageView = UIImageView()
    private let dayLabel = UILabel()
    private let rightBorderView = UIView()
    private let bottomBorderView = UIView()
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
        contentView.backgroundColor = .systemBackground
        dayLabel.textColor = .label
    }

    func configure(day: CalendarDay, calendar: Calendar) {
        let dayNumber = calendar.component(.day, from: day.date)
        dayLabel.text = "\(dayNumber)"
        videoURL = nil

        if let memory = day.memory, memory.videoURL != nil {
            videoURL = memory.videoURL
            imageView.image = memory.image
            imageView.isHidden = memory.image == nil
            videoView.configure(url: nil)
            dayLabel.textColor = .white
        } else if let image = day.memory?.image {
            videoView.stop()
            imageView.image = image
            imageView.isHidden = false
            dayLabel.textColor = .white
        } else {
            videoView.stop()
            imageView.image = nil
            imageView.isHidden = true
            dayLabel.textColor = day.isCurrentMonth ? .label : .tertiaryLabel
        }
    }

    func startVideoPlayback() {
        videoView.configure(url: videoURL)
    }

    func stopVideoPlayback() {
        videoView.stop()
    }

    private func setup() {
        contentView.backgroundColor = .systemBackground
        contentView.clipsToBounds = true

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true

        dayLabel.font = .preferredFont(forTextStyle: .subheadline)
        dayLabel.adjustsFontForContentSizeCategory = true
        dayLabel.textAlignment = .right

        rightBorderView.backgroundColor = .separator
        bottomBorderView.backgroundColor = .separator

        contentView.addSubview(imageView)
        contentView.addSubview(videoView)
        contentView.addSubview(rightBorderView)
        contentView.addSubview(bottomBorderView)
        contentView.addSubview(dayLabel)

        videoView.translatesAutoresizingMaskIntoConstraints = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        rightBorderView.translatesAutoresizingMaskIntoConstraints = false
        bottomBorderView.translatesAutoresizingMaskIntoConstraints = false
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

            rightBorderView.topAnchor.constraint(equalTo: contentView.topAnchor),
            rightBorderView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            rightBorderView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            rightBorderView.widthAnchor.constraint(equalToConstant: 0.5),

            bottomBorderView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            bottomBorderView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            bottomBorderView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            bottomBorderView.heightAnchor.constraint(equalToConstant: 0.5),

            dayLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            dayLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8)
        ])
    }
}
