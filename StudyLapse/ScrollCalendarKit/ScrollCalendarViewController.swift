import UIKit

public final class ScrollCalendarViewController: UIViewController {
    public var onSelectMemory: ((ScrollCalendarMemory) -> Void)?
    public var onSelectDate: ((Date) -> Void)?

    var collectionView: UICollectionView!
    private let todayButton = UIButton(type: .system)

    var mode: ScrollCalendarDisplayMode
    var memories: [ScrollCalendarMemory]
    public var videoPlaybackConfiguration: ScrollCalendarVideoPlaybackConfiguration {
        didSet {
            updateVisibleVideoPlayback()
        }
    }
    var months: [CalendarMonth] = []
    let calendar: Calendar
    let earliestDate: Date?
    let initialDate: Date
    var firstMonthDate: Date = Date()
    var lastMonthDate: Date = Date()
    private var hasScrolledToInitialMonth = false
    var isPrependingMonths = false
    private var isTransitioningMode = false
    private var pinchStartedMode: ScrollCalendarDisplayMode?
    private var activeVideoIndexPaths = Set<IndexPath>()

    private struct MemoryHero {
        let memory: ScrollCalendarMemory
        let startFrame: CGRect
        let endFrame: CGRect
        let snapshot: UIView
    }

    private var visibleMonths: [CalendarMonth] {
        switch mode {
        case .memories:
            return months.filter { !$0.memories.isEmpty }
        case .calendar:
            return months
        }
    }

    public init(
        memories: [ScrollCalendarMemory],
        calendar: Calendar = .current,
        earliestDate: Date? = nil,
        initialDate: Date = Date(),
        initialMode: ScrollCalendarDisplayMode = .memories,
        videoPlaybackConfiguration: ScrollCalendarVideoPlaybackConfiguration = .init()
    ) {
        self.memories = memories
        self.calendar = calendar
        self.earliestDate = earliestDate
        self.initialDate = initialDate
        self.mode = initialMode
        self.videoPlaybackConfiguration = videoPlaybackConfiguration
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        setupData()
        setupNavigationBar()
        setupCollectionView()
        setupTodayButton()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        guard !hasScrolledToInitialMonth else { return }
        hasScrolledToInitialMonth = true
        activeVideoIndexPaths.removeAll()
        collectionView.reloadData()
        collectionView.layoutIfNeeded()
        scrollToMonth(containing: initialDate, animated: false)
        collectionView.alpha = 1
    }

    public func setMemories(_ memories: [ScrollCalendarMemory]) {
        let mediaChanged = self.memories.count != memories.count
            || zip(self.memories, memories).contains { oldMemory, newMemory in
                oldMemory.id != newMemory.id
                    || oldMemory.date != newMemory.date
                    || oldMemory.videoURL != newMemory.videoURL
            }
        guard mediaChanged else { return }
        self.memories = memories
        setupData()
        activeVideoIndexPaths.removeAll()
        collectionView?.reloadData()
    }

    public func setDisplayMode(_ displayMode: ScrollCalendarDisplayMode, animated: Bool) {
        guard displayMode != mode else { return }

        if animated, collectionView != nil {
            transitionMode(to: displayMode)
        } else {
            mode = displayMode
            activeVideoIndexPaths.removeAll()
            collectionView?.setCollectionViewLayout(CalendarLayoutFactory.makeLayout(mode: displayMode), animated: false)
            collectionView?.reloadData()
        }
    }

    public func scrollToToday(animated: Bool) {
        scrollToCurrentMonth(animated: animated)
    }

    private func setupNavigationBar() {
        title = nil
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.titleView = nil
        navigationItem.rightBarButtonItem = nil
    }

