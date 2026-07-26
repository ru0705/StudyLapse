import Foundation

struct CalendarMonth {
    let id = UUID()
    let title: String
    let days: [CalendarDay]
    let memories: [ScrollCalendarMemory]
}
