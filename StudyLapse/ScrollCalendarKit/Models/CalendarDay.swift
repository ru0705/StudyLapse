import Foundation

struct CalendarDay {
    let id = UUID()
    let date: Date
    let isCurrentMonth: Bool
    let memory: ScrollCalendarMemory?
}
