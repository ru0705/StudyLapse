//
//  StudyStore.swift
//  StudyLapse
//
//  Created by OpenAI Codex on 2026/06/08.
//

import Foundation
import Observation
import SwiftData
import SwiftUI
import UIKit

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

enum ProfileAvatarEmoji {
    static let defaultValue = "🙂"
    static let choices = ["🙂", "😎", "🤓", "😊", "🥳", "😺", "🐶", "🐼", "🐸", "🦊", "🐻", "🐨", "🦁", "🐰", "🐹", "🍀", "🌈", "⭐️", "🔥", "🎧", "📚", "✏️", "🎯", "🚀"]

    static func normalized(_ value: String?) -> String {
        guard let value, choices.contains(value) else { return defaultValue }
        return value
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
    var remoteVideoPath: String? = nil
    var remoteThumbnailPath: String? = nil
    var syncState: StudySyncState = .local

    var duration: TimeInterval {
        endedAt.timeIntervalSince(startedAt)
    }
}

enum StudySyncState: String, Codable, Equatable {
    case local
    case pending
    case uploading
    case synced
    case failed

    var isCloudSynced: Bool {
        self == .synced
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
    var avatarEmoji: String = ProfileAvatarEmoji.defaultValue
    var isOnline: Bool = false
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
@Observable
final class StudyStore {
    private(set) var sessions: [StudySession] = []
    var activeSession: ActiveStudySession? {
        didSet { refreshFriendStates() }
    }
    var friends: [FriendProfile] = []
    private(set) var cloudProfile: CloudProfile?
    private(set) var cloudStreak: CloudStreakState?
    private(set) var cloudErrorMessage: String?
    private(set) var requiresCloudProfileSetup = false
    private(set) var friendRequests: [CloudFriendRequest] = []
    private(set) var isLoadingFriends = false
    private(set) var friendOperationMessage: String?
    private(set) var incomingCall: CloudCallInvite?
    private(set) var activeCall: CloudCallInvite?
    private(set) var isRefreshingCalls = false
    private(set) var callErrorMessage: String?

    private let modelContext: ModelContext
    private let cloudRepository = StudyCloudRepository()
    private var remoteMediaURLs: [UUID: URL] = [:]
    private var callRefreshTask: Task<Void, Never>?
    private var callHeartbeatTask: Task<Void, Never>?
    private var presenceHeartbeatTask: Task<Void, Never>?

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        load()
        refreshFriendStates()
    }

    var isCloudSyncEnabled: Bool {
        cloudProfile != nil
    }

    func restoreCloudSession() async {
        guard let userID = await cloudRepository.currentUserID() else { return }

        do {
            cloudProfile = try await cloudRepository.profile(for: userID)
            requiresCloudProfileSetup = cloudProfile == nil
            guard cloudProfile != nil else { return }
            await refreshCloudData()
            await refreshFriendData()
            await beginCallMonitoring()
        } catch {
            cloudErrorMessage = error.localizedDescription
        }
    }

    func authenticateCloudAccount(idToken: String) async {
        do {
            let userID = try await cloudRepository.signInWithApple(idToken: idToken)
            cloudProfile = try await cloudRepository.profile(for: userID)
            requiresCloudProfileSetup = cloudProfile == nil
            cloudErrorMessage = nil

            if cloudProfile != nil {
                await refreshCloudData()
                await refreshFriendData()
                await beginCallMonitoring()
            }
        } catch {
            cloudErrorMessage = error.localizedDescription
        }
    }

    func createCloudProfile(displayName: String, grade: String) async {
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGrade = grade.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedGrade.isEmpty,
              let userID = await cloudRepository.currentUserID() else {
            return
        }

        do {
            cloudProfile = try await cloudRepository.createProfile(
                userID: userID,
                displayName: trimmedName,
                grade: trimmedGrade
            )
            requiresCloudProfileSetup = false
            cloudErrorMessage = nil
            await syncLocalHistory()
            await refreshCloudData()
            await refreshFriendData()
            await beginCallMonitoring()
        } catch {
            cloudErrorMessage = error.localizedDescription
        }
    }

    func updateCloudProfile(displayName: String, grade: String, avatarEmoji: String) async {
        guard let userID = await cloudRepository.currentUserID(),
              cloudProfile != nil else { return }
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let level = grade.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !level.isEmpty else { return }

        do {
            cloudProfile = try await cloudRepository.updateProfile(
                userID: userID,
                displayName: name,
                grade: level,
                avatarEmoji: ProfileAvatarEmoji.normalized(avatarEmoji)
            )
            cloudErrorMessage = nil
        } catch {
            cloudErrorMessage = error.localizedDescription
        }
    }

    func refreshFriendData() async {
        guard isCloudSyncEnabled else {
            friendRequests = []
            refreshFriendStates()
            return
        }
        isLoadingFriends = true
        defer { isLoadingFriends = false }
        do {
            let (cloudFriends, requests) = try await (
                cloudRepository.fetchFriends(), cloudRepository.fetchReceivedFriendRequests()
            )
            var loadedFriends: [FriendProfile] = []
            for friend in cloudFriends {
                let presence = try await cloudRepository.fetchPresence(for: friend.profile.id)
                loadedFriends.append(FriendProfile(
                    id: friend.profile.id,
                    name: friend.profile.displayName,
                    grade: friend.profile.grade,
                    accent: Self.accentColor(for: friend.profile.id),
                    streakDays: friend.streak?.currentDays ?? 0,
                    isStudying: friend.activeSession != nil,
                    currentSubject: friend.activeSession?.subject,
                    studyStartedAt: friend.activeSession?.startedAt,
                    statusMessage: friend.activeSession?.memo.isEmpty == false ? friend.activeSession!.memo : "今は勉強していません",
                    avatarEmoji: ProfileAvatarEmoji.normalized(friend.profile.avatarEmoji),
                    isOnline: presence?.isOnline ?? false
                ))
            }
            friends = loadedFriends
            friendRequests = requests
            friendOperationMessage = nil
        } catch {
            friendOperationMessage = error.localizedDescription
        }
    }

    func sendFriendRequest(friendCode: String) async -> CloudProfile? {
        let code = friendCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return nil }
        do {
            let profile = try await cloudRepository.lookupFriend(friendCode: code)
            guard profile != nil else {
                friendOperationMessage = "招待コードが見つかりません。"
                return nil
            }
            try await cloudRepository.requestFriendship(friendCode: code)
            friendOperationMessage = "フレンド申請を送りました。"
            return profile
        } catch {
            friendOperationMessage = Self.friendErrorMessage(error)
            return nil
        }
    }

