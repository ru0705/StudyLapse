import Foundation
import UIKit

extension ScrollCalendarViewController {
    func setupData() {
        let baseDate = calendar.date(
            from: calendar.dateComponents([.year, .month], from: Date())
        )!

        firstMonthDate = calendar.date(byAdding: .month, value: -24, to: baseDate)!
        lastMonthDate = baseDate

        months = makeMonths(from: firstMonthDate, to: lastMonthDate, memories: memories)
    }

    func makeMonths(
        from startDate: Date,
        to endDate: Date,
        memories: [ScrollCalendarMemory]
    ) -> [CalendarMonth] {
        var result: [CalendarMonth] = []
        var currentDate = startDate

        while currentDate <= endDate {
            let year = calendar.component(.year, from: currentDate)
            let month = calendar.component(.month, from: currentDate)
            result.append(makeCalendarMonth(year: year, month: month, memories: memories))

            guard let nextDate = calendar.date(byAdding: .month, value: 1, to: currentDate) else {
                break
            }

            currentDate = nextDate
        }

        return result
    }

    func prependMonthsIfNeeded() {
        guard mode == .calendar else { return }
        guard !isPrependingMonths else { return }
        guard collectionView.contentOffset.y < 900 else { return }
        isPrependingMonths = true

        let oldContentHeight = collectionView.contentSize.height
        let oldOffsetY = collectionView.contentOffset.y

        let newFirstMonthDate = calendar.date(byAdding: .month, value: -12, to: firstMonthDate)!
        let newMonths = makeMonths(
            from: newFirstMonthDate,
            to: calendar.date(byAdding: .month, value: -1, to: firstMonthDate)!,
            memories: memories
        )

        firstMonthDate = newFirstMonthDate
        months.insert(contentsOf: newMonths, at: 0)

        collectionView.reloadData()
        collectionView.layoutIfNeeded()

        let newContentHeight = collectionView.contentSize.height
        let heightDifference = newContentHeight - oldContentHeight
        collectionView.contentOffset.y = oldOffsetY + heightDifference
        isPrependingMonths = false
    }

    private func makeCalendarMonth(
        year: Int,
        month: Int,
        memories: [ScrollCalendarMemory]
    ) -> CalendarMonth {
        let firstDate = calendar.date(from: DateComponents(year: year, month: month, day: 1))!

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "M月 yyyy"

        let monthMemories = memories
            .filter { memory in
                calendar.isDate(memory.date, equalTo: firstDate, toGranularity: .month)
            }
            .sorted { $0.date < $1.date }

        return CalendarMonth(
            title: formatter.string(from: firstDate),
            days: makeCalendarDays(year: year, month: month, memories: memories),
            memories: monthMemories
        )
    }

    private func makeCalendarDays(
        year: Int,
        month: Int,
        memories: [ScrollCalendarMemory]
    ) -> [CalendarDay] {
        let firstDay = calendar.date(from: DateComponents(year: year, month: month, day: 1))!
        let numberOfDays = calendar.range(of: .day, in: .month, for: firstDay)!.count
        let weekday = calendar.component(.weekday, from: firstDay)
        let leadingCount = weekday - 1

        var days: [CalendarDay] = []

        let previousMonthDate = calendar.date(byAdding: .month, value: -1, to: firstDay)!
        let previousMonthDays = calendar.range(of: .day, in: .month, for: previousMonthDate)!.count

        for index in 0..<leadingCount {
            let day = previousMonthDays - leadingCount + index + 1
            let date = calendar.date(
                from: DateComponents(
                    year: calendar.component(.year, from: previousMonthDate),
                    month: calendar.component(.month, from: previousMonthDate),
                    day: day
                )
            )!

            days.append(CalendarDay(
                date: date,
                isCurrentMonth: false,
                memory: findMemory(on: date, from: memories)
            ))
        }

        for day in 1...numberOfDays {
            let date = calendar.date(from: DateComponents(year: year, month: month, day: day))!

            days.append(CalendarDay(
                date: date,
                isCurrentMonth: true,
                memory: findMemory(on: date, from: memories)
            ))
        }

        while days.count % 7 != 0 {
            let lastDate = days.last!.date
            let nextDate = calendar.date(byAdding: .day, value: 1, to: lastDate)!

            days.append(CalendarDay(
                date: nextDate,
                isCurrentMonth: false,
                memory: findMemory(on: nextDate, from: memories)
            ))
        }

        return days
    }

    private func findMemory(on date: Date, from memories: [ScrollCalendarMemory]) -> ScrollCalendarMemory? {
        memories
            .filter { calendar.isDate($0.date, inSameDayAs: date) }
            .max { $0.date < $1.date }
    }
}