    private func setupCollectionView() {
        collectionView = UICollectionView(
            frame: .zero,
            collectionViewLayout: CalendarLayoutFactory.makeLayout(mode: mode)
        )
        collectionView.alpha = 0

        collectionView.backgroundColor = .systemBackground
        collectionView.showsVerticalScrollIndicator = true
        collectionView.contentInset = UIEdgeInsets(top: 88, left: 0, bottom: 92, right: 0)
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.isPrefetchingEnabled = false

        let pinchGesture = UIPinchGestureRecognizer(target: self, action: #selector(pinchGestureChanged(_:)))
        collectionView.addGestureRecognizer(pinchGesture)

        view.addSubview(collectionView)
        collectionView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        collectionView.register(CalendarDayCell.self, forCellWithReuseIdentifier: CalendarDayCell.reuseIdentifier)
        collectionView.register(MemoryCell.self, forCellWithReuseIdentifier: MemoryCell.reuseIdentifier)
        collectionView.register(
            MonthHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: MonthHeaderView.reuseIdentifier
        )
    }

    private func setupTodayButton() {
        var configuration = UIButton.Configuration.filled()
        configuration.title = "今日"
        configuration.baseForegroundColor = .white
        // `.label` becomes white in Dark Mode, which made the white title invisible.
        configuration.baseBackgroundColor = .systemGray
        configuration.cornerStyle = .capsule

        todayButton.configuration = configuration
        todayButton.addTarget(self, action: #selector(todayButtonTapped), for: .touchUpInside)

        view.addSubview(todayButton)
        todayButton.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            todayButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            todayButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -14),
            todayButton.heightAnchor.constraint(equalToConstant: 48),
            todayButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 104)
        ])
    }

    @objc private func pinchGestureChanged(_ gesture: UIPinchGestureRecognizer) {
        guard !isTransitioningMode else { return }

        switch gesture.state {
        case .began:
            pinchStartedMode = mode
        case .changed:
            updateInteractivePinch(scale: gesture.scale)
        case .ended, .cancelled, .failed:
            finishInteractivePinch(scale: gesture.scale, velocity: gesture.velocity)
        default:
            break
        }
    }

    private func updateInteractivePinch(scale: CGFloat) {
        let visualScale: CGFloat
        switch mode {
        case .calendar:
            visualScale = rubberBandScale(scale, lowerLimit: 1.0, upperLimit: 1.18)
        case .memories:
            visualScale = rubberBandScale(scale, lowerLimit: 0.86, upperLimit: 1.0)
        }

        let progress = abs(visualScale - 1.0) / 0.18
        collectionView.transform = CGAffineTransform(scaleX: visualScale, y: visualScale)
        collectionView.alpha = 1.0 - min(progress, 1.0) * 0.12
    }

    private func rubberBandScale(
        _ scale: CGFloat,
        lowerLimit: CGFloat,
        upperLimit: CGFloat
    ) -> CGFloat {
        if scale < lowerLimit {
            return lowerLimit - rubberBandDistance(lowerLimit - scale)
        }

        if scale > upperLimit {
            return upperLimit + rubberBandDistance(scale - upperLimit)
        }

        return scale
    }

    private func rubberBandDistance(_ overflow: CGFloat) -> CGFloat {
        let dimension: CGFloat = 0.46
        let constant: CGFloat = 0.72
        let distance = max(overflow, 0)
        return (1.0 - (1.0 / ((distance * constant / dimension) + 1.0))) * dimension
    }

    private func finishInteractivePinch(scale: CGFloat, velocity: CGFloat) {
        defer { pinchStartedMode = nil }

        let targetMode: ScrollCalendarDisplayMode?
        switch mode {
        case .calendar:
            targetMode = scale > 1.10 || velocity > 0.75 ? .memories : nil
        case .memories:
            targetMode = scale < 0.90 || velocity < -0.75 ? .calendar : nil
        }

        guard let targetMode else {
            UIView.animate(
                withDuration: 0.32,
                delay: 0,
                usingSpringWithDamping: 0.72,
                initialSpringVelocity: abs(velocity) * 0.10,
                options: [.curveEaseOut, .allowUserInteraction]
            ) {
                self.collectionView.transform = .identity
                self.collectionView.alpha = 1.0
            }
            return
        }

        transitionMode(to: targetMode)
    }

    @objc private func todayButtonTapped() {
        scrollToCurrentMonth(animated: true)
    }

    private func transitionMode(to targetMode: ScrollCalendarDisplayMode) {
        guard mode != targetMode else { return }

        isTransitioningMode = true
        activeVideoIndexPaths.removeAll()
        let focusDate = focusedVisibleDate()
        let sourceHeroes = collectVisibleMemoryStarts()

        mode = targetMode
        let targetLayout = CalendarLayoutFactory.makeLayout(mode: targetMode)

        UIView.performWithoutAnimation {
            collectionView.transform = .identity
            collectionView.setCollectionViewLayout(targetLayout, animated: false)
            collectionView.reloadData()
            collectionView.layoutIfNeeded()
            restoreFocus(containing: focusDate, in: targetMode, animated: false)
            collectionView.layoutIfNeeded()
        }

        let heroes = sourceHeroes.compactMap { source -> MemoryHero? in
            guard let endFrame = frameForMemory(source.memory, in: targetMode) else { return nil }
            return MemoryHero(
                memory: source.memory,
                startFrame: source.startFrame,
                endFrame: endFrame,
                snapshot: source.snapshot
            )
        }

        let snapshots = heroes.map { hero -> UIView in
            hero.snapshot.frame = hero.startFrame
            view.addSubview(hero.snapshot)
            return hero.snapshot
        }

        collectionView.alpha = 0.0

        UIView.animateKeyframes(
            withDuration: 0.46,
            delay: 0,
            options: [.calculationModeCubic, .allowUserInteraction]
        ) {
            UIView.addKeyframe(withRelativeStartTime: 0.0, relativeDuration: 0.82) {
                for (index, hero) in heroes.enumerated() {
                    snapshots[index].frame = hero.endFrame
                }
            }

            UIView.addKeyframe(withRelativeStartTime: 0.46, relativeDuration: 0.54) {
                self.collectionView.alpha = 1.0
            }

            UIView.addKeyframe(withRelativeStartTime: 0.76, relativeDuration: 0.24) {
                snapshots.forEach { $0.alpha = 0.0 }
            }
        } completion: { _ in
            snapshots.forEach { $0.removeFromSuperview() }
            self.collectionView.alpha = 1.0
            self.collectionView.transform = .identity
            self.isTransitioningMode = false
            self.startVisibleVideoPlayback()
        }
    }

    private func scrollToCurrentMonth(animated: Bool) {
        scrollToMonth(containing: Date(), animated: animated)
    }

    private func scrollToMonth(containing date: Date, animated: Bool) {
        let sourceMonths = visibleMonths

        guard let section = sourceMonths.firstIndex(where: { month in
            guard let firstDay = month.days.first(where: { $0.isCurrentMonth }) else { return false }
            return calendar.isDate(firstDay.date, equalTo: date, toGranularity: .month)
        }) else {
            guard !sourceMonths.isEmpty else { return }
            collectionView.scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: animated)
            return
        }

        collectionView.scrollToItem(at: IndexPath(item: 0, section: section), at: .top, animated: animated)
    }

    private func focusedVisibleDate() -> Date {
        let centerPoint = CGPoint(
            x: collectionView.bounds.midX,
            y: collectionView.contentOffset.y + collectionView.bounds.midY
        )

        let indexPath = collectionView.indexPathsForVisibleItems
            .filter { $0.section < visibleMonths.count }
            .min { lhs, rhs in
                distanceFromCenter(for: lhs, centerPoint: centerPoint) < distanceFromCenter(for: rhs, centerPoint: centerPoint)
            }

        guard let indexPath else {
            return visibleMonths.last?.days.first(where: { $0.isCurrentMonth })?.date ?? Date()
        }

        let month = visibleMonths[indexPath.section]
        switch mode {
        case .memories:
            guard !month.memories.isEmpty else { return Date() }
            return month.memories[min(indexPath.item, month.memories.count - 1)].date
        case .calendar:
            guard !month.days.isEmpty else { return Date() }
            return month.days[min(indexPath.item, month.days.count - 1)].date
        }
    }

    private func distanceFromCenter(for indexPath: IndexPath, centerPoint: CGPoint) -> CGFloat {
        guard let attributes = collectionView.layoutAttributesForItem(at: indexPath) else {
            return .greatestFiniteMagnitude
        }

        return abs(attributes.frame.midY - centerPoint.y)
    }

    private func restoreFocus(containing date: Date, in targetMode: ScrollCalendarDisplayMode, animated: Bool) {
        if let indexPath = indexPath(for: date, in: targetMode) {
            collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: animated)
            return
        }

        scrollToMonth(containing: date, animated: animated)
    }

    private func indexPath(for date: Date, in targetMode: ScrollCalendarDisplayMode) -> IndexPath? {
        switch targetMode {
        case .calendar:
            for (section, month) in visibleMonths.enumerated() {
                if let item = month.days.firstIndex(where: { calendar.isDate($0.date, inSameDayAs: date) }) {
                    return IndexPath(item: item, section: section)
                }
            }

        case .memories:
            for (section, month) in visibleMonths.enumerated() {
                guard let firstDay = month.days.first(where: { $0.isCurrentMonth }),
                      calendar.isDate(firstDay.date, equalTo: date, toGranularity: .month),
                      !month.memories.isEmpty else {
                    continue
                }

                let item = month.memories.indices.min { lhs, rhs in
                    abs(month.memories[lhs].date.timeIntervalSince(date)) < abs(month.memories[rhs].date.timeIntervalSince(date))
                }

                if let item {
                    return IndexPath(item: item, section: section)
                }
            }
        }

        return nil
    }

    private func collectVisibleMemoryStarts() -> [(memory: ScrollCalendarMemory, startFrame: CGRect, snapshot: UIView)] {
        collectionView.indexPathsForVisibleItems.compactMap { indexPath in
            guard indexPath.section < visibleMonths.count else { return nil }
            let month = visibleMonths[indexPath.section]

            let memory: ScrollCalendarMemory?
            switch mode {
            case .memories:
                memory = indexPath.item < month.memories.count ? month.memories[indexPath.item] : nil
            case .calendar:
                memory = indexPath.item < month.days.count ? month.days[indexPath.item].memory : nil
            }

            guard let memory,
                  let cell = collectionView.cellForItem(at: indexPath) else { return nil }

            let snapshot = cell.snapshotView(afterScreenUpdates: false) ?? fallbackSnapshot(for: memory)
            snapshot.clipsToBounds = true
            return (memory, cell.convert(cell.bounds, to: view), snapshot)
        }
        .sorted { $0.startFrame.minY < $1.startFrame.minY }
    }

    private func fallbackSnapshot(for memory: ScrollCalendarMemory) -> UIView {
        let imageView = UIImageView(image: memory.image)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .secondarySystemBackground
        return imageView
    }

    private func frameForMemory(_ memory: ScrollCalendarMemory, in targetMode: ScrollCalendarDisplayMode) -> CGRect? {
        guard let indexPath = indexPath(for: memory, in: targetMode),
              let attributes = collectionView.layoutAttributesForItem(at: indexPath) else {
            return nil
        }

        return collectionView.convert(attributes.frame, to: view)
    }

    private func indexPath(for memory: ScrollCalendarMemory, in targetMode: ScrollCalendarDisplayMode) -> IndexPath? {
        for (section, month) in visibleMonths.enumerated() {
            switch targetMode {
            case .memories:
                if let item = month.memories.firstIndex(where: { $0.id == memory.id }) {
                    return IndexPath(item: item, section: section)
                }
            case .calendar:
                if let item = month.days.firstIndex(where: { $0.memory?.id == memory.id }) {
                    return IndexPath(item: item, section: section)
                }
            }
        }

        return nil
    }
}

