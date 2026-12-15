//
//  StudyCloudRepository.swift
//  StudyLapse
//

import Foundation
import Supabase

enum StudyCloudErrorMessage {
    static func message(for error: Error) -> String {
        let restrictedMessage = "Supabaseの利用制限によりクラウド機能を利用できません。端末内の記録は利用できます。管理者がプランまたは利用制限を確認してください。"

        if let httpError = error as? HTTPError, httpError.response.statusCode == 402 {
            return restrictedMessage
        }

        if let authError = error as? AuthError {
            switch authError {
            case let .api(message: message, errorCode: _, underlyingData: _, underlyingResponse: response):
                if response.statusCode == 402 || message.localizedCaseInsensitiveContains("exceed_cached_egress_quota") {
                    return restrictedMessage
                }
            default:
                break
            }
        }

        if let postgrestError = error as? PostgrestError,
           postgrestError.message.localizedCaseInsensitiveContains("exceed_cached_egress_quota") {
            return restrictedMessage
        }

        let description = error.localizedDescription
        if description.localizedCaseInsensitiveContains("exceed_cached_egress_quota") || description.contains("402") {
            return restrictedMessage
        }

        return "クラウドに接続できませんでした。通信を確認してください。端末内の記録は利用できます。"
    }
}

enum StudyMediaURLExpiration {
    static func date(from url: URL) -> Date? {
        guard let expires = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "expires" })?.value,
              let timestamp = TimeInterval(expires) else {
            return nil
        }
        return Date(timeIntervalSince1970: timestamp)
    }
}

nonisolated struct CloudProfile: Codable, Sendable {
    let id: UUID
    let displayName: String
    let grade: String
    let friendCode: String
    let avatarEmoji: String
    let avatarColor: String
}

nonisolated struct CloudStudySubject: Codable, Sendable {
    let id: UUID
    let userId: UUID
    let name: String
    let createdAt: Date
}

nonisolated struct CloudSessionLike: Codable, Sendable {
    let sessionId: UUID
    let userId: UUID
}

nonisolated struct CloudInAppNotification: Identifiable, Codable, Sendable {
    let id: UUID
    let kind: String
    let body: String
    let createdAt: Date
}

private nonisolated struct SessionLikePayload: Codable, Sendable {
    let sessionId: UUID
    let userId: UUID
}

private nonisolated struct StudySubjectPayload: Codable, Sendable {
    let userId: UUID
    let name: String
}

private nonisolated struct SubjectRenamePayload: Codable, Sendable {
    let subject: String
}

nonisolated struct CloudFriendRequest: Identifiable, Codable, Sendable {
    let id: UUID
    let senderUserId: UUID
    let recipientUserId: UUID
    let status: String
    let createdAt: Date
    var sender: CloudProfile?
}

nonisolated struct CloudFriend: Identifiable, Sendable {
    let profile: CloudProfile
    let streakDays: Int
    let activeSession: CloudActiveStudySession?
    let presence: CloudUserPresence?
    let todayStudyTime: TimeInterval

    var id: UUID { profile.id }
}

/// A home-screen friend snapshot returned by one authorized database call.
nonisolated struct CloudHomeFriend: Codable, Sendable {
    let id: UUID
    let displayName: String
    let grade: String
    let friendCode: String
    let avatarEmoji: String
    let avatarColor: String
    let currentDays: Int?
    let activeSubject: String?
    let activeMemo: String?
    let activeStartedAt: Date?
    let isForeground: Bool?
    let lastSeenAt: Date?
    let availabilityStatus: FriendStudyStatus?
    let todayStudySeconds: Double

    var cloudFriend: CloudFriend {
        CloudFriend(
            profile: CloudProfile(id: id, displayName: displayName, grade: grade, friendCode: friendCode, avatarEmoji: avatarEmoji, avatarColor: avatarColor),
            streakDays: currentDays ?? 0,
            activeSession: activeSubject.flatMap { subject in
                guard let activeMemo, let activeStartedAt else { return nil }
                return CloudActiveStudySession(userId: id, subject: subject, memo: activeMemo, startedAt: activeStartedAt)
            },
            presence: isForeground.flatMap { isForeground in
                guard let lastSeenAt, let availabilityStatus else { return nil }
                return CloudUserPresence(userId: id, isForeground: isForeground, lastSeenAt: lastSeenAt, updatedAt: lastSeenAt, availabilityStatus: availabilityStatus)
            },
            todayStudyTime: todayStudySeconds
        )
    }
}

