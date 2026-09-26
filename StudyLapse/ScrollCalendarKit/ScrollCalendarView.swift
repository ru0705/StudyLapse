import SwiftUI
import UIKit

public struct ScrollCalendarView: UIViewControllerRepresentable {
    public typealias UIViewControllerType = UINavigationController

    private let memories: [ScrollCalendarMemory]
    private let calendar: Calendar
    private let earliestDate: Date?
    private let initialDate: Date
    private let initialMode: ScrollCalendarDisplayMode
    private let videoPlaybackConfiguration: ScrollCalendarVideoPlaybackConfiguration
    private let onSelectMemory: ((ScrollCalendarMemory) -> Void)?
    private let onSelectDate: ((Date) -> Void)?

    public init(
        memories: [ScrollCalendarMemory],
        calendar: Calendar = .current,
        earliestDate: Date? = nil,
        initialDate: Date = Date(),
        initialMode: ScrollCalendarDisplayMode = .memories,
        videoPlaybackConfiguration: ScrollCalendarVideoPlaybackConfiguration = .init(),
        onSelectMemory: ((ScrollCalendarMemory) -> Void)? = nil,
        onSelectDate: ((Date) -> Void)? = nil
    ) {
        self.memories = memories
        self.calendar = calendar
        self.earliestDate = earliestDate
        self.initialDate = initialDate
        self.initialMode = initialMode
        self.videoPlaybackConfiguration = videoPlaybackConfiguration
        self.onSelectMemory = onSelectMemory
        self.onSelectDate = onSelectDate
    }

    public func makeUIViewController(context: Context) -> UINavigationController {
        let calendarViewController = ScrollCalendarViewController(
            memories: memories,
            calendar: calendar,
            earliestDate: earliestDate,
            initialDate: initialDate,
            initialMode: initialMode,
            videoPlaybackConfiguration: videoPlaybackConfiguration
        )
        calendarViewController.onSelectMemory = onSelectMemory
        calendarViewController.onSelectDate = onSelectDate

        let navigationController = UINavigationController(rootViewController: calendarViewController)
        navigationController.navigationBar.prefersLargeTitles = false
        navigationController.setNavigationBarHidden(true, animated: false)
        navigationController.setToolbarHidden(true, animated: false)
        return navigationController
    }

    public func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {
        guard let calendarViewController = uiViewController.viewControllers.first as? ScrollCalendarViewController else {
            return
        }

        calendarViewController.setMemories(memories)
        calendarViewController.videoPlaybackConfiguration = videoPlaybackConfiguration
        calendarViewController.onSelectMemory = onSelectMemory
        calendarViewController.onSelectDate = onSelectDate
        uiViewController.setNavigationBarHidden(true, animated: false)
        uiViewController.setToolbarHidden(true, animated: false)
    }
}

public typealias CalendarView = ScrollCalendarView
