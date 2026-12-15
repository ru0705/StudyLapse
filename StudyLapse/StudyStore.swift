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
import UserNotifications

enum StudyReminderScheduler {
    private static let notificationPrefix = "study-reminder-"

    static func requestPermissionAndSchedule(streak: StreakSnapshot, hasStudiedToday: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let granted: Bool
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            granted = true
        case .notDetermined:
            granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        default:
            granted = false
        }
        guard granted else { return false }

        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(notificationPrefix) })

        let calendar = Calendar.current
        for offset in 0..<14 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: Date()) else { continue }
            var components = calendar.dateComponents([.year, .month, .day], from: date)
            components.hour = 18
            components.minute = 0
            guard let fireDate = calendar.date(from: components), fireDate > Date() else { continue }

            let content = UNMutableNotificationContent()
            content.title = "StudyLapse"
            let ordinal = calendar.ordinality(of: .day, in: .era, for: date) ?? offset
            let message = ordinal.isMultiple(of: 2)
                ? "おかえり。まず15分だけ、始めてみよう。"
                : "机に向かえたら今日はもう一歩前進。"
            content.body = offset == 0 && streak.isAtRiskToday && !hasStudiedToday
                ? message + " 今日の記録で連続\(max(streak.currentDays, 1))日をキープできます。"
                : message
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: notificationPrefix + ISO8601DateFormatter().string(from: date),
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            )
            try? await center.add(request)
        }
        return true
    }

    static func clearScheduledReminders() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(notificationPrefix) })
    }
}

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
    static let defaultValue = "✍️"

    static func normalized(_ value: String?) -> String {
        guard let value else { return defaultValue }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keep the entered grapheme sequence intact, including skin tones and joined emoji.
        return trimmed.isEmpty ? defaultValue : trimmed
    }

    static func lastEmoji(in value: String) -> String? {
        value.reversed().first(where: { character in
            character.unicodeScalars.contains { scalar in
                scalar.properties.isEmojiPresentation || scalar.properties.isEmoji
            }
        }).map(String.init)
    }
}

enum ProfileAvatarColor: String, CaseIterable {
    case rose, peach, sun, mint, sky, lavender

    static func normalized(_ value: String?) -> String {
        ProfileAvatarColor(rawValue: value ?? "")?.rawValue ?? ProfileAvatarColor.rose.rawValue
    }
}

enum ProfileThemeColor: String, CaseIterable {
    case rose, peach, sun, mint, sky, lavender

    static func normalized(_ value: String?) -> String {
        ProfileThemeColor(rawValue: value ?? "")?.rawValue ?? ProfileThemeColor.rose.rawValue
    }

    var accentColor: Color {
        switch self {
        case .rose: StudyTheme.defaultAccent
        case .peach: Color(red: 0.93, green: 0.47, blue: 0.18)
        case .sky: Color(red: 0.27, green: 0.62, blue: 0.90)
        case .sun: Color(red: 0.88, green: 0.62, blue: 0.12)
        case .mint: Color(red: 0.22, green: 0.64, blue: 0.45)
        case .lavender: Color(red: 0.53, green: 0.42, blue: 0.83)
        }
    }
}

enum SubjectColor: String, CaseIterable {
    // Legacy colors stay decodable for existing subjects; new selections use selectableCases.
    case yellow, lime, green, cyan, blue, purple, pink, red, orange
    case rose, teal, indigo, brown

    static let selectableCases: [SubjectColor] = [.yellow, .lime, .green, .cyan, .blue, .purple, .pink, .red, .orange]

    var color: Color {
        switch self {
        case .yellow: Color(red: 0.93, green: 0.72, blue: 0.08)
        case .lime: Color(red: 0.52, green: 0.75, blue: 0.18)
        case .cyan: Color(red: 0.10, green: 0.65, blue: 0.78)
        case .blue: Color(red: 0.31, green: 0.55, blue: 0.88)
        case .green: Color(red: 0.25, green: 0.63, blue: 0.40)
        case .purple: Color(red: 0.48, green: 0.39, blue: 0.78)
        case .pink: Color(red: 0.86, green: 0.34, blue: 0.62)
        case .red: Color(red: 0.88, green: 0.25, blue: 0.31)
        case .orange: Color(red: 0.91, green: 0.58, blue: 0.18)
        case .rose: Color(red: 0.91, green: 0.40, blue: 0.56)
        case .teal: Color(red: 0.12, green: 0.59, blue: 0.58)
        case .indigo: Color(red: 0.25, green: 0.34, blue: 0.72)
        case .brown: Color(red: 0.49, green: 0.34, blue: 0.23)
        }
    }
}

