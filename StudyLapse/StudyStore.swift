//
//  StudyStore.swift
//  StudyLapse
//
//  Created by OpenAI Codex on 2026/06/08.
//

import Foundation
import Combine
import SwiftData
import SwiftUI

enum StudyMode: String, CaseIterable, Codable, Identifiable {
    case solo = "一人で勉強"
    case withFriends = "友達と勉強"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .solo:
            return "一人"
        case .withFriends:
            return "友達"
        }
    }
}

struct StudySession: Identifiable, Codable, Equatable {
    let id: UUID
    var subject: String
    var memo: String
    var startedAt: Date
    var endedAt: Date
    var mode: StudyMode
    var friendName: String
    var recordingFileName: String?

    var duration: TimeInterval {
        endedAt.timeIntervalSince(startedAt)
    }
}

struct ActiveStudySession: Codable, Equatable {
    let id: UUID
    var subject: String
    var memo: String
    var startedAt: Date
    var mode: StudyMode
    var friendName: String
    var recordingFileName: String?
}

struct FriendProfile: Identifiable {
    let id: UUID
    var name: String
    var grade: String
    var accent: Color
    var streakDays: Int
    var isStudying: Bool
    var currentSubject: String?
    var studyStartedAt: Date?
    var statusMessage: String
}

struct StreakSnapshot {
    var currentDays: Int
    var bestDays: Int
    var studyDaysThisWeek: Int
    var earnedTickets: Int
    var availableTickets: Int
    var usedTickets: Int
    var isAtRiskToday: Bool
    var nextMilestone: Int
    var remainingToNextMilestone: Int
    var progressToNextMilestone: Double
    var statusMessage: String
    var protectionMessage: String
}

struct SubjectStudyBreakdown: Identifiable {
    let id = UUID()
    var subject: String
    var totalTime: TimeInterval
    var sessionCount: Int
}

struct DailyStudySummary {
    var date: Date
    var totalStudyTime: TimeInterval
    var sessionCount: Int
    var subjectBreakdowns: [SubjectStudyBreakdown]
    var notes: [String]
    var soloSessions: Int
    var friendSessions: Int
    var sessions: [StudySession]

    var hasStudy: Bool {
        sessionCount > 0
    }
}