    func respondToFriendRequest(_ request: CloudFriendRequest, accept: Bool) async {
        do {
            try await cloudRepository.respondToFriendRequest(id: request.id, accept: accept)
            friendOperationMessage = accept ? "フレンドになりました。" : "申請を拒否しました。"
            await refreshFriendData()
        } catch {
            friendOperationMessage = Self.friendErrorMessage(error)
        }
    }

    func beginCallMonitoring() async {
        guard isCloudSyncEnabled, let userID = await cloudRepository.currentUserID() else { return }
        await updatePresence(isForeground: true, userID: userID)

        callRefreshTask?.cancel()
        callRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshCallState()
                try? await Task.sleep(for: .seconds(3))
            }
        }

        presenceHeartbeatTask?.cancel()
        presenceHeartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                await self?.updatePresence(isForeground: true, userID: userID)
            }
        }
    }

    func updateAppPresence(isForeground: Bool) async {
        guard let userID = await cloudRepository.currentUserID() else { return }
        if !isForeground {
            presenceHeartbeatTask?.cancel()
        }
        await updatePresence(isForeground: isForeground, userID: userID)
        if isForeground {
            await beginCallMonitoring()
        }
    }

    func startCall(with friend: FriendProfile) async {
        guard activeCall == nil else {
            callErrorMessage = "すでに通話中です。"
            return
        }
        do {
            activeCall = try await cloudRepository.createCallInvite(calleeUserID: friend.id)
            callErrorMessage = nil
        } catch {
            callErrorMessage = Self.callErrorMessage(for: error)
        }
    }

    func answerIncomingCall() async {
        guard let incomingCall else { return }
        do {
            activeCall = try await cloudRepository.updateCallInviteStatus(callID: incomingCall.id, status: "accepted")
            beginCallHeartbeat()
            self.incomingCall = nil
            callErrorMessage = nil
        } catch {
            callErrorMessage = Self.callErrorMessage(for: error)
        }
    }

    func declineIncomingCall() async {
        guard let incomingCall else { return }
        do {
            _ = try await cloudRepository.updateCallInviteStatus(callID: incomingCall.id, status: "declined")
            self.incomingCall = nil
        } catch {
            callErrorMessage = Self.callErrorMessage(for: error)
        }
    }

    func endCall() async {
        guard let activeCall else { return }
        let status = activeCall.status == "ringing" ? "cancelled" : "ended"
        do {
            _ = try await cloudRepository.updateCallInviteStatus(callID: activeCall.id, status: status)
        } catch {
            callErrorMessage = Self.callErrorMessage(for: error)
        }
        self.activeCall = nil
        callHeartbeatTask?.cancel()
        callHeartbeatTask = nil
    }

    private func refreshCallState() async {
        guard isCloudSyncEnabled else { return }
        isRefreshingCalls = true
        defer { isRefreshingCalls = false }
        do {
            let incoming = try await cloudRepository.fetchIncomingCallInvites()
            if incomingCall == nil { incomingCall = incoming.first }

            if let activeCall,
               let updated = try await cloudRepository.fetchCallInvite(id: activeCall.id) {
                self.activeCall = updated
                if updated.status == "accepted" {
                    beginCallHeartbeat()
                }
                if ["declined", "cancelled", "ended", "failed"].contains(updated.status) {
                    self.activeCall = nil
                    callHeartbeatTask?.cancel()
                    callHeartbeatTask = nil
                    if updated.status != "ended" { callErrorMessage = "通話は終了しました。" }
                }
            }
        } catch {
            // The next polling cycle retries transient realtime or network failures.
        }
    }

    private func beginCallHeartbeat() {
        guard activeCall?.status == "accepted", callHeartbeatTask == nil else { return }
        callHeartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(20))
                } catch {
                    return
                }
                guard let self, let callID = self.activeCall?.id else { return }
                do {
                    try await self.cloudRepository.heartbeatCall(callID: callID)
                } catch {
                    // A later polling cycle or heartbeat can recover from transient network loss.
                }
            }
        }
    }

    private func updatePresence(isForeground: Bool, userID: UUID) async {
        do {
            try await cloudRepository.upsertPresence(userID: userID, isForeground: isForeground)
            if isForeground { await refreshFriendData() }
        } catch {
            // Presence is advisory. A failed heartbeat must not block studying.
        }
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
        if let cloudStreak, isCloudSyncEnabled {
            return cloudStreakSnapshot(cloudStreak)
        }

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
        if let remoteURL = remoteMediaURLs[session.id] {
            return remoteURL
        }
        guard let fileName = session.recordingFileName else { return nil }
        return recordingURL(forFileName: fileName)
    }

    func recordingURL(forFileName fileName: String) -> URL {
        recordingDirectory().appendingPathComponent(fileName)
    }

    func featuredSession(on date: Date) -> StudySession? {
        sessions(on: date).first { recordingURL(for: $0) != nil } ?? sessions(on: date).first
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

        if isCloudSyncEnabled {
            Task {
                await syncActiveSession(newActiveSession)
            }
        }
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

        if isCloudSyncEnabled {
            Task {
                await syncFinishedSession(finishedSession)
            }
        }
    }

    private func load() {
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

    private func recordingDirectory() -> URL {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StudyRecordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func refreshFriendStates() {
        guard !isCloudSyncEnabled else { return }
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

    private static func accentColor(for id: UUID) -> Color {
        let palette: [Color] = [
            Color(red: 0.82, green: 0.73, blue: 0.69),
            Color(red: 0.58, green: 0.46, blue: 0.34),
            Color(red: 0.62, green: 0.71, blue: 0.77)
        ]
        return palette[abs(id.uuidString.hashValue) % palette.count]
    }

    private static func friendErrorMessage(_ error: Error) -> String {
        let text = error.localizedDescription
        if text.localizedCaseInsensitiveContains("not found") { return "招待コードが見つかりません。" }
        if text.localizedCaseInsensitiveContains("yourself") { return "自分自身は追加できません。" }
        if text.localizedCaseInsensitiveContains("already friends") { return "すでにフレンドです。" }
        if text.localizedCaseInsensitiveContains("already pending") { return "すでにフレンド申請を送っています。" }
        return "フレンド操作に失敗しました。通信状況を確認してもう一度試してください。"
    }

    private static func callErrorMessage(for error: Error) -> String {
        let text = error.localizedDescription.lowercased()
        if text.contains("not friends") { return "フレンドとだけ通話できます。" }
        if text.contains("already in call") { return "どちらかがすでに通話中です。" }
        if text.contains("not authenticated") { return "通話にはAppleサインインが必要です。" }
        return "通話を開始できませんでした。通信状況を確認してもう一度試してください。"
    }

    private func syncActiveSession(_ session: ActiveStudySession) async {
        guard let userID = await cloudRepository.currentUserID() else { return }
        do {
            try await cloudRepository.createActiveSession(session, userID: userID)
        } catch {
            cloudErrorMessage = error.localizedDescription
        }
    }

    private func syncFinishedSession(_ session: StudySession) async {
        do {
            let remoteSession = try await cloudRepository.complete(session)
            if let userID = await cloudRepository.currentUserID() {
                try? await cloudRepository.deleteActiveSession(userID: userID)
            }

            var updatedSession = remoteSession.studySession
            if let localURL = localRecordingURL(for: session) {
                let remotePath = try await cloudRepository.uploadVideo(
                    localURL: localURL,
                    userID: remoteSession.userId,
                    sessionID: session.id
                )
                try await cloudRepository.markMediaUploaded(
                    sessionID: session.id,
                    videoPath: remotePath
                )
                updatedSession.remoteVideoPath = remotePath
                updatedSession.syncState = .synced
                remoteMediaURLs[session.id] = try await cloudRepository.playableURL(for: remotePath)
            } else {
                updatedSession.syncState = .synced
            }

            replaceLocalSession(with: updatedSession)
            cloudStreak = try await cloudRepository.fetchStreak()
            cloudErrorMessage = nil
        } catch {
            markSessionSyncFailed(id: session.id, message: error.localizedDescription)
            cloudErrorMessage = error.localizedDescription
        }
    }

    private func syncLocalHistory() async {
        for session in sessions where !isSampleSession(session) && session.syncState != .synced {
            await syncFinishedSession(session)
        }
    }

    private func refreshCloudData() async {
        do {
            let remoteSessions = try await cloudRepository.fetchMySessions().map(\.studySession)
            let pendingLocalSessions = sessions.filter {
                !$0.syncState.isCloudSynced && !isSampleSession($0)
            }
            var merged = Dictionary(uniqueKeysWithValues: remoteSessions.map { ($0.id, $0) })
            for localSession in pendingLocalSessions {
                guard var remoteSession = merged[localSession.id] else {
                    merged[localSession.id] = localSession
                    continue
                }

                // Keep the on-device recording playable while the matching cloud row finishes media sync.
                remoteSession.recordingFileName = localSession.recordingFileName
                if remoteSession.remoteVideoPath == nil {
                    remoteSession.remoteVideoPath = localSession.remoteVideoPath
                    remoteSession.remoteThumbnailPath = localSession.remoteThumbnailPath
                    remoteSession.syncState = localSession.syncState
                }
                merged[localSession.id] = remoteSession
            }
            sessions = merged.values.sorted { $0.startedAt > $1.startedAt }

            for session in remoteSessions {
                guard let path = session.remoteVideoPath else { continue }
                remoteMediaURLs[session.id] = try? await cloudRepository.playableURL(for: path)
            }
            cloudStreak = try await cloudRepository.fetchStreak()
        } catch {
            cloudErrorMessage = error.localizedDescription
        }
    }

    private func cloudStreakSnapshot(_ streak: CloudStreakState) -> StreakSnapshot {
        let current = streak.currentDays
        let nextMilestone = max(((max(current, 0) / 7) + 1) * 7, 7)
        let remaining = max(nextMilestone - current, 0)
        let progress = Double(current % 7) / 7.0
        let studiedDays = uniqueStudiedDays()
        let calendar = Calendar.studyCalendar
        let today = calendar.startOfDay(for: Date())
        let isAtRiskToday = !studiedDays.contains(today) && studiedDays.contains(
            calendar.date(byAdding: .day, value: -1, to: today) ?? today
        )

        return StreakSnapshot(
            currentDays: current,
            bestDays: streak.bestDays,
            studyDaysThisWeek: studyDaysThisWeek(using: studiedDays),
            earnedTickets: streak.availableTickets + streak.usedTickets,
            availableTickets: streak.availableTickets,
            usedTickets: streak.usedTickets,
            isAtRiskToday: isAtRiskToday,
            nextMilestone: nextMilestone,
            remainingToNextMilestone: remaining,
            progressToNextMilestone: progress,
            statusMessage: current == 0
                ? "今日の1回目を始めてストリークを作ろう"
                : "あと\(remaining)日で\(nextMilestone)日達成",
            protectionMessage: streak.availableTickets > 0
                ? "保護チケット \(streak.availableTickets)枚"
                : "7日連続で保護チケットを獲得"
        )
    }

    private func localRecordingURL(for session: StudySession) -> URL? {
        guard let fileName = session.recordingFileName else { return nil }
        let url = recordingURL(forFileName: fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func replaceLocalSession(with session: StudySession) {
        sessions.removeAll { $0.id == session.id }
        sessions.insert(session, at: 0)
        sessions.sort { $0.startedAt > $1.startedAt }

        if let record = fetchSessionRecords().first(where: { $0.id == session.id }) {
            record.remoteVideoPath = session.remoteVideoPath
            record.remoteThumbnailPath = session.remoteThumbnailPath
            record.syncStateRawValue = session.syncState.rawValue
            record.lastSyncError = nil
            saveContext()
        }
    }

    private func markSessionSyncFailed(id: UUID, message: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].syncState = .failed

        if let record = fetchSessionRecords().first(where: { $0.id == id }) {
            record.syncStateRawValue = StudySyncState.failed.rawValue
            record.lastSyncError = message
            saveContext()
        }
    }

    private func isSampleSession(_ session: StudySession) -> Bool {
        Set([
            "図形と方程式を2問解いた", "長文2題と復習", "無機まとめノート", "記述対策を1セット",
            "微分の復習", "単語テスト", "古文単語と文法", "力学の問題演習", "有機のまとめ", "ベクトルの添削直し"
        ]).contains(session.memo)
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
            recordingFileName: session.recordingFileName,
            remoteVideoPath: session.remoteVideoPath,
            remoteThumbnailPath: session.remoteThumbnailPath,
            syncStateRawValue: session.syncState.rawValue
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
            recordingFileName: recordingFileName,
            remoteVideoPath: remoteVideoPath,
            remoteThumbnailPath: remoteThumbnailPath,
            syncState: StudySyncState(rawValue: syncStateRawValue ?? StudySyncState.local.rawValue) ?? .local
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