/// A feed row returned by one authorized database call.
nonisolated struct CloudHomeFeedItem: Codable, Sendable {
    let id: UUID
    let userId: UUID
    let subject: String
    let memo: String
    let startedAt: Date
    let endedAt: Date
    let mode: CloudStudyMode
    let friendName: String
    let videoPath: String?
    let thumbnailPath: String?
    let mediaState: StudySyncState
    let authorName: String
    let authorEmoji: String
    let likeCount: Int
    let isLikedByCurrentUser: Bool

    var studySession: CloudStudySession {
        CloudStudySession(id: id, userId: userId, subject: subject, memo: memo, startedAt: startedAt, endedAt: endedAt, mode: mode, friendName: friendName, videoPath: videoPath, thumbnailPath: thumbnailPath, mediaState: mediaState)
    }
}

nonisolated struct CloudActiveStudySession: Codable, Sendable {
    let userId: UUID
    let subject: String
    let memo: String
    let startedAt: Date
}

nonisolated struct CloudStudySession: Codable, Sendable {
    let id: UUID
    let userId: UUID
    let subject: String
    let memo: String
    let startedAt: Date
    let endedAt: Date
    let mode: CloudStudyMode
    let friendName: String
    let videoPath: String?
    let thumbnailPath: String?
    let mediaState: StudySyncState

    var studySession: StudySession {
        StudySession(
            id: id,
            subject: subject,
            memo: memo,
            startedAt: startedAt,
            endedAt: endedAt,
            mode: mode.studyMode,
            friendName: friendName,
            recordingFileName: nil,
            remoteVideoPath: videoPath,
            remoteThumbnailPath: thumbnailPath,
            syncState: mediaState
        )
    }
}

nonisolated enum CloudStudyMode: String, Codable, Sendable {
    case solo
    case withFriends = "with_friends"

    init(_ studyMode: StudyMode) {
        self = studyMode == .solo ? .solo : .withFriends
    }

    var studyMode: StudyMode {
        self == .solo ? .solo : .withFriends
    }
}

nonisolated struct CloudStreakState: Codable, Sendable {
    let currentDays: Int
    let bestDays: Int
}

nonisolated struct CloudCallInvite: Codable, Identifiable, Sendable {
    let id: UUID
    let callerUserId: UUID
    let calleeUserId: UUID
    let status: String
    let createdAt: Date
    let answeredAt: Date?
    let endedAt: Date?
    let endedByUserId: UUID?
    let expiresAt: Date
    let failureReason: String?
}

nonisolated struct CloudTURNIceServer: Codable, Sendable {
    let urls: [String]
    let username: String?
    let credential: String?
}

private nonisolated struct CloudTURNResponse: Codable, Sendable {
    let iceServers: [CloudTURNIceServer]
}

nonisolated struct CloudUserPresence: Codable, Sendable {
    let userId: UUID
    let isForeground: Bool
    let lastSeenAt: Date
    let updatedAt: Date
    let availabilityStatus: FriendStudyStatus

    var isOnline: Bool {
        isForeground && Date().timeIntervalSince(lastSeenAt) <= 90
    }

    var effectiveStudyStatus: FriendStudyStatus {
        isOnline ? availabilityStatus : .offline
    }
}

private nonisolated struct CompleteStudySessionParameters: Codable, Sendable {
    let pId: UUID
    let pSubject: String
    let pMemo: String
    let pStartedAt: Date
    let pEndedAt: Date
    let pMode: CloudStudyMode
    let pFriendName: String
}

private nonisolated struct ActiveStudySessionPayload: Codable, Sendable {
    let userId: UUID
    let id: UUID
    let subject: String
    let memo: String
    let startedAt: Date
    let mode: CloudStudyMode
    let friendName: String
}

private nonisolated struct MediaUpdate: Codable, Sendable {
    let videoPath: String?
    let thumbnailPath: String?
    let mediaState: StudySyncState

    private enum CodingKeys: String, CodingKey {
        case videoPath
        case thumbnailPath
        case mediaState
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(videoPath, forKey: .videoPath)
        try container.encode(thumbnailPath, forKey: .thumbnailPath)
        try container.encode(mediaState, forKey: .mediaState)
    }
}

private nonisolated struct MediaUpdateConfirmation: Codable, Sendable {
    let id: UUID
}