@MainActor
final class StudyStore: ObservableObject {
    @Published private(set) var sessions: [StudySession] = []
    @Published var activeSession: ActiveStudySession? {
        didSet { refreshFriendStates() }
    }
    @Published var friends: [FriendProfile] = []

    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        load()
        refreshFriendStates()
    }

    var totalStudyTime: TimeInterval {
        sessions.reduce(0) { $0 + $1.duration }
    }

    var totalStudyHoursText: String {
        let hours = Int(totalStudyTime) / 3600
        let minutes = (Int(totalStudyTime) % 3600) / 60
        return "\(hours)時間\(minutes)分"
    }

    var streakSnapshot: StreakSnapshot {
        let calendar = Calendar.studyCalendar
        let studiedDays = uniqueStudiedDays()
        let today = calendar.startOfDay(for: Date())
        let studiedToday = studiedDays.contains(today)
        let studiedYesterday = studiedDays.contains(calendar.date(byAdding: .day, value: -1, to: today) ?? today)
        let isAtRiskToday = !studiedToday && studiedYesterday

        let current = protectedCurrentStreak(using: studiedDays)
        let best = bestStreak(using: studiedDays)
        let weekDays = studyDaysThisWeek(using: studiedDays)
        let earned = earnedTicketCount(using: studiedDays)
        let nextMilestone = max(((max(current.days, 0) / 7) + 1) * 7, 7)
        let remaining = max(nextMilestone - current.days, 0)
        let progressBase = current.days % 7
        let progress = remaining == 0 ? 1.0 : Double(progressBase) / 7.0

        let statusMessage: String
        if current.days == 0 {
            statusMessage = "今日の1回目を始めてストリークを作ろう"
        } else if remaining == 0 {
            statusMessage = "\(nextMilestone - 7)日達成！次は\(nextMilestone)日を目指そう"
        } else {
            statusMessage = "あと\(remaining)日で\(nextMilestone)日達成"
        }

        let protectionMessage: String
        if current.usedTickets > 0 {
            protectionMessage = "保護チケットを\(current.usedTickets)枚使って継続中"
        } else if earned == 0 {
            protectionMessage = "7日連続で保護チケットを獲得"
        } else {
            protectionMessage = "保護チケット \(earned)枚"
        }

        return StreakSnapshot(
            currentDays: current.days,
            bestDays: best,
            studyDaysThisWeek: weekDays,
            earnedTickets: earned,
            availableTickets: max(earned - current.usedTickets, 0),
            usedTickets: current.usedTickets,
            isAtRiskToday: isAtRiskToday,
            nextMilestone: nextMilestone,
            remainingToNextMilestone: remaining,
            progressToNextMilestone: progress,
            statusMessage: statusMessage,
            protectionMessage: protectionMessage
        )
    }

    var studyingFriendCount: Int {
        friends.filter(\.isStudying).count
    }

    var hasActiveSession: Bool {
        activeSession != nil
    }

    func sessions(on date: Date) -> [StudySession] {
        let calendar = Calendar.current
        return sessions
            .filter { calendar.isDate($0.startedAt, inSameDayAs: date) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func totalStudyTime(on date: Date) -> TimeInterval {
        sessions(on: date).reduce(0) { $0 + $1.duration }
    }

    func hasStudied(on date: Date) -> Bool {
        !sessions(on: date).isEmpty
    }

    func recordingURL(for session: StudySession) -> URL? {
        guard let fileName = session.recordingFileName else { return nil }
        return recordingURL(forFileName: fileName)
    }

    func recordingURL(forFileName fileName: String) -> URL {
        recordingDirectory().appendingPathComponent(fileName)
    }

    func featuredSession(on date: Date) -> StudySession? {
        sessions(on: date).first { $0.recordingFileName != nil } ?? sessions(on: date).first
    }

    func dailySummary(on date: Date) -> DailyStudySummary {
        let daySessions = sessions(on: date)
        let grouped = Dictionary(grouping: daySessions, by: \.subject)

        let breakdowns = grouped
            .map { subject, subjectSessions in
                SubjectStudyBreakdown(
                    subject: subject,
                    totalTime: subjectSessions.reduce(0) { $0 + $1.duration },
                    sessionCount: subjectSessions.count
                )
            }
            .sorted { $0.totalTime > $1.totalTime }

        return DailyStudySummary(
            date: date,
            totalStudyTime: daySessions.reduce(0) { $0 + $1.duration },
            sessionCount: daySessions.count,
            subjectBreakdowns: breakdowns,
            notes: daySessions.map(\.memo).filter { !$0.isEmpty },
            soloSessions: daySessions.filter { $0.mode == .solo }.count,
            friendSessions: daySessions.filter { $0.mode == .withFriends }.count,
            sessions: daySessions
        )
    }

    @discardableResult
    func startSession(subject: String, memo: String, mode: StudyMode, friendName: String) -> Bool {
        guard activeSession == nil else { return false }

        let newActiveSession = ActiveStudySession(
            id: UUID(),
            subject: subject,
            memo: memo,
            startedAt: Date(),
            mode: mode,
            friendName: friendName,
            recordingFileName: nil
        )

        deleteExistingActiveRecords()
        modelContext.insert(ActiveStudySessionRecord(activeSession: newActiveSession))
        saveContext()
        activeSession = newActiveSession
        return true
    }

    func attachRecordingToActiveSession(fileName: String) {
        guard var activeSession else { return }
        activeSession.recordingFileName = fileName
        self.activeSession = activeSession

        if let activeRecord = fetchActiveRecord() {
            activeRecord.recordingFileName = fileName
            saveContext()
        }
    }

    func endActiveSession(updatedMemo: String? = nil) {
        guard var activeSession else { return }
        if let updatedMemo {
            activeSession.memo = updatedMemo
        }

        let finishedSession = StudySession(
            id: activeSession.id,
            subject: activeSession.subject,
            memo: activeSession.memo,
            startedAt: activeSession.startedAt,
            endedAt: Date(),
            mode: activeSession.mode,
            friendName: activeSession.friendName,
            recordingFileName: activeSession.recordingFileName
        )

        modelContext.insert(StudySessionRecord(session: finishedSession))
        deleteExistingActiveRecords()
        saveContext()

        sessions.insert(finishedSession, at: 0)
        sessions.sort { $0.startedAt > $1.startedAt }
        self.activeSession = nil
    }

    private func load() {
        if fetchSessionRecords().isEmpty {
            seedSampleSessions()
        }

        sessions = fetchSessionRecords().map(\.studySession)
        activeSession = fetchActiveRecord()?.activeStudySession
    }

    private func fetchSessionRecords() -> [StudySessionRecord] {
        let descriptor = FetchDescriptor<StudySessionRecord>(
            sortBy: [SortDescriptor(\StudySessionRecord.startedAt, order: .reverse)]
        )

        do {
            return try modelContext.fetch(descriptor)
        } catch {
            return []
        }
    }

    private func fetchActiveRecord() -> ActiveStudySessionRecord? {
        let descriptor = FetchDescriptor<ActiveStudySessionRecord>()
        do {
            return try modelContext.fetch(descriptor).first
        } catch {
            return nil
        }
    }

    private func deleteExistingActiveRecords() {
        let descriptor = FetchDescriptor<ActiveStudySessionRecord>()
        guard let records = try? modelContext.fetch(descriptor) else { return }
        for record in records {
            modelContext.delete(record)
        }
    }

    private func saveContext() {
        do {
            try modelContext.save()
        } catch {
            assertionFailure("Failed to save study data: \(error)")
        }
    }

    private func seedSampleSessions() {
        for session in StudySession.sampleSessions {
            modelContext.insert(StudySessionRecord(session: session))
        }
        saveContext()
    }

    private func recordingDirectory() -> URL {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StudyRecordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func refreshFriendStates() {
        var baseFriends = FriendProfile.mockFriends

        if let activeSession, activeSession.mode == .withFriends,
           let index = baseFriends.firstIndex(where: { $0.name == activeSession.friendName }) {
            baseFriends[index].isStudying = true
            baseFriends[index].currentSubject = activeSession.subject
            baseFriends[index].studyStartedAt = activeSession.startedAt
            baseFriends[index].statusMessage = activeSession.memo.isEmpty ? "一緒に集中中" : activeSession.memo
        }

        friends = baseFriends
    }

    private func uniqueStudiedDays() -> [Date] {
        let calendar = Calendar.studyCalendar
        return Array(Set(sessions.map { calendar.startOfDay(for: $0.startedAt) })).sorted(by: >)
    }

    private func bestStreak(using studiedDays: [Date]) -> Int {
        let calendar = Calendar.studyCalendar
        guard let first = studiedDays.first else { return 0 }

        var best = 1
        var current = 1
        var previous = first

        for day in studiedDays.dropFirst() {
            let difference = calendar.dateComponents([.day], from: day, to: previous).day ?? 0
            if difference == 1 {
                current += 1
            } else {
                current = 1
            }
            best = max(best, current)
            previous = day
        }

        return best
    }

    private func studyDaysThisWeek(using studiedDays: [Date]) -> Int {
        let calendar = Calendar.studyCalendar
        guard let weekInterval = calendar.dateInterval(of: .weekOfYear, for: Date()) else { return 0 }
        return studiedDays.filter { weekInterval.contains($0) }.count
    }

    private func earnedTicketCount(using studiedDays: [Date]) -> Int {
        let calendar = Calendar.studyCalendar
        guard let first = studiedDays.first else { return 0 }

        var totalTickets = 0
        var currentRun = 1
        var previous = first

        for day in studiedDays.dropFirst() {
            let difference = calendar.dateComponents([.day], from: day, to: previous).day ?? 0
            if difference == 1 {
                currentRun += 1
            } else {
                totalTickets += currentRun / 7
                currentRun = 1
            }
            previous = day
        }

        totalTickets += currentRun / 7
        return totalTickets
    }

    private func protectedCurrentStreak(using studiedDays: [Date]) -> (days: Int, usedTickets: Int) {
        let calendar = Calendar.studyCalendar
        let studiedSet = Set(studiedDays)
        let earnedTickets = earnedTicketCount(using: studiedDays)
        let today = calendar.startOfDay(for: Date())

        let startDay: Date
        if studiedSet.contains(today) {
            startDay = today
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
                  studiedSet.contains(yesterday) {
            startDay = yesterday
        } else {
            return (0, 0)
        }

        var currentDay = startDay
        var streak = 0
        var usedTickets = 0

        while true {
            if studiedSet.contains(currentDay) {
                streak += 1
            } else if usedTickets < earnedTickets {
                streak += 1
                usedTickets += 1
            } else {
                break
            }

            guard let previousDay = calendar.date(byAdding: .day, value: -1, to: currentDay) else {
                break
            }
            currentDay = previousDay
        }

        return (streak, usedTickets)
    }
}

extension StudySessionRecord {
    convenience init(session: StudySession) {
        self.init(
            id: session.id,
            subject: session.subject,
            memo: session.memo,
            startedAt: session.startedAt,
            endedAt: session.endedAt,
            modeRawValue: session.mode.rawValue,
            friendName: session.friendName,
            recordingFileName: session.recordingFileName
        )
    }

    var studySession: StudySession {
        StudySession(
            id: id,
            subject: subject,
            memo: memo,
            startedAt: startedAt,
            endedAt: endedAt,
            mode: StudyMode(rawValue: modeRawValue) ?? .solo,
            friendName: friendName,
            recordingFileName: recordingFileName
        )
    }
}

extension ActiveStudySessionRecord {
    convenience init(activeSession: ActiveStudySession) {
        self.init(
            id: activeSession.id,
            subject: activeSession.subject,
            memo: activeSession.memo,
            startedAt: activeSession.startedAt,
            modeRawValue: activeSession.mode.rawValue,
            friendName: activeSession.friendName,
            recordingFileName: activeSession.recordingFileName
        )
    }

    var activeStudySession: ActiveStudySession {
        ActiveStudySession(
            id: id,
            subject: subject,
            memo: memo,
            startedAt: startedAt,
            mode: StudyMode(rawValue: modeRawValue) ?? .solo,
            friendName: friendName,
            recordingFileName: recordingFileName
        )
    }
}

extension FriendProfile {
    static let mockFriends: [FriendProfile] = {
        let now = Date()
        return [
            .init(
                id: UUID(),
                name: "あおい",
                grade: "高校3年生",
                accent: Color(red: 0.82, green: 0.73, blue: 0.69),
                streakDays: 14,
                isStudying: true,
                currentSubject: "英語",
                studyStartedAt: Calendar.current.date(byAdding: .minute, value: -46, to: now),
                statusMessage: "長文を2題やる！"
            ),
            .init(
                id: UUID(),
                name: "はると",
                grade: "高校2年生",
                accent: Color(red: 0.74, green: 0.71, blue: 0.66),
                streakDays: 9,
                isStudying: false,
                currentSubject: nil,
                studyStartedAt: nil,
                statusMessage: "20時から数学をやる予定"
            ),
            .init(
                id: UUID(),
                name: "みさき",
                grade: "高校3年生",
                accent: Color(red: 0.58, green: 0.46, blue: 0.34),
                streakDays: 18,
                isStudying: true,
                currentSubject: "化学",
                studyStartedAt: Calendar.current.date(byAdding: .minute, value: -18, to: now),
                statusMessage: "無機の総復習中"
            )
        ]
    }()
}

extension StudySession {
    static let sampleSessions: [StudySession] = {
        let calendar = Calendar.studyCalendar
        let now = Date()

        func session(daysAgo: Int, startHour: Int, startMinute: Int, durationMinutes: Int, subject: String, memo: String, mode: StudyMode, friendName: String = "") -> StudySession {
            let date = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
            let start = calendar.date(bySettingHour: startHour, minute: startMinute, second: 0, of: date) ?? date
            let end = calendar.date(byAdding: .minute, value: durationMinutes, to: start) ?? start
            return StudySession(
                id: UUID(),
                subject: subject,
                memo: memo,
                startedAt: start,
                endedAt: end,
                mode: mode,
                friendName: friendName,
                recordingFileName: nil
            )
        }

        return [
            session(daysAgo: 0, startHour: 18, startMinute: 20, durationMinutes: 110, subject: "数学", memo: "図形と方程式を2問解いた", mode: .solo),
            session(daysAgo: 1, startHour: 19, startMinute: 0, durationMinutes: 150, subject: "英語", memo: "長文2題と復習", mode: .withFriends, friendName: "あおい"),
            session(daysAgo: 2, startHour: 17, startMinute: 45, durationMinutes: 90, subject: "化学", memo: "無機まとめノート", mode: .solo),
            session(daysAgo: 3, startHour: 20, startMinute: 10, durationMinutes: 110, subject: "現代文", memo: "記述対策を1セット", mode: .withFriends, friendName: "みさき"),
            session(daysAgo: 4, startHour: 18, startMinute: 30, durationMinutes: 70, subject: "数学", memo: "微分の復習", mode: .solo),
            session(daysAgo: 5, startHour: 21, startMinute: 0, durationMinutes: 55, subject: "英語", memo: "単語テスト", mode: .solo),
            session(daysAgo: 6, startHour: 19, startMinute: 10, durationMinutes: 100, subject: "国語", memo: "古文単語と文法", mode: .withFriends, friendName: "はると"),
            session(daysAgo: 7, startHour: 18, startMinute: 0, durationMinutes: 85, subject: "物理", memo: "力学の問題演習", mode: .solo),
            session(daysAgo: 8, startHour: 20, startMinute: 15, durationMinutes: 95, subject: "化学", memo: "有機のまとめ", mode: .solo),
            session(daysAgo: 9, startHour: 19, startMinute: 25, durationMinutes: 120, subject: "数学", memo: "ベクトルの添削直し", mode: .withFriends, friendName: "あおい")
        ]
    }()
}

extension Calendar {
    static var studyCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ja_JP")
        calendar.timeZone = .current
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 1
        return calendar
    }
}