extension ScrollCalendarViewController: UICollectionViewDataSource {
    public func numberOfSections(in collectionView: UICollectionView) -> Int {
        visibleMonths.count
    }

    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        let month = visibleMonths[section]
        switch mode {
        case .memories:
            return month.memories.count
        case .calendar:
            return month.days.count
        }
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let month = visibleMonths[indexPath.section]

        switch mode {
        case .memories:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: MemoryCell.reuseIdentifier,
                for: indexPath
            ) as! MemoryCell

            cell.configure(memory: month.memories[indexPath.item], calendar: calendar)
            return cell

        case .calendar:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: CalendarDayCell.reuseIdentifier,
                for: indexPath
            ) as! CalendarDayCell

            cell.configure(day: month.days[indexPath.item], calendar: calendar)
            let date = month.days[indexPath.item].date
            cell.onTapDay = { [weak self] in
                self?.onSelectDate?(date)
            }
            return cell
        }
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: MonthHeaderView.reuseIdentifier,
            for: indexPath
        ) as! MonthHeaderView

        header.configure(title: visibleMonths[indexPath.section].title)
        return header
    }
}

extension ScrollCalendarViewController: UICollectionViewDelegate {
    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        prependMonthsIfNeeded()
        updateVisibleVideoPlayback()
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        guard !isTransitioningMode else { return }
        updateVisibleVideoPlayback()
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? VideoPlayableCell)?.stopVideoPlayback()
        activeVideoIndexPaths.remove(indexPath)
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let month = visibleMonths[indexPath.section]

        switch mode {
        case .memories:
            onSelectMemory?(month.memories[indexPath.item])
        case .calendar:
            let day = month.days[indexPath.item]
            onSelectDate?(day.date)
        }
    }
}