private nonisolated struct SessionMediaPaths: Codable, Sendable {
    let videoPath: String?
    let thumbnailPath: String?
}

private nonisolated struct CreateProfileParameters: Codable, Sendable {
    let pDisplayName: String
    let pGrade: String
}

private nonisolated struct ProfileUpdatePayload: Codable, Sendable {
    let displayName: String
    let grade: String
    let avatarEmoji: String
    let avatarColor: String
}

private nonisolated struct FriendCodeParameters: Codable, Sendable {
    let pFriendCode: String
}

private nonisolated struct HomeFeedParameters: Codable, Sendable { let pLimit: Int }
private nonisolated struct HomeFriendsParameters: Codable, Sendable { let pTimeZone: String }

private nonisolated struct FriendRequestResponseParameters: Codable, Sendable {
    let pRequestId: UUID
    let pAccept: Bool
}

private nonisolated struct RemoveFriendParameters: Codable, Sendable {
    let pFriendUserId: UUID
}

private nonisolated struct CreateCallInviteParameters: Codable, Sendable {
    let pCalleeUserId: UUID
}

private nonisolated struct UpdateCallInviteParameters: Codable, Sendable {
    let pCallId: UUID
    let pStatus: String
    let pFailureReason: String?
}

private nonisolated struct CallHeartbeatParameters: Codable, Sendable {
    let pCallId: UUID
}

private nonisolated struct UserPresencePayload: Codable, Sendable {
    let userId: UUID
    let isForeground: Bool
    let lastSeenAt: Date
    let updatedAt: Date
    let availabilityStatus: FriendStudyStatus
}

@MainActor
final class StudyCloudRepository {
    private let client: SupabaseClient
    private let mediaBucket = "study-media"
    private let mediaWorkerURL = URL(string: "https://studylapse-media.studylapse-media.workers.dev")!
    init() {
        client = SupabaseClientProvider.client
    }

    func currentUserID() async -> UUID? {
        try? await client.auth.session.user.id
    }

    func signInWithApple(idToken: String) async throws -> UUID {
        let session = try await client.auth.signInWithIdToken(
            credentials: OpenIDConnectCredentials(provider: .apple, idToken: idToken)
        )
        return session.user.id
    }

    func signInWithEmail(email: String, password: String) async throws -> UUID {
        let session = try await client.auth.signIn(email: email, password: password)
        return session.user.id
    }

    func signOut() async throws {
        try await client.auth.signOut()
    }

    func profile(for userID: UUID) async throws -> CloudProfile? {
        do {
            return try await client
                .from("profiles")
                .select()
                .eq("id", value: userID.uuidString)
                .single()
                .execute()
                .value
        } catch let error as PostgrestError where error.code == "PGRST116" {
            // `single()` uses PGRST116 when the signed-in user has not created a profile yet.
            return nil
        } catch {
            // Service restrictions, authentication failures, and network errors must not be
            // mistaken for a missing profile.
            throw error
        }
    }

    func createProfile(userID _: UUID, displayName: String, grade: String) async throws -> CloudProfile {
        // The server obtains the authenticated user ID itself, preventing transient RLS failures after Apple sign-in.
        try await client
            .rpc(
                "create_my_profile",
                params: CreateProfileParameters(pDisplayName: displayName, pGrade: grade)
            )
            .single()
            .execute()
            .value
    }

    func updateProfile(
        userID: UUID,
        displayName: String,
        grade: String,
        avatarEmoji: String,
        avatarColor: String
    ) async throws -> CloudProfile {
        try await client
            .from("profiles")
            .update(ProfileUpdatePayload(displayName: displayName, grade: grade, avatarEmoji: avatarEmoji, avatarColor: avatarColor))
            .eq("id", value: userID.uuidString)
            .select()
            .single()
            .execute()
            .value
    }

    func lookupFriend(friendCode: String) async throws -> CloudProfile? {
        let matches: [CloudProfile] = try await client
            .rpc("lookup_friend_by_code", params: FriendCodeParameters(pFriendCode: friendCode))
            .execute()
            .value
        return matches.first
    }

    func requestFriendship(friendCode: String) async throws {
        _ = try await client
            .rpc("request_friendship", params: FriendCodeParameters(pFriendCode: friendCode))
            .execute()
    }

