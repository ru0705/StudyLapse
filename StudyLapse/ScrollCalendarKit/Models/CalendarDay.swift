import Foundation

struct CalendarDay {
    let id = UUID()
    let date: Date
    let isCurrentMonth: Bool
    let memories: [ScrollCalendarMemory]

    var memory: ScrollCalendarMemory? { memories.last }
}