nonisolated enum FriendStudyStatus: String, CaseIterable, Codable, Identifiable {
    case studying
    case available
    case resting
    case offline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .studying: "勉強中"
        case .available: "誘ってOK"
        case .resting: "休憩中"
        case .offline: "オフライン"
        }
    }

    var detail: String {
        switch self {
        case .studying: "集中しています"
        case .available: "通話や一緒の勉強に誘えます"
        case .resting: "今は通話を始めません"
        case .offline: "今は応答できません"
        }
    }

    var symbol: String {
        switch self {
        case .studying: "🟢"
        case .available: "🟡"
        case .resting: "🟠"
        case .offline: "⚪"
        }
    }

    var badgeColor: Color {
        switch self {
        case .studying: .green
        case .available: .yellow
        case .resting: .orange
        case .offline: .gray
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
    var remoteVideoPath: String? = nil
    var remoteThumbnailPath: String? = nil
    var syncState: StudySyncState = .local
    var visibility: StudyLogVisibility = .friends

    var duration: TimeInterval {
        endedAt.timeIntervalSince(startedAt)
    }
}

enum StudyLogVisibility: String, CaseIterable, Codable, Identifiable {
    case privateOnly = "自分のみ"
    case friends = "フレンドに公開"

    var id: String { rawValue }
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
    var visibility: StudyLogVisibility = .privateOnly
    // A paused session remains recoverable after the app is backgrounded or terminated.
    var pausedAt: Date? = nil
    // Nil represents sessions created before the optional, privacy-first AI check existed.
    var focusAnalysisEnabled: Bool? = nil

    var isFocusAnalysisEnabled: Bool { focusAnalysisEnabled ?? false }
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
    var avatarColor: String = ProfileAvatarColor.rose.rawValue
    var isOnline: Bool = false
    var studyStatus: FriendStudyStatus = .offline
    var todayStudyTime: TimeInterval = 0

    var todayStudyTimeText: String {
        let hours = Int(todayStudyTime) / 3600
        let minutes = (Int(todayStudyTime) % 3600) / 60
        return "\(hours)時間\(minutes)分"
    }
}

struct StreakSnapshot {
    var currentDays: Int
    var bestDays: Int
    var isAtRiskToday: Bool
}

struct SubjectStudyBreakdown: Identifiable {
    let id = UUID()
    var subject: String
    var totalTime: TimeInterval
    var sessionCount: Int
}

struct WeeklySubjectSlice: Identifiable {
    let id = UUID()
    let subject: String
    let totalTime: TimeInterval
}

struct FeedStudySession: Identifiable {
    let session: StudySession
    let authorID: UUID
    let authorName: String
    let authorEmoji: String
    var likeCount: Int
    var isLikedByCurrentUser: Bool

    var id: UUID { session.id }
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
    private(set) var cloudErrorMessage: String?
    private(set) var requiresCloudProfileSetup = false
    private(set) var friendRequests: [CloudFriendRequest] = []
    private(set) var isLoadingFriends = false
    private(set) var friendOperationMessage: String?
    private(set) var incomingCall: CloudCallInvite?
    private(set) var activeCall: CloudCallInvite?
    private(set) var isRefreshingCalls = false
    private(set) var callErrorMessage: String?
    private(set) var studyStatus: FriendStudyStatus
    private(set) var customSubjects: [String] = []
    private(set) var hiddenStarterSubjects: Set<String> = []
    private(set) var subjectColors: [String: String] = [:]
    private(set) var feedSessions: [FeedStudySession] = []
    private(set) var inAppNotifications: [CloudInAppNotification] = []
    private(set) var profileThemeColor = ProfileThemeColor.rose.rawValue
    private(set) var isRestoringCloudSession = true
    private(set) var isLoadingFeed = false
    private(set) var hasAuthenticatedCloudSession = false
    let isDemoMode: Bool

    private let modelContext: ModelContext
    private let environment: AppEnvironment
    private let cloudRepository = StudyCloudRepository()
    private var remoteMediaURLs: [UUID: URL] = [:]
    private var remoteMediaURLExpiresAt: [UUID: Date] = [:]
    private var syncingSessionIDs: Set<UUID> = []
    private var callRefreshTask: Task<Void, Never>?
    private var callHeartbeatTask: Task<Void, Never>?
    private var presenceHeartbeatTask: Task<Void, Never>?
    private static let statusBeforeCallKey = "friendStudyStatusBeforeCall"
    private static let idleCallPollingInterval: Duration = .seconds(15)
    private static let activeCallPollingInterval: Duration = .seconds(5)

    init(modelContext: ModelContext, environment: AppEnvironment) {
        self.modelContext = modelContext
        self.environment = environment
        isDemoMode = environment.isDemo
        if UserDefaults.standard.object(forKey: Self.calendarStartDateKey) == nil {
            UserDefaults.standard.set(Date(), forKey: Self.calendarStartDateKey)
        }
        studyStatus = FriendStudyStatus(rawValue: UserDefaults.standard.string(forKey: "friendStudyStatus") ?? "") ?? .offline
        load()
        loadHiddenStarterSubjects()
        loadCustomSubjects()
        loadSubjectColors()
        refreshFriendStates()
        if environment.isDemo {
            seedDemoDataIfNeeded()
        }
    }

    var isCloudSyncEnabled: Bool {
        !environment.isDemo && cloudProfile != nil
    }

    func restoreCloudSession() async {
        if environment.isDemo {
            isRestoringCloudSession = false
            return
        }
        guard let userID = await cloudRepository.currentUserID() else {
            isRestoringCloudSession = false
            return
        }
        hasAuthenticatedCloudSession = true
        loadProfileTheme(for: userID)

        // Authentication is already stored locally. Do not keep the launch
        // screen up while a network request for the profile is in flight.
        isRestoringCloudSession = false
        Task { [weak self] in
            guard let self else { return }
            do {
                self.cloudProfile = try await self.cloudRepository.profile(for: userID)
                self.requiresCloudProfileSetup = self.cloudProfile == nil
                guard self.cloudProfile != nil else {
                    return
                }

                // Load independent data concurrently after the home screen is visible.
                async let cloudData: Void = self.refreshCloudData()
                async let subjects: Void = self.refreshSubjects()
                async let friends: Void = self.refreshFriendData()
                async let feed: Void = self.refreshFeed()
                async let notifications: Void = self.refreshInAppNotifications()
                _ = await (cloudData, subjects, friends, feed, notifications)
                await self.beginCallMonitoring()
            } catch {
                self.requiresCloudProfileSetup = false
                self.cloudErrorMessage = StudyCloudErrorMessage.message(for: error)
            }
        }
    }

    func authenticateCloudAccount(idToken: String) async {
        isRestoringCloudSession = true
        defer { isRestoringCloudSession = false }
        do {
            let userID = try await cloudRepository.signInWithApple(idToken: idToken)
            hasAuthenticatedCloudSession = true
            loadProfileTheme(for: userID)
            cloudProfile = try await cloudRepository.profile(for: userID)
            requiresCloudProfileSetup = cloudProfile == nil
            cloudErrorMessage = nil

            if cloudProfile != nil {
                await refreshCloudData()
                await refreshSubjects()
                await refreshFriendData()
                await refreshFeed()
                await refreshInAppNotifications()
                await beginCallMonitoring()
            }
        } catch {
            requiresCloudProfileSetup = false
            cloudErrorMessage = StudyCloudErrorMessage.message(for: error)
        }
    }

    func signInWithEmail(email: String, password: String) async -> Bool {
        do {
            let userID = try await cloudRepository.signInWithEmail(email: email, password: password)
            hasAuthenticatedCloudSession = true
            cloudErrorMessage = nil
            await loadCloudProfileAndSharedData(for: userID)
            return true
        } catch {
            cloudErrorMessage = StudyCloudErrorMessage.message(for: error)
            return false
        }
    }

    @discardableResult
    func signOutCloudAccount() async -> Bool {
        guard !environment.isDemo else {
            cloudErrorMessage = "デモ版ではログアウトできません。"
            return false
        }
        isRestoringCloudSession = true
        defer { isRestoringCloudSession = false }
        do {
            try await cloudRepository.signOut()
            callRefreshTask?.cancel()
            callHeartbeatTask?.cancel()
            presenceHeartbeatTask?.cancel()
            cloudProfile = nil
            friends = []
            friendRequests = []
            feedSessions = []
            inAppNotifications = []
            incomingCall = nil
            activeCall = nil
            hasAuthenticatedCloudSession = false
            requiresCloudProfileSetup = false
            cloudErrorMessage = nil
            return true
        } catch {
            cloudErrorMessage = "ログアウトできませんでした。通信を確認してもう一度お試しください。"
            return false
        }
    }

    private func loadCloudProfileAndSharedData(for userID: UUID) async {
        loadProfileTheme(for: userID)
        do {
            cloudProfile = try await cloudRepository.profile(for: userID)
            requiresCloudProfileSetup = cloudProfile == nil
        } catch {
            cloudProfile = nil
            requiresCloudProfileSetup = false
            cloudErrorMessage = StudyCloudErrorMessage.message(for: error)
            return
        }
        guard cloudProfile != nil else { return }

        async let cloudData: Void = refreshCloudData()
        async let subjects: Void = refreshSubjects()
        async let friends: Void = refreshFriendData()
        async let feed: Void = refreshFeed()
        async let notifications: Void = refreshInAppNotifications()
        _ = await (cloudData, subjects, friends, feed, notifications)
        await beginCallMonitoring()
    }

    func createCloudProfile(displayName: String, grade: String) async {
        let trimmedName = String(displayName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(10))
        let trimmedGrade = String(grade.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        guard !trimmedName.isEmpty,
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
            await refreshCloudData()
            await refreshSubjects()
            await refreshFriendData()
            await refreshFeed()
            await refreshInAppNotifications()
            await beginCallMonitoring()
        } catch {
            cloudErrorMessage = StudyCloudErrorMessage.message(for: error)
        }
    }

    func updateCloudProfile(
        displayName: String,
        grade: String,
        avatarEmoji: String,
        avatarColor: String = ProfileAvatarColor.rose.rawValue,
        themeColor _: String = ProfileThemeColor.rose.rawValue
    ) async {
        if environment.isDemo, let profile = cloudProfile {
            let name = String(displayName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(10))
            let level = String(grade.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
            guard !name.isEmpty else { return }
            cloudProfile = CloudProfile(
                id: profile.id,
                displayName: name,
                grade: level,
                friendCode: profile.friendCode,
                avatarEmoji: ProfileAvatarEmoji.normalized(avatarEmoji),
                avatarColor: ProfileAvatarColor.normalized(avatarColor)
            )
            return
        }
        guard let userID = await cloudRepository.currentUserID(),
              cloudProfile != nil else { return }
        let name = String(displayName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(10))
        let level = String(grade.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        guard !name.isEmpty else { return }

        do {
            cloudProfile = try await cloudRepository.updateProfile(
                userID: userID,
                displayName: name,
                grade: level,
                avatarEmoji: ProfileAvatarEmoji.normalized(avatarEmoji),
                avatarColor: ProfileAvatarColor.normalized(avatarColor)
            )
            cloudErrorMessage = nil
        } catch {
            cloudErrorMessage = error.localizedDescription
        }
    }

    func setProfileThemeColor(_ rawValue: String) async {
        let theme = ProfileThemeColor.normalized(rawValue)
        profileThemeColor = theme
        StudyTheme.activeThemeColor = theme
        guard let userID = await cloudRepository.currentUserID() else { return }
        UserDefaults.standard.set(theme, forKey: Self.themeKey(for: userID))
    }

    func refreshFriendData() async {
        if environment.isDemo { return }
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
                let presence = friend.presence
                loadedFriends.append(FriendProfile(
                    id: friend.profile.id,
                    name: friend.profile.displayName,
                    grade: friend.profile.grade,
                    accent: Self.accentColor(for: friend.profile.id),
                    streakDays: friend.streakDays,
                    isStudying: presence?.effectiveStudyStatus == .studying || friend.activeSession != nil,
                    currentSubject: friend.activeSession?.subject,
                    studyStartedAt: friend.activeSession?.startedAt,
                    statusMessage: friend.activeSession?.memo.isEmpty == false ? friend.activeSession!.memo : (presence?.effectiveStudyStatus.detail ?? FriendStudyStatus.offline.detail),
                    avatarEmoji: ProfileAvatarEmoji.normalized(friend.profile.avatarEmoji),
                    avatarColor: ProfileAvatarColor.normalized(friend.profile.avatarColor),
                    isOnline: presence?.isOnline ?? false,
                    studyStatus: presence?.effectiveStudyStatus ?? .offline,
                    todayStudyTime: friend.todayStudyTime
                ))
            }
            friends = loadedFriends
            friendRequests = requests
            friendOperationMessage = nil
        } catch {
            friendOperationMessage = error.localizedDescription
        }
    }

    /// Refreshes all information shown on the home screen after a pull-to-refresh gesture.
    func refreshHomeData() async {
        guard isCloudSyncEnabled else {
            refreshFriendStates()
            return
        }

        async let cloudData: Void = refreshCloudData()
        async let friends: Void = refreshFriendData()
        async let feed: Void = refreshFeed()
        async let notifications: Void = refreshInAppNotifications()
        _ = await (cloudData, friends, feed, notifications)
    }

    func refreshFeed() async {
        if environment.isDemo { return }
        guard isCloudSyncEnabled, let currentUserID = await cloudRepository.currentUserID() else {
            feedSessions = []
            return
        }

        isLoadingFeed = true
        defer { isLoadingFeed = false }
        do {
            let remoteItems = try await cloudRepository.fetchHomeFeed()
            let localSessionIDs = Set(sessions.map(\.id))
            let remoteSessionsByID = Dictionary(uniqueKeysWithValues: remoteItems.map { ($0.id, $0) })
            var refreshedFeed = remoteItems
                .filter { !localSessionIDs.contains($0.id) }
                .map { remote in
                return FeedStudySession(
                    session: remote.studySession.studySession,
                    authorID: remote.userId,
                    authorName: remote.authorName,
                    authorEmoji: remote.authorEmoji,
                    likeCount: remote.likeCount,
                    isLikedByCurrentUser: remote.isLikedByCurrentUser
                )
            }
            refreshedFeed.append(contentsOf: sessions.compactMap { session in
                let remoteSession = remoteSessionsByID[session.id]
                // Records made before an account/profile exists stay local to this device.
                // Only cloud-backed records, or a newly created public record currently
                // waiting to upload, belong in Everyone's Log.
                guard remoteSession != nil ||
                        (session.visibility == .friends && session.syncState != .local) else {
                    return nil
                }
                return FeedStudySession(
                    session: session,
                    authorID: remoteSession?.userId ?? currentUserID,
                    authorName: remoteSession?.authorName ?? cloudProfile?.displayName ?? "",
                    authorEmoji: remoteSession?.authorEmoji ?? cloudProfile?.avatarEmoji ?? "",
                    likeCount: remoteSession?.likeCount ?? 0,
                    isLikedByCurrentUser: remoteSession?.isLikedByCurrentUser ?? false
                )
            })
            for feedSession in refreshedFeed {
                guard let path = feedSession.session.remoteVideoPath,
                      needsRemoteMediaURLRefresh(for: feedSession.id) else { continue }
                cacheRemoteMediaURL(
                    try? await cloudRepository.playableURL(for: path),
                    for: feedSession.id
                )
            }
            feedSessions = refreshedFeed.sorted { $0.session.startedAt > $1.session.startedAt }
        } catch {
            // A local feed remains available while cloud data is unavailable.
        }
    }

    func toggleLike(for feedSession: FeedStudySession) async {
        guard let currentUserID = await cloudRepository.currentUserID(), feedSession.authorID != currentUserID else { return }
        do {
            if feedSession.isLikedByCurrentUser {
                try await cloudRepository.removeLike(sessionID: feedSession.id)
            } else {
                try await cloudRepository.addLike(sessionID: feedSession.id)
            }
            if let index = feedSessions.firstIndex(where: { $0.id == feedSession.id }) {
                feedSessions[index].isLikedByCurrentUser.toggle()
                feedSessions[index].likeCount += feedSessions[index].isLikedByCurrentUser ? 1 : -1
            }
            // Reload the shared count so another device sees the same value after its next refresh.
            await refreshFeed()
        } catch {
            cloudErrorMessage = "いいねを更新できませんでした。通信を確認してもう一度お試しください。"
        }
    }

    func refreshInAppNotifications() async {
        if environment.isDemo { return }
        guard isCloudSyncEnabled else {
            inAppNotifications = []
            return
        }
        do {
            // This only writes an in-app row after today's study exists; it never
            // schedules a device notification or requests notification permission.
            try await cloudRepository.recordDailyStreakInAppNotification()
            inAppNotifications = try await cloudRepository.fetchInAppNotifications()
        } catch {
            // Notifications are supplementary; retain the last loaded list offline.
        }
    }

    func sendFriendRequest(friendCode: String) async -> CloudProfile? {
        guard !environment.isDemo else {
            friendOperationMessage = "デモ版ではフレンド申請を送れません。"
            return nil
        }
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
        guard !environment.isDemo else {
            friendOperationMessage = "デモ版ではフレンド申請を操作できません。"
            return
        }
        do {
            try await cloudRepository.respondToFriendRequest(id: request.id, accept: accept)
            friendOperationMessage = accept ? "フレンドになりました。" : "申請を拒否しました。"
            await refreshFriendData()
            if accept {
                // The RLS policy exposes existing friend-visible logs as soon as the friendship exists.
                await refreshFeed()
            }
        } catch {
            friendOperationMessage = Self.friendErrorMessage(error)
        }
    }

    func removeFriend(_ friend: FriendProfile) async -> Bool {
        guard isCloudSyncEnabled else { return false }
        do {
            try await cloudRepository.removeFriend(userID: friend.id)
            friends.removeAll { $0.id == friend.id }
            friendOperationMessage = "\(friend.name)さんとのフレンド関係を解除しました。"
            // Feed visibility depends on the friendship RLS rule, so reload it immediately.
            await refreshFeed()
            return true
        } catch {
            friendOperationMessage = "フレンドを解除できませんでした。通信を確認してもう一度お試しください。"
            return false
        }
    }

    func deleteCloudAccount() async -> Bool {
        guard !environment.isDemo else {
            cloudErrorMessage = "デモ版ではアカウントを削除できません。"
            return false
        }
        guard hasAuthenticatedCloudSession else { return false }
        do {
            try await cloudRepository.deleteMyAccount()
            for session in sessions {
                if let fileName = session.recordingFileName {
                    try? FileManager.default.removeItem(at: recordingURL(forFileName: fileName))
                }
            }
            for record in fetchSessionRecords() {
                modelContext.delete(record)
            }
            saveContext()
            sessions = []
            activeSession = nil
            cloudProfile = nil
            hasAuthenticatedCloudSession = false
            friends = []
            friendRequests = []
            feedSessions = []
            inAppNotifications = []
            remoteMediaURLs = [:]
            remoteMediaURLExpiresAt = [:]
            requiresCloudProfileSetup = false
            try? await cloudRepository.signOut()
            return true
        } catch {
            cloudErrorMessage = "アカウントを削除できませんでした。通信を確認してもう一度お試しください。"
            return false
        }
    }

    func beginCallMonitoring() async {
        guard isCloudSyncEnabled, let userID = await cloudRepository.currentUserID() else { return }
        await updatePresence(isForeground: true, userID: userID)

        callRefreshTask?.cancel()
        callRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshCallState()
                guard let self, !Task.isCancelled else { return }
                let interval = self.incomingCall == nil && self.activeCall == nil
                    ? Self.idleCallPollingInterval
                    : Self.activeCallPollingInterval
                try? await Task.sleep(for: interval)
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

    func setStudyStatus(_ status: FriendStudyStatus) async {
        studyStatus = status
        UserDefaults.standard.set(status.rawValue, forKey: "friendStudyStatus")
        guard let userID = await cloudRepository.currentUserID() else { return }
        await updatePresence(isForeground: true, userID: userID)
    }

    var isCallStatusLocked: Bool {
        activeCall?.status == "accepted"
    }

    /// A connected call always makes the participant visible as studying.
    /// Keep their prior preference so it can be restored after the call ends.
    func beginCallStudyStatus() async {
        guard UserDefaults.standard.string(forKey: Self.statusBeforeCallKey) == nil else { return }
        UserDefaults.standard.set(studyStatus.rawValue, forKey: Self.statusBeforeCallKey)
        await setStudyStatus(.studying)
    }

    private func restoreStudyStatusAfterCall() async {
        defer { UserDefaults.standard.removeObject(forKey: Self.statusBeforeCallKey) }
        guard let rawValue = UserDefaults.standard.string(forKey: Self.statusBeforeCallKey),
              let previousStatus = FriendStudyStatus(rawValue: rawValue) else { return }
        await setStudyStatus(previousStatus)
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
            await beginCallStudyStatus()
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
        if !["declined", "cancelled", "ended", "failed"].contains(activeCall.status) {
            let status = activeCall.status == "ringing" ? "cancelled" : "ended"
            do {
                self.activeCall = try await cloudRepository.updateCallInviteStatus(callID: activeCall.id, status: status)
            } catch {
                callErrorMessage = Self.callErrorMessage(for: error)
                return
            }
        }
        self.activeCall = nil
        callHeartbeatTask?.cancel()
        callHeartbeatTask = nil
        await restoreStudyStatusAfterCall()
    }
    func markActiveCallFailed(reason: String) async {
        guard let activeCall, activeCall.status == "accepted" else { return }
        do {
            self.activeCall = try await cloudRepository.updateCallInviteStatus(
                callID: activeCall.id,
                status: "failed",
                failureReason: reason
            )
        } catch {
            callErrorMessage = Self.callErrorMessage(for: error)

        }
    }
    func callCompletionMessage(for invite: CloudCallInvite) -> String? {
        switch invite.status {
        case "failed":
            return "通信が切断されたため、勉強通話を終了しました。"
        case "ended":
            guard invite.endedByUserId != cloudProfile?.id else {
                return "勉強通話を終了しました。"
            }
            let name = friends.first { $0.id == invite.endedByUserId }?.name ?? "フレンド"
            return "\(name)さんが勉強通話を終了しました。"
        default:
            return nil
        }
    }

    private func refreshCallState() async {
        guard isCloudSyncEnabled else { return }
        isRefreshingCalls = true
        defer { isRefreshingCalls = false }
        do {
            let incoming = try await cloudRepository.fetchIncomingCallInvites()
            if let incomingCall,
               let updated = try await cloudRepository.fetchCallInvite(id: incomingCall.id) {
                // A caller may cancel before the recipient answers. Clear the
                // presentation binding immediately so the response sheet cannot
                // remain stuck on the recipient's screen.
                self.incomingCall = updated.status == "ringing" ? updated : nil
            } else if incomingCall == nil {
                self.incomingCall = incoming.first
                if self.incomingCall != nil {
                    await refreshInAppNotifications()
                }
            }

            if let activeCall,
               let updated = try await cloudRepository.fetchCallInvite(id: activeCall.id) {
                self.activeCall = updated
                if updated.status == "accepted" {
                    beginCallHeartbeat()
                }
                if ["declined", "cancelled", "ended", "failed"].contains(updated.status) {
                    // Keep the call screen alive long enough to save this participant's own timelapse.
                    // `StudyCallScreen` observes the terminal status and opens its save sheet.
                    if ["ended", "failed"].contains(updated.status), activeSession?.mode == .withFriends {
                        self.activeCall = updated
                        return
                    }
                    self.activeCall = nil
                    callHeartbeatTask?.cancel()
                    callHeartbeatTask = nil
                    await restoreStudyStatusAfterCall()
                    if let message = callCompletionMessage(for: updated) {
                        callErrorMessage = message
                    }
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
            try await cloudRepository.upsertPresence(
                userID: userID,
                isForeground: isForeground,
                studyStatus: studyStatus
            )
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

    var todayStudyTime: TimeInterval {
        let calendar = Calendar.studyCalendar
        let startOfToday = calendar.startOfDay(for: Date())
        var total = totalStudyTime(on: startOfToday)

        if let activeSession {
            let activeEnd = activeSession.pausedAt ?? Date()
            let activeStart = max(activeSession.startedAt, startOfToday)
            total += max(0, activeEnd.timeIntervalSince(activeStart))
        }

        return total
    }

    var todayStudyHoursText: String {
        let hours = Int(todayStudyTime) / 3600
        let minutes = (Int(todayStudyTime) % 3600) / 60
        return "\(hours)時間\(minutes)分"
    }
    var streakSnapshot: StreakSnapshot {
        let calendar = Calendar.studyCalendar
        let studiedDays = uniqueStudiedDays()
        let today = calendar.startOfDay(for: Date())
        let studiedToday = studiedDays.contains(today)
        let studiedYesterday = studiedDays.contains(calendar.date(byAdding: .day, value: -1, to: today) ?? today)
        let isAtRiskToday = !studiedToday && studiedYesterday

        let current = currentStreak(using: studiedDays)
        let best = bestStreak(using: studiedDays)
        return StreakSnapshot(
            currentDays: current,
            bestDays: best,
            isAtRiskToday: isAtRiskToday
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
        if let localURL = localRecordingURL(for: session) {
            return localURL
        }
        return remoteMediaURLs[session.id]
    }

    func refreshPlayableURL(for session: StudySession) async -> URL? {
        if let localURL = localRecordingURL(for: session) {
            return localURL
        }
        guard let path = session.remoteVideoPath else { return nil }
        if !needsRemoteMediaURLRefresh(for: session.id),
           let cachedURL = remoteMediaURLs[session.id] {
            return cachedURL
        }

        do {
            let playableURL = try await cloudRepository.playableURL(for: path)
            cacheRemoteMediaURL(playableURL, for: session.id)
            return playableURL
        } catch {
            // Keep a still-valid cached URL usable if a refresh briefly fails.
            guard let cachedURL = remoteMediaURLs[session.id],
                  let expiry = remoteMediaURLExpiresAt[session.id],
                  expiry.timeIntervalSinceNow > 0 else {
                return nil
            }
            return cachedURL
        }
    }

    private func needsRemoteMediaURLRefresh(for sessionID: UUID) -> Bool {
        guard remoteMediaURLs[sessionID] != nil else { return true }
        guard let expiry = remoteMediaURLExpiresAt[sessionID] else { return false }
        return expiry.timeIntervalSinceNow <= 60
    }

    private func cacheRemoteMediaURL(_ url: URL?, for sessionID: UUID) {
        guard let url else { return }
        remoteMediaURLs[sessionID] = url
        remoteMediaURLExpiresAt[sessionID] = StudyMediaURLExpiration.date(from: url)
    }

    func recordingURL(forFileName fileName: String) -> URL {
        recordingDirectory().appendingPathComponent(fileName)
    }

    func deleteSession(_ session: StudySession) async -> Bool {
        if isCloudSyncEnabled {
            do {
                try await cloudRepository.deleteSession(id: session.id)
            } catch {
                cloudErrorMessage = "ログを削除できませんでした。通信を確認してもう一度お試しください。"
                return false
            }
        }

        if let fileName = session.recordingFileName {
            try? FileManager.default.removeItem(at: recordingURL(forFileName: fileName))
        }
        remoteMediaURLs[session.id] = nil
        remoteMediaURLExpiresAt[session.id] = nil
        sessions.removeAll { $0.id == session.id }
        if let record = fetchSessionRecords().first(where: { $0.id == session.id }) {
            modelContext.delete(record)
            saveContext()
        }
        return true
    }

    func deleteRecording(from session: StudySession) async -> Bool {
        if isCloudSyncEnabled, session.remoteVideoPath != nil {
            do {
                try await cloudRepository.deleteVideoMedia(
                    sessionID: session.id,
                    videoPath: session.remoteVideoPath,
                    thumbnailPath: session.remoteThumbnailPath
                )
            } catch {
                cloudErrorMessage = "動画を削除できませんでした。通信を確認してもう一度お試しください。"
                return false
            }
        }

        if let fileName = session.recordingFileName {
            try? FileManager.default.removeItem(at: recordingURL(forFileName: fileName))
        }

        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return true }
        sessions[index].recordingFileName = nil
        sessions[index].remoteVideoPath = nil
        remoteMediaURLs[session.id] = nil
        remoteMediaURLExpiresAt[session.id] = nil

        if let record = fetchSessionRecords().first(where: { $0.id == session.id }) {
            record.recordingFileName = nil
            record.remoteVideoPath = nil
            saveContext()
        }
        return true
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

    var availableSubjects: [String] {
        let visibleStarters = Self.starterSubjects.filter { !hiddenStarterSubjects.contains($0) }
        let sortedCustomSubjects = customSubjects
            .filter { !Self.starterSubjects.contains($0) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return visibleStarters + sortedCustomSubjects
    }

    var weeklySubjectSlices: [WeeklySubjectSlice] {
        let calendar = Calendar.current
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: Date()) else { return [] }
        let weekSessions = sessions.filter { interval.contains($0.startedAt) }
        let grouped = Dictionary(grouping: weekSessions, by: \.subject)
        let totals = grouped.map { subject, items in
            (subject: subject, time: items.reduce(0) { $0 + $1.duration })
        }.sorted { $0.time > $1.time }
        let total = totals.reduce(0) { $0 + $1.time }
        guard total > 0 else { return [] }

        let major = totals.filter { $0.time / total >= 0.08 }
        let otherTime = totals.filter { $0.time / total < 0.08 }.reduce(0) { $0 + $1.time }
        var result = major.map { WeeklySubjectSlice(subject: $0.subject, totalTime: $0.time) }
        if otherTime > 0 {
            result.append(WeeklySubjectSlice(subject: "その他", totalTime: otherTime))
        }
        return result
    }

    func addCustomSubject(_ value: String, color: String = SubjectColor.blue.rawValue) async {
        let subject = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subject.isEmpty, !availableSubjects.contains(subject) else { return }
        customSubjects.append(subject)
        customSubjects.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        subjectColors[subject] = SubjectColor(rawValue: color)?.rawValue ?? SubjectColor.blue.rawValue
        saveCustomSubjects()
        saveSubjectColors()

        guard isCloudSyncEnabled else { return }
        do {
            try await cloudRepository.createSubject(subject)
        } catch {
            cloudErrorMessage = "追加した科目を同期できませんでした。"
        }
    }

    func subjectColor(for subject: String) -> Color {
        if let saved = subjectColors[subject], let color = SubjectColor(rawValue: saved) {
            return color.color
        }
        switch subject {
        case "国語": return SubjectColor.rose.color
        case "数学": return SubjectColor.blue.color
        case "英語": return SubjectColor.purple.color
        default: break
        }
        let palette = SubjectColor.allCases
        let index = abs(subject.unicodeScalars.reduce(0) { $0 + Int($1.value) }) % palette.count
        return palette[index].color
    }

    func updateSubject(_ original: String, name: String, color: String) {
        let updatedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !updatedName.isEmpty else { return }
        let normalizedColor = SubjectColor(rawValue: color)?.rawValue ?? SubjectColor.blue.rawValue

        subjectColors[updatedName] = normalizedColor
        if original != updatedName {
            let isStarterSubject = Self.starterSubjects.contains(original)
            subjectColors.removeValue(forKey: original)
            if isStarterSubject {
                hiddenStarterSubjects.insert(original)
            } else {
                customSubjects.removeAll { $0 == original }
            }
            if !Self.starterSubjects.contains(updatedName), !customSubjects.contains(updatedName) {
                customSubjects.append(updatedName)
            }
            for index in sessions.indices where sessions[index].subject == original {
                sessions[index].subject = updatedName
            }
            for record in fetchSessionRecords() where record.subject == original {
                record.subject = updatedName
            }
        }
        customSubjects.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        saveHiddenStarterSubjects()
        saveCustomSubjects()
        saveSubjectColors()
        saveContext()

        guard isCloudSyncEnabled, original != updatedName else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.cloudRepository.createSubject(updatedName)
                if !Self.starterSubjects.contains(original) {
                    try await self.cloudRepository.deleteSubject(original)
                }
                try await self.cloudRepository.renameMySessions(from: original, to: updatedName)
                await self.refreshFeed()
            } catch {
                self.cloudErrorMessage = "科目の変更を同期できませんでした。"
            }
        }
    }

    func refreshSubjects() async {
        guard isCloudSyncEnabled else { return }
        do {
            let remoteSubjects = try await cloudRepository.fetchSubjects()
            customSubjects = Array(Set(customSubjects + remoteSubjects.filter {
                !Self.starterSubjects.contains($0) && !hiddenStarterSubjects.contains($0)
            })).sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }
            saveCustomSubjects()
        } catch {
            // Keep locally-created subjects available if the network is temporarily unavailable.
        }
    }

    func configureDailyStudyReminder() async -> Bool {
        let allowed = await StudyReminderScheduler.requestPermissionAndSchedule(
            streak: streakSnapshot,
            hasStudiedToday: !sessions(on: Date()).isEmpty
        )
        return allowed
    }

    func setDailyStudyReminder(enabled: Bool) async -> Bool {
        guard enabled else {
            await StudyReminderScheduler.clearScheduledReminders()
            return true
        }
        return await configureDailyStudyReminder()
    }

    @discardableResult
    func startSession(
        subject: String,
        memo: String,
        mode: StudyMode,
        friendName: String,
        focusAnalysisEnabled: Bool = false
    ) -> Bool {
        guard activeSession == nil else { return false }

        let newActiveSession = ActiveStudySession(
            id: UUID(),
            subject: subject,
            memo: memo,
            startedAt: Date(),
            mode: mode,
            friendName: friendName,
            recordingFileName: nil,
            focusAnalysisEnabled: focusAnalysisEnabled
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

    func pauseActiveSession() {
        guard var activeSession, activeSession.pausedAt == nil else { return }
        activeSession.pausedAt = Date()
        self.activeSession = activeSession

        if let activeRecord = fetchActiveRecord() {
            activeRecord.pausedAt = activeSession.pausedAt
            saveContext()
        }
    }

    func resumeActiveSession() {
        guard var activeSession, let pausedAt = activeSession.pausedAt else { return }
        // Background time must not count toward the student's study time.
        activeSession.startedAt = activeSession.startedAt.addingTimeInterval(Date().timeIntervalSince(pausedAt))
        activeSession.pausedAt = nil
        self.activeSession = activeSession

        if let activeRecord = fetchActiveRecord() {
            activeRecord.startedAt = activeSession.startedAt
            activeRecord.pausedAt = nil
            saveContext()
        }

        if isCloudSyncEnabled {
            Task {
                await syncActiveSession(activeSession)
            }
        }
    }

    func endActiveSession(
        updatedMemo: String? = nil,
        updatedSubject: String? = nil,
        visibility: StudyLogVisibility = .privateOnly
    ) {
        guard var activeSession else { return }
        if let updatedMemo {
            activeSession.memo = updatedMemo
        }
        if let updatedSubject {
            activeSession.subject = updatedSubject
        }

        let finishedSession = StudySession(
            id: activeSession.id,
            subject: activeSession.subject.isEmpty ? "未分類" : activeSession.subject,
            memo: activeSession.memo,
            startedAt: activeSession.startedAt,
            endedAt: Date(),
            mode: activeSession.mode,
            friendName: activeSession.friendName,
            recordingFileName: activeSession.recordingFileName,
            syncState: isCloudSyncEnabled ? .pending : .local,
            visibility: visibility
        )

        modelContext.insert(StudySessionRecord(session: finishedSession))
        deleteExistingActiveRecords()
        saveContext()

        sessions.insert(finishedSession, at: 0)
        sessions.sort { $0.startedAt > $1.startedAt }
        self.activeSession = nil

        if isCloudSyncEnabled {
            Task {
                await refreshFeed()
                await syncFinishedSession(finishedSession)
                await refreshFeed()
            }
        }
    }

    private func load() {
        sessions = fetchSessionRecords().map(\.studySession)
        activeSession = fetchActiveRecord()?.activeStudySession
    }

    func resetDemoData() {
        guard environment.isDemo else { return }

        for record in fetchSessionRecords() {
            modelContext.delete(record)
        }
        deleteExistingActiveRecords()
        saveContext()
        try? FileManager.default.removeItem(at: recordingDirectory())
        DemoDataSeeder.clearSeedMarker()
        sessions = []
        activeSession = nil
        seedDemoDataIfNeeded()
    }

    private func seedDemoDataIfNeeded() {
        guard environment.isDemo else { return }

        if DemoDataSeeder.needsSeed(existingSessionCount: sessions.count) {
            for record in fetchSessionRecords() where DemoDataSeeder.isSeedSessionID(record.id) {
                modelContext.delete(record)
            }
            for session in DemoDataSeeder.sessions() {
                modelContext.insert(StudySessionRecord(session: session))
            }
            saveContext()
            DemoDataSeeder.markSeeded()
        }

        removeUnclassifiedDemoLogs()
        DemoDataSeeder.installBundledMedia(in: recordingDirectory())
        if DemoDataSeeder.restoreMissingRecordingReferences(
            in: fetchSessionRecords(),
            recordingDirectory: recordingDirectory()
        ) {
            saveContext()
        }
        load()

        let demo = DemoDataSeeder.makePresentationData(from: sessions)
        cloudProfile = demo.profile
        friends = demo.friends
        feedSessions = demo.feed
        inAppNotifications = demo.notifications
        hasAuthenticatedCloudSession = true
        requiresCloudProfileSetup = false
        studyStatus = .studying
        profileThemeColor = ProfileThemeColor.rose.rawValue
        StudyTheme.activeThemeColor = profileThemeColor
    }

    private func removeUnclassifiedDemoLogs() {
        let unclassifiedRecords = fetchSessionRecords().filter { record in
            let subject = record.subject.trimmingCharacters(in: .whitespacesAndNewlines)
            return subject.isEmpty || subject == "未分類"
        }
        guard !unclassifiedRecords.isEmpty else { return }

        for record in unclassifiedRecords {
            modelContext.delete(record)
        }
        saveContext()
    }

    private static let customSubjectsKey = "studyCustomSubjects"
    private static let calendarStartDateKey = "studyLapseCalendarStartDate"
    private static let starterSubjects = ["国語", "数学", "英語"]
    private static let hiddenStarterSubjectsKey = "studyHiddenStarterSubjects"
    private static let subjectColorsKey = "studySubjectColors"

    private func loadCustomSubjects() {
        customSubjects = (UserDefaults.standard.stringArray(forKey: Self.customSubjectsKey) ?? []).filter {
            !Self.starterSubjects.contains($0) && !hiddenStarterSubjects.contains($0)
        }
    }

    var calendarStartDate: Date {
        let initialLaunchDate = UserDefaults.standard.object(forKey: Self.calendarStartDateKey) as? Date ?? Date()
        let firstRecordedDate = sessions.map(\.startedAt).min() ?? initialLaunchDate
        return min(initialLaunchDate, firstRecordedDate)
    }

    private func loadHiddenStarterSubjects() {
        hiddenStarterSubjects = Set(UserDefaults.standard.stringArray(forKey: Self.hiddenStarterSubjectsKey) ?? [])
    }

    private static func themeKey(for userID: UUID) -> String {
        "profileThemeColor.\(userID.uuidString.lowercased())"
    }

    private func loadProfileTheme(for userID: UUID) {
        let theme = ProfileThemeColor.normalized(UserDefaults.standard.string(forKey: Self.themeKey(for: userID)))
        profileThemeColor = theme
        StudyTheme.activeThemeColor = theme
    }

    private func saveCustomSubjects() {
        UserDefaults.standard.set(customSubjects, forKey: Self.customSubjectsKey)
    }

    private func saveHiddenStarterSubjects() {
        UserDefaults.standard.set(Array(hiddenStarterSubjects), forKey: Self.hiddenStarterSubjectsKey)
    }

    private func loadSubjectColors() {
        subjectColors = UserDefaults.standard.dictionary(forKey: Self.subjectColorsKey) as? [String: String] ?? [:]
    }

    private func saveSubjectColors() {
        UserDefaults.standard.set(subjectColors, forKey: Self.subjectColorsKey)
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
        guard !isCloudSyncEnabled, !environment.isDemo else { return }
        // Friends only exist after they are retrieved from the signed-in account.
        friends = []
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
            // An online-status update is non-essential; keep studying available if it fails.
            cloudErrorMessage = "勉強中の共有を更新できませんでした。通信を確認して、しばらくしてからもう一度お試しください。"
        }
    }

    private func syncFinishedSession(_ session: StudySession) async {
        guard syncingSessionIDs.insert(session.id).inserted else { return }
        defer { syncingSessionIDs.remove(session.id) }

        for attempt in 0..<3 {
            setSyncState(.uploading, for: session.id)
            do {
                try await uploadFinishedSession(session)
                cloudErrorMessage = nil
                return
            } catch {
                guard attempt < 2 else {
                    markSessionSyncFailed(id: session.id, message: error.localizedDescription)
                    cloudErrorMessage = "動画をクラウドへ同期できませんでした。端末には保存されているため、通信を確認してから再試行してください。"
                    return
                }

                let delay: Duration = attempt == 0 ? .seconds(2) : .seconds(5)
                do {
                    try await Task.sleep(for: delay)
                } catch {
                    return
                }
            }
        }
    }

    func retrySync(for session: StudySession) async {
        guard session.syncState == .failed else { return }
        await syncFinishedSession(session)
        await refreshFeed()
    }

    private func uploadFinishedSession(_ session: StudySession) async throws {
        guard session.visibility == .friends else {
            if let userID = await cloudRepository.currentUserID() {
                try? await cloudRepository.deleteActiveSession(userID: userID)
            }
            setSyncState(.synced, for: session.id)
            return
        }

        let remoteSession = try await cloudRepository.complete(session)
        if let userID = await cloudRepository.currentUserID() {
            try? await cloudRepository.deleteActiveSession(userID: userID)
        }

        var updatedSession = remoteSession.studySession
        // Cloud rows don't store the local filename. Keep it so playback never disappears
        // while a signed URL is being refreshed.
        updatedSession.recordingFileName = session.recordingFileName
        if let localURL = localRecordingURL(for: session) {
            let remotePath = try await cloudRepository.uploadVideo(
                localURL: localURL,
                userID: remoteSession.userId,
                sessionID: session.id
            )
            do {
                try await cloudRepository.markMediaUploaded(
                    sessionID: session.id,
                    videoPath: remotePath
                )
            } catch {
                try? await cloudRepository.deleteUploadedVideo(path: remotePath)
                throw error
            }
            updatedSession.remoteVideoPath = remotePath
            updatedSession.syncState = .synced
            cacheRemoteMediaURL(
                try await cloudRepository.playableURL(for: remotePath),
                for: session.id
            )
        } else {
            updatedSession.syncState = .synced
        }

        replaceLocalSession(with: updatedSession)
    }

    private func refreshCloudData() async {
        do {
            let remoteSessions = try await cloudRepository.fetchMySessions().map(\.studySession)
            let localSessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
            var merged = Dictionary(uniqueKeysWithValues: remoteSessions.map { ($0.id, $0) })
            for localSession in localSessions.values {
                guard var remoteSession = merged[localSession.id] else {
                    merged[localSession.id] = localSession
                    continue
                }

                // Cloud records intentionally omit the local filename. Always retain the on-device
                // file as a fallback while a signed cloud URL is loading or offline.
                remoteSession.recordingFileName = localSession.recordingFileName
                if remoteSession.remoteVideoPath == nil {
                    remoteSession.remoteVideoPath = localSession.remoteVideoPath
                    remoteSession.remoteThumbnailPath = localSession.remoteThumbnailPath
                }
                remoteSession.syncState = remoteSession.remoteVideoPath == nil ? localSession.syncState : .synced
                merged[localSession.id] = remoteSession
            }
            sessions = merged.values.sorted { $0.startedAt > $1.startedAt }

            for session in remoteSessions {
                guard let path = session.remoteVideoPath,
                      needsRemoteMediaURLRefresh(for: session.id) else { continue }
                cacheRemoteMediaURL(
                    try? await cloudRepository.playableURL(for: path),
                    for: session.id
                )
            }
        } catch {
            cloudErrorMessage = error.localizedDescription
        }
    }

    private func setSyncState(_ state: StudySyncState, for id: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].syncState = state
        if let record = fetchSessionRecords().first(where: { $0.id == id }) {
            record.syncStateRawValue = state.rawValue
            saveContext()
        }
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
            record.visibilityRawValue = session.visibility.rawValue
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

    private func currentStreak(using studiedDays: [Date]) -> Int {
        let calendar = Calendar.studyCalendar
        let studiedSet = Set(studiedDays)
        let today = calendar.startOfDay(for: Date())

        let startDay: Date
        if studiedSet.contains(today) {
            startDay = today
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
                  studiedSet.contains(yesterday) {
            startDay = yesterday
        } else {
            return 0
        }

        var currentDay = startDay
        var streak = 0

        while studiedSet.contains(currentDay) {
            streak += 1

            guard let previousDay = calendar.date(byAdding: .day, value: -1, to: currentDay) else {
                break
            }
            currentDay = previousDay
        }

        return streak
    }
}

private enum DemoDataSeeder {
    private static let seedVersion = 3
    private static let seedMarkerKey = "StudyLapseDemo.seedVersion"

    struct PresentationData {
        let profile: CloudProfile
        let friends: [FriendProfile]
        let feed: [FeedStudySession]
        let notifications: [CloudInAppNotification]
    }

    static func needsSeed(existingSessionCount: Int) -> Bool {
        UserDefaults.standard.integer(forKey: seedMarkerKey) != seedVersion || existingSessionCount == 0
    }

    static func markSeeded() {
        UserDefaults.standard.set(seedVersion, forKey: seedMarkerKey)
    }

    static func clearSeedMarker() {
        UserDefaults.standard.removeObject(forKey: seedMarkerKey)
    }

    static func sessions(now: Date = .now) -> [StudySession] {
        let calendar = Calendar.studyCalendar
        let subjectData = [
            ("英語", "長文問題を解いた", 80),
            ("数学", "数列を復習", 65),
            ("国語", "古文単語を確認", 45)
        ]
        let offsets = Array(0..<30)

        var seededSessions: [StudySession] = offsets.enumerated().compactMap { index, offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now),
                  let start = calendar.date(bySettingHour: 18 + (index % 2), minute: 10, second: 0, of: day) else {
                return nil
            }
            let item = subjectData[index % subjectData.count]
            return StudySession(
                id: uuid("D1000000-0000-4000-8000-\(String(format: "%012d", index + 1))"),
                subject: item.0,
                memo: item.1,
                startedAt: start,
                endedAt: start.addingTimeInterval(TimeInterval(item.2 * 60)),
                mode: index.isMultiple(of: 4) ? .withFriends : .solo,
                friendName: index.isMultiple(of: 4) ? "あおい" : "",
                recordingFileName: recordingFileName(for: index),
                syncState: .local,
                visibility: .friends
            )
        }

        // One day is intentionally packed with three subjects so the calendar's day detail
        // demonstrates multiple logs, subject summaries, and multiple playable videos.
        if let today = calendar.date(bySettingHour: 14, minute: 0, second: 0, of: now) {
            seededSessions.append(
                StudySession(
                    id: uuid("D1000000-0000-4000-8000-000000000031"),
                    subject: "数学",
                    memo: "図形と方程式を復習",
                    startedAt: today,
                    endedAt: today.addingTimeInterval(55 * 60),
                    mode: .solo,
                    friendName: "",
                    recordingFileName: recordingFileName(for: 30),
                    syncState: .local,
                    visibility: .friends
                )
            )
        }
        if let today = calendar.date(bySettingHour: 20, minute: 15, second: 0, of: now) {
            seededSessions.append(
                StudySession(
                    id: uuid("D1000000-0000-4000-8000-000000000032"),
                    subject: "国語",
                    memo: "現代文を演習",
                    startedAt: today,
                    endedAt: today.addingTimeInterval(50 * 60),
                    mode: .withFriends,
                    friendName: "あおい",
                    recordingFileName: recordingFileName(for: 31),
                    syncState: .local,
                    visibility: .friends
                )
            )
        }

        return seededSessions.sorted { $0.startedAt > $1.startedAt }
    }

    static func isSeedSessionID(_ id: UUID) -> Bool {
        id.uuidString.lowercased().hasPrefix("d1000000-0000-4000-8000-")
    }

    static func installBundledMedia(in destinationDirectory: URL) {
        for index in 0..<32 {
            let resourceName = mediaResourceName(for: index)
            let destinationURL = destinationDirectory.appendingPathComponent(recordingFileName(for: index))
            guard !FileManager.default.fileExists(atPath: destinationURL.path),
                  let sourceURL = Bundle.main.url(forResource: resourceName, withExtension: "mp4", subdirectory: "DemoMedia") else {
                continue
            }
            try? FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        }
    }

    /// Every classified Demo log should remain playable, even if its original local file was removed.
    static func restoreMissingRecordingReferences(
        in records: [StudySessionRecord],
        recordingDirectory: URL
    ) -> Bool {
        var didRestore = false

        for record in records {
            let fileExists = record.recordingFileName.map {
                FileManager.default.fileExists(
                    atPath: recordingDirectory.appendingPathComponent($0).path
                )
            } ?? false
            guard !fileExists else { continue }

            let index = sessionIndex(for: record.id) ?? fallbackMediaIndex(for: record.id)
            record.recordingFileName = recordingFileName(for: index)
            didRestore = true
        }

        return didRestore
    }

    private static func recordingFileName(for index: Int) -> String {
        String(format: "demo-session-%02d.mp4", index + 1)
    }

    private static func mediaResourceName(for index: Int) -> String {
        String(format: "demo-%02d", (index % 22) + 1)
    }

    private static func sessionIndex(for id: UUID) -> Int? {
        guard let suffix = id.uuidString.split(separator: "-").last,
              let sessionNumber = Int(suffix),
              (1...32).contains(sessionNumber) else {
            return nil
        }
        return sessionNumber - 1
    }

    private static func fallbackMediaIndex(for id: UUID) -> Int {
        let checksum = id.uuidString.unicodeScalars.reduce(0) { partialResult, scalar in
            partialResult + Int(scalar.value)
        }
        return checksum % 32
    }

    static func makePresentationData(from sessions: [StudySession], now: Date = .now) -> PresentationData {
        let profile = CloudProfile(
            id: uuid("D2000000-0000-4000-8000-000000000001"),
            displayName: "みゆ",
            grade: "高校3年生",
            friendCode: "DEMO2026",
            avatarEmoji: "✍️",
            avatarColor: ProfileAvatarColor.rose.rawValue
        )
        let friends = [
            FriendProfile(id: uuid("D2000000-0000-4000-8000-000000000011"), name: "あおい", grade: "高校3年生", accent: .pink, streakDays: 18, isStudying: true, currentSubject: "英語", studyStartedAt: now.addingTimeInterval(-1_500), statusMessage: "長文読解に挑戦中", avatarEmoji: "📚", avatarColor: ProfileAvatarColor.lavender.rawValue, isOnline: true, studyStatus: .studying, todayStudyTime: 5_400),
            FriendProfile(id: uuid("D2000000-0000-4000-8000-000000000012"), name: "はると", grade: "高校2年生", accent: .orange, streakDays: 9, isStudying: false, currentSubject: nil, studyStartedAt: nil, statusMessage: "一緒に勉強できます", avatarEmoji: "✏️", avatarColor: ProfileAvatarColor.sun.rawValue, isOnline: true, studyStatus: .available, todayStudyTime: 3_600),
            FriendProfile(id: uuid("D2000000-0000-4000-8000-000000000013"), name: "みさき", grade: "高校3年生", accent: .mint, streakDays: 22, isStudying: false, currentSubject: nil, studyStartedAt: nil, statusMessage: "少し休憩中", avatarEmoji: "🧪", avatarColor: ProfileAvatarColor.mint.rawValue, isOnline: true, studyStatus: .resting, todayStudyTime: 2_700),
            FriendProfile(id: uuid("D2000000-0000-4000-8000-000000000014"), name: "りん", grade: "高校2年生", accent: .indigo, streakDays: 6, isStudying: false, currentSubject: nil, studyStartedAt: nil, statusMessage: "また明日がんばろう", avatarEmoji: "📝", avatarColor: ProfileAvatarColor.sky.rawValue, isOnline: false, studyStatus: .offline, todayStudyTime: 0)
        ]
        let authors = [(profile.id, profile.displayName, profile.avatarEmoji)] + friends.map { ($0.id, $0.name, $0.avatarEmoji) }
        let feed = sessions
            .filter { !$0.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .filter { $0.subject != "未分類" && $0.recordingFileName != nil }
            .prefix(6)
            .enumerated()
            .map { index, session in
                let author = authors[index % authors.count]
                return FeedStudySession(session: session, authorID: author.0, authorName: author.1, authorEmoji: author.2, likeCount: 2 + index, isLikedByCurrentUser: index == 1)
            }
        let notifications = [
            CloudInAppNotification(id: uuid("D3000000-0000-4000-8000-000000000001"), kind: "streak", body: "12日連続記録中。今日も一歩ずつ進もう！", createdAt: now.addingTimeInterval(-1_800)),
            CloudInAppNotification(id: uuid("D3000000-0000-4000-8000-000000000002"), kind: "friend", body: "あおいさんが英語を勉強中です。", createdAt: now.addingTimeInterval(-4_200)),
            CloudInAppNotification(id: uuid("D3000000-0000-4000-8000-000000000003"), kind: "week", body: "今週の勉強日数が目標まであと1日です。", createdAt: now.addingTimeInterval(-86_400))
        ]
        return PresentationData(
            profile: profile,
            friends: friends,
            feed: feed,
            notifications: notifications
        )
    }

    private static func uuid(_ value: String) -> UUID {
        UUID(uuidString: value)!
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
            syncStateRawValue: session.syncState.rawValue,
            visibilityRawValue: session.visibility.rawValue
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
            syncState: StudySyncState(rawValue: syncStateRawValue ?? StudySyncState.local.rawValue) ?? .local,
            visibility: StudyLogVisibility(rawValue: visibilityRawValue ?? StudyLogVisibility.friends.rawValue) ?? .friends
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
            recordingFileName: activeSession.recordingFileName,
            visibilityRawValue: activeSession.visibility.rawValue,
            pausedAt: activeSession.pausedAt,
            focusAnalysisEnabled: activeSession.focusAnalysisEnabled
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
            recordingFileName: recordingFileName,
            visibility: StudyLogVisibility(rawValue: visibilityRawValue ?? StudyLogVisibility.privateOnly.rawValue) ?? .privateOnly,
            pausedAt: pausedAt,
            focusAnalysisEnabled: focusAnalysisEnabled
        )
    }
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