    func respondToFriendRequest(id: UUID, accept: Bool) async throws {
        _ = try await client
            .rpc("respond_to_friend_request", params: FriendRequestResponseParameters(pRequestId: id, pAccept: accept))
            .execute()
    }

    func fetchReceivedFriendRequests() async throws -> [CloudFriendRequest] {
        guard let userID = await currentUserID() else { return [] }
        var requests: [CloudFriendRequest] = try await client
            .from("friend_requests")
            .select()
            .eq("recipient_user_id", value: userID.uuidString)
            .eq("status", value: "pending")
            .order("created_at", ascending: false)
            .execute()
            .value

        for index in requests.indices {
            requests[index].sender = try await profile(for: requests[index].senderUserId)
        }
        return requests
    }

    func fetchFriends() async throws -> [CloudFriend] {
        let snapshots: [CloudHomeFriend] = try await client
            .rpc("fetch_home_friends", params: HomeFriendsParameters(pTimeZone: TimeZone.current.identifier))
            .execute()
            .value
        return snapshots.map(\.cloudFriend)
    }

    func removeFriend(userID: UUID) async throws {
        try await client
            .rpc("remove_friend", params: RemoveFriendParameters(pFriendUserId: userID))
            .execute()
    }

    func deleteMyAccount() async throws {
        try await client.functions.invoke("delete-my-account")
    }

    func createCallInvite(calleeUserID: UUID) async throws -> CloudCallInvite {
        try await client
            .rpc("create_call_invite", params: CreateCallInviteParameters(pCalleeUserId: calleeUserID))
            .single()
            .execute()
            .value
    }

    func updateCallInviteStatus(
        callID: UUID,
        status: String,
        failureReason: String? = nil
    ) async throws -> CloudCallInvite {
        try await client
            .rpc(
                "update_call_invite_status",
                params: UpdateCallInviteParameters(
                    pCallId: callID,
                    pStatus: status,
                    pFailureReason: failureReason
                )
            )
            .single()
            .execute()
            .value
    }

    func heartbeatCall(callID: UUID) async throws {
        _ = try await client
            .rpc("heartbeat_call", params: CallHeartbeatParameters(pCallId: callID))
            .execute()
    }

