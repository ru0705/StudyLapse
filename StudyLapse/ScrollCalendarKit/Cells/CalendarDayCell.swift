import UIKit

final class CalendarDayCell: UICollectionViewCell, VideoPlayableCell, UIScrollViewDelegate {
    static let reuseIdentifier = "CalendarDayCell"

    private let thumbnailScrollView = UIScrollView()
    private let pageControl = UIPageControl()
    private let dayLabel = UILabel()
    private let rightBorderView = UIView()
    private let bottomBorderView = UIView()
    var onTapDay: (() -> Void)?
    var hasVideo: Bool { false }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailScrollView.subviews.forEach { $0.removeFromSuperview() }
        pageControl.numberOfPages = 0
        pageControl.isHidden = true
        dayLabel.text = nil
        contentView.backgroundColor = .systemBackground
        dayLabel.textColor = .label
        onTapDay = nil
    }

    func configure(day: CalendarDay, calendar: Calendar) {
        let dayNumber = calendar.component(.day, from: day.date)
        dayLabel.text = "\(dayNumber)"
        let memories = day.memories
        configureThumbnails(memories)

        // A memory can exist before its thumbnail has finished generating, or its
        // video may no longer be available. Keep the date readable on the plain
        // cell in either case instead of rendering white text on white.
        let hasVisibleThumbnail = memories.contains { $0.image != nil }
        if hasVisibleThumbnail {
            dayLabel.textColor = .white
        } else {
            dayLabel.textColor = day.isCurrentMonth ? .label : .tertiaryLabel
        }
    }

    func startVideoPlayback() {
        // Calendar cells use still thumbnails, allowing horizontal paging through every log.
    }

    func stopVideoPlayback() {
        // Nothing to stop for still thumbnails.
    }

    private func setup() {
        contentView.backgroundColor = .systemBackground
        contentView.clipsToBounds = true

        thumbnailScrollView.isPagingEnabled = true
        thumbnailScrollView.showsHorizontalScrollIndicator = false
        thumbnailScrollView.clipsToBounds = true
        thumbnailScrollView.isDirectionalLockEnabled = true
        thumbnailScrollView.delegate = self
        pageControl.currentPageIndicatorTintColor = .white
        pageControl.pageIndicatorTintColor = .white.withAlphaComponent(0.45)

        dayLabel.font = .preferredFont(forTextStyle: .subheadline)
        dayLabel.adjustsFontForContentSizeCategory = true
        dayLabel.textAlignment = .right

        rightBorderView.backgroundColor = .separator
        bottomBorderView.backgroundColor = .separator

        contentView.addSubview(thumbnailScrollView)
        contentView.addSubview(pageControl)
        contentView.addSubview(rightBorderView)
        contentView.addSubview(bottomBorderView)
        contentView.addSubview(dayLabel)

        thumbnailScrollView.translatesAutoresizingMaskIntoConstraints = false
        pageControl.translatesAutoresizingMaskIntoConstraints = false
        rightBorderView.translatesAutoresizingMaskIntoConstraints = false
        bottomBorderView.translatesAutoresizingMaskIntoConstraints = false
        dayLabel.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            thumbnailScrollView.topAnchor.constraint(equalTo: contentView.topAnchor),
            thumbnailScrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            thumbnailScrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            thumbnailScrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            rightBorderView.topAnchor.constraint(equalTo: contentView.topAnchor),
            rightBorderView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            rightBorderView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            rightBorderView.widthAnchor.constraint(equalToConstant: 0.5),

            bottomBorderView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            bottomBorderView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            bottomBorderView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            bottomBorderView.heightAnchor.constraint(equalToConstant: 0.5),

            dayLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            dayLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            pageControl.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            pageControl.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -3)
        ])

        let tapGesture = UITapGestureRecognizer(target: self, action: #selector(dayTapped))
        tapGesture.delegate = self
        tapGesture.cancelsTouchesInView = false
        contentView.addGestureRecognizer(tapGesture)
    }

    @objc private func dayTapped() {
        onTapDay?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = thumbnailScrollView.bounds.width
        let height = thumbnailScrollView.bounds.height
        for (index, view) in thumbnailScrollView.subviews.enumerated() {
            view.frame = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: height)
        }
        thumbnailScrollView.contentSize = CGSize(width: width * CGFloat(thumbnailScrollView.subviews.count), height: height)
    }

    private func configureThumbnails(_ memories: [ScrollCalendarMemory]) {
        thumbnailScrollView.subviews.forEach { $0.removeFromSuperview() }
        for memory in memories {
            let imageView = UIImageView(image: memory.image)
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            thumbnailScrollView.addSubview(imageView)
        }
        pageControl.numberOfPages = memories.count
        pageControl.currentPage = max(memories.count - 1, 0)
        pageControl.isHidden = memories.count < 2
        setNeedsLayout()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === thumbnailScrollView, scrollView.bounds.width > 0 else { return }
        pageControl.currentPage = Int((scrollView.contentOffset.x / scrollView.bounds.width).rounded())
    }
}

extension CalendarDayCell: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}