private extension ScrollCalendarViewController {
    func startVisibleVideoPlayback() {
        updateVisibleVideoPlayback()
    }

    func updateVisibleVideoPlayback() {
        guard !isTransitioningMode, collectionView != nil else { return }

        let targetIndexPaths = Set(prioritizedVideoIndexPaths().prefix(maxSimultaneousVideoCount))

        for cell in collectionView.visibleCells {
            guard let indexPath = collectionView.indexPath(for: cell),
                  let videoCell = cell as? VideoPlayableCell,
                  videoCell.hasVideo else {
                continue
            }

            if targetIndexPaths.contains(indexPath) {
                guard !activeVideoIndexPaths.contains(indexPath) else { continue }
                videoCell.startVideoPlayback()
                activeVideoIndexPaths.insert(indexPath)
            } else {
                guard activeVideoIndexPaths.contains(indexPath) else { continue }
                videoCell.stopVideoPlayback()
                activeVideoIndexPaths.remove(indexPath)
            }
        }
    }

    func prioritizedVideoIndexPaths() -> [IndexPath] {
        let visibleBounds = CGRect(origin: collectionView.contentOffset, size: collectionView.bounds.size)
        let centerY = visibleBounds.midY

        return collectionView.indexPathsForVisibleItems
            .filter { indexPath in
                guard let cell = collectionView.cellForItem(at: indexPath) as? VideoPlayableCell else {
                    return false
                }

                return cell.hasVideo
            }
            .sorted { lhs, rhs in
                distanceFromVisibleCenter(for: lhs, centerY: centerY) < distanceFromVisibleCenter(for: rhs, centerY: centerY)
            }
    }

    func distanceFromVisibleCenter(for indexPath: IndexPath, centerY: CGFloat) -> CGFloat {
        guard let attributes = collectionView.layoutAttributesForItem(at: indexPath) else {
            return .greatestFiniteMagnitude
        }

        return abs(attributes.frame.midY - centerY)
    }

    var maxSimultaneousVideoCount: Int {
        switch mode {
        case .memories:
            return videoPlaybackConfiguration.maxSimultaneousMemoryVideos
        case .calendar:
            return videoPlaybackConfiguration.maxSimultaneousCalendarVideos
        }
    }
}