    func fetchIncomingCallInvites() async throws -> [CloudCallInvite] {
        guard let userID = await currentUserID() else { return [] }
        return try await client
            .from("call_invites")
            .select()
            .eq("callee_user_id", value: userID.uuidString)
            .eq("status", value: "ringing")
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    func fetchCallInvite(id: UUID) async throws -> CloudCallInvite? {
        do {
            return try await client
                .from("call_invites")
                .select()
                .eq("id", value: id.uuidString)
                .single()
                .execute()
                .value
        } catch {
            return nil
        }
    }

    func fetchTURNIceServers() async throws -> [CloudTURNIceServer] {
        let url = mediaWorkerURL.appending(path: "turn-credentials")
        let request = try await mediaWorkerRequest(url: url, method: "GET")
        let (data, response) = try await URLSession.shared.data(for: request)
        try validateMediaResponse(response)
        return try JSONDecoder().decode(CloudTURNResponse.self, from: data).iceServers
    }

    func upsertPresence(
        userID: UUID,
        isForeground: Bool,
        studyStatus: FriendStudyStatus
    ) async throws {
        let now = Date()
        try await client
            .from("user_presence")
            .upsert(
                UserPresencePayload(
                    userId: userID,
                    isForeground: isForeground,
                    lastSeenAt: now,
                    updatedAt: now,
                    availabilityStatus: studyStatus
                ),
                onConflict: "user_id"
            )
            .execute()
    }

    func fetchPresence(for userID: UUID) async throws -> CloudUserPresence? {
        do {
            return try await client
                .from("user_presence")
                .select()
                .eq("user_id", value: userID.uuidString)
                .single()
                .execute()
                .value
        } catch {
            return nil
        }
    }

    private func fetchTotalStudyTime(for userID: UUID) async throws -> TimeInterval {
        let seconds: Double = try await client
            .rpc("friend_total_study_seconds", params: ["p_friend_user_id": userID.uuidString])
            .execute()
            .value
        return seconds
    }

    func fetchMySessions() async throws -> [CloudStudySession] {
        guard let userID = await currentUserID() else { return [] }
        return try await client
            .from("study_sessions")
            .select()
            .eq("user_id", value: userID.uuidString)
            .order("started_at", ascending: false)
            .execute()
            .value
    }

    func fetchHomeFeed(limit: Int = 40) async throws -> [CloudHomeFeedItem] {
        try await client
            .rpc("fetch_home_feed", params: HomeFeedParameters(pLimit: limit))
            .execute()
            .value
    }

    func addLike(sessionID: UUID) async throws {
        guard let userID = await currentUserID() else { return }
        try await client
            .from("study_session_likes")
            .insert(SessionLikePayload(sessionId: sessionID, userId: userID))
            .execute()
    }

    func removeLike(sessionID: UUID) async throws {
        guard let userID = await currentUserID() else { return }
        try await client
            .from("study_session_likes")
            .delete()
            .eq("session_id", value: sessionID.uuidString)
            .eq("user_id", value: userID.uuidString)
            .execute()
    }

    func fetchInAppNotifications() async throws -> [CloudInAppNotification] {
        guard let userID = await currentUserID() else { return [] }
        return try await client
            .from("in_app_notifications")
            .select()
            .eq("recipient_user_id", value: userID.uuidString)
            .order("created_at", ascending: false)
            .limit(50)
            .execute()
            .value
    }

    func recordDailyStreakInAppNotification() async throws {
        _ = try await client
            .rpc("record_daily_streak_in_app_notification")
            .execute()
    }

    func fetchSubjects() async throws -> [String] {
        guard let userID = await currentUserID() else { return [] }
        let subjects: [CloudStudySubject] = try await client
            .from("study_subjects")
            .select()
            .eq("user_id", value: userID.uuidString)
            .order("created_at", ascending: true)
            .execute()
            .value
        return subjects.map(\.name)
    }

    func createSubject(_ name: String) async throws {
        guard let userID = await currentUserID() else { return }
        try await client
            .from("study_subjects")
            .upsert(StudySubjectPayload(userId: userID, name: name), onConflict: "user_id,name")
            .execute()
    }

    func deleteSubject(_ name: String) async throws {
        guard let userID = await currentUserID() else { return }
        try await client
            .from("study_subjects")
            .delete()
            .eq("user_id", value: userID.uuidString)
            .eq("name", value: name)
            .execute()
    }

    func renameMySessions(from original: String, to updated: String) async throws {
        guard let userID = await currentUserID() else { return }
        try await client
            .from("study_sessions")
            .update(SubjectRenamePayload(subject: updated))
            .eq("user_id", value: userID.uuidString)
            .eq("subject", value: original)
            .execute()
    }

    private func fetchStreak(for userID: UUID) async throws -> CloudStreakState? {
        do {
            return try await client
                .from("streak_states")
                .select("current_days,best_days")
                .eq("user_id", value: userID.uuidString)
                .single()
                .execute()
                .value
        } catch {
            return nil
        }
    }

    private func fetchActiveSession(for userID: UUID) async throws -> CloudActiveStudySession? {
        do {
            return try await client
                .from("active_study_sessions")
                .select("user_id,subject,memo,started_at")
                .eq("user_id", value: userID.uuidString)
                .single()
                .execute()
                .value
        } catch {
            return nil
        }
    }

    func createActiveSession(_ session: ActiveStudySession, userID: UUID) async throws {
        try await client
            .from("active_study_sessions")
            .upsert(
                ActiveStudySessionPayload(
                    userId: userID,
                    id: session.id,
                    subject: session.subject,
                    memo: session.memo,
                    startedAt: session.startedAt,
                    mode: CloudStudyMode(session.mode),
                    friendName: session.friendName
                ),
                onConflict: "user_id"
            )
            .execute()
    }

    func deleteActiveSession(userID: UUID) async throws {
        try await client
            .from("active_study_sessions")
            .delete()
            .eq("user_id", value: userID.uuidString)
            .execute()
    }

    func complete(_ session: StudySession) async throws -> CloudStudySession {
        try await client
            .rpc(
                "complete_study_session",
                params: CompleteStudySessionParameters(
                    pId: session.id,
                    pSubject: session.subject,
                    pMemo: session.memo,
                    pStartedAt: session.startedAt,
                    pEndedAt: session.endedAt,
                    pMode: CloudStudyMode(session.mode),
                    pFriendName: session.friendName
                )
            )
            .single()
            .execute()
            .value
    }

    func uploadVideo(
        localURL: URL,
        userID: UUID,
        sessionID: UUID
    ) async throws -> String {
        let objectPath = "\(userID.uuidString.lowercased())/\(sessionID.uuidString.lowercased())/timelapse.mov"
        var components = URLComponents(url: mediaWorkerURL.appending(path: "upload"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "path", value: objectPath)]
        var request = try await mediaWorkerRequest(url: components.url!, method: "PUT")
        request.setValue("video/quicktime", forHTTPHeaderField: "Content-Type")
        let fileSize = try localURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let fileSize, fileSize > 0 else { throw CocoaError(.fileReadUnknown) }
        request.setValue(String(fileSize), forHTTPHeaderField: "Content-Length")
        let (_, response) = try await URLSession.shared.upload(for: request, fromFile: localURL)
        try validateMediaResponse(response)
        return "r2:\(objectPath)"
    }

    func markMediaUploaded(
        sessionID: UUID,
        videoPath: String?,
        thumbnailPath: String? = nil
    ) async throws {
        let userID = try await client.auth.session.user.id
        let _: MediaUpdateConfirmation = try await client
            .from("study_sessions")
            .update(
                MediaUpdate(
                    videoPath: videoPath,
                    thumbnailPath: thumbnailPath,
                    mediaState: .synced
                )
            )
            .eq("id", value: sessionID.uuidString)
            .eq("user_id", value: userID.uuidString)
            .select("id")
            .single()
            .execute()
            .value
    }

    func deleteVideoMedia(
        sessionID: UUID,
        videoPath: String?,
        thumbnailPath: String?
    ) async throws {
        if let videoPath {
            if let objectPath = r2ObjectPath(videoPath) {
                try await deleteR2Object(path: objectPath)
            } else {
                _ = try await client.storage
                    .from(mediaBucket)
                    .remove(paths: [videoPath])
            }
        }

        let userID = try await client.auth.session.user.id
        let _: MediaUpdateConfirmation = try await client
            .from("study_sessions")
            .update(
                MediaUpdate(
                    videoPath: nil,
                    thumbnailPath: thumbnailPath,
                    mediaState: .synced
                )
            )
            .eq("id", value: sessionID.uuidString)
            .eq("user_id", value: userID.uuidString)
            .select("id")
            .single()
            .execute()
            .value
    }

    func playableURL(for remotePath: String) async throws -> URL {
        if let objectPath = r2ObjectPath(remotePath) {
            var components = URLComponents(url: mediaWorkerURL.appending(path: "signed"), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "path", value: objectPath)]
            let request = try await mediaWorkerRequest(url: components.url!, method: "GET")
            let (data, response) = try await URLSession.shared.data(for: request)
            try validateMediaResponse(response)
            return try JSONDecoder().decode(R2SignedMediaResponse.self, from: data).url
        }
        return try await client.storage
            .from(mediaBucket)
            .createSignedURL(path: remotePath, expiresIn: 60 * 30)
    }

    func deleteSession(id: UUID) async throws {
        let media: SessionMediaPaths = try await client
            .from("study_sessions")
            .select("video_path, thumbnail_path")
            .eq("id", value: id.uuidString)
            .single()
            .execute()
            .value

        for path in [media.videoPath, media.thumbnailPath].compactMap({ $0 }) {
            if let objectPath = r2ObjectPath(path) {
                try await deleteR2Object(path: objectPath)
            } else {
                _ = try await client.storage
                    .from(mediaBucket)
                    .remove(paths: [path])
            }
        }

        try await client
            .from("study_sessions")
            .delete()
            .eq("id", value: id.uuidString)
            .execute()
    }

    private func mediaWorkerRequest(url: URL, method: String) async throws -> URLRequest {
        let session = try await client.auth.session
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func deleteR2Object(path: String) async throws {
        var components = URLComponents(url: mediaWorkerURL.appending(path: "delete"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "path", value: path)]
        let request = try await mediaWorkerRequest(url: components.url!, method: "DELETE")
        let (_, response) = try await URLSession.shared.data(for: request)
        try validateMediaResponse(response)
    }

    func deleteUploadedVideo(path: String) async throws {
        guard let objectPath = r2ObjectPath(path) else { return }
        try await deleteR2Object(path: objectPath)
    }

    private func r2ObjectPath(_ value: String) -> String? {
        guard value.hasPrefix("r2:") else { return nil }
        return String(value.dropFirst(3))
    }

    private func validateMediaResponse(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }
}

private struct R2SignedMediaResponse: Decodable {
    let url: URL
}
