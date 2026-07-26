//
//  StudyCloudRepository.swift
//  StudyLapse
//

import Foundation
import Supabase

nonisolated struct CloudProfile: Codable, Sendable {
    let id: UUID
    let displayName: String
    let grade: String
    let friendCode: String
    let avatarEmoji: String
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
    let streak: CloudStreakState?
    let activeSession: CloudActiveStudySession?

    var id: UUID { profile.id }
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
    let availableTickets: Int
    let usedTickets: Int
}

nonisolated struct CloudCallInvite: Codable, Identifiable, Sendable {
    let id: UUID
    let callerUserId: UUID
    let calleeUserId: UUID
    let status: String
    let createdAt: Date
    let answeredAt: Date?
    let endedAt: Date?
    let expiresAt: Date
    let failureReason: String?
}

nonisolated struct CloudUserPresence: Codable, Sendable {
    let userId: UUID
    let isForeground: Bool
    let lastSeenAt: Date
    let updatedAt: Date

    var isOnline: Bool {
        isForeground && Date().timeIntervalSince(lastSeenAt) <= 90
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
}

private nonisolated struct CreateProfileParameters: Codable, Sendable {
    let pDisplayName: String
    let pGrade: String
}

private nonisolated struct ProfileUpdatePayload: Codable, Sendable {
    let displayName: String
    let grade: String
    let avatarEmoji: String
}

private nonisolated struct FriendshipRow: Codable, Sendable {
    let friendUserId: UUID
}

private nonisolated struct FriendCodeParameters: Codable, Sendable {
    let pFriendCode: String
}

private nonisolated struct FriendRequestResponseParameters: Codable, Sendable {
    let pRequestId: UUID
    let pAccept: Bool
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
}

@MainActor
final class StudyCloudRepository {
    private let client: SupabaseClient
    private let mediaBucket = "study-media"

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
        } catch {
            return nil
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
        avatarEmoji: String
    ) async throws -> CloudProfile {
        try await client
            .from("profiles")
            .update(ProfileUpdatePayload(displayName: displayName, grade: grade, avatarEmoji: avatarEmoji))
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
        guard let userID = await currentUserID() else { return [] }
        let relationships: [FriendshipRow] = try await client
            .from("friendships")
            .select("friend_user_id")
            .eq("user_id", value: userID.uuidString)
            .execute()
            .value

        var result: [CloudFriend] = []
        for relationship in relationships {
            guard let profile = try await profile(for: relationship.friendUserId) else { continue }
            let streak = try await fetchStreak(for: relationship.friendUserId)
            let activeSession = try await fetchActiveSession(for: relationship.friendUserId)
            result.append(.init(profile: profile, streak: streak, activeSession: activeSession))
        }
        return result.sorted { $0.profile.displayName.localizedStandardCompare($1.profile.displayName) == .orderedAscending }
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

    func upsertPresence(userID: UUID, isForeground: Bool) async throws {
        let now = Date()
        try await client
            .from("user_presence")
            .upsert(
                UserPresencePayload(
                    userId: userID,
                    isForeground: isForeground,
                    lastSeenAt: now,
                    updatedAt: now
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

    func fetchStreak() async throws -> CloudStreakState? {
        guard let userID = await currentUserID() else { return nil }
        return try await fetchStreak(for: userID)
    }

    private func fetchStreak(for userID: UUID) async throws -> CloudStreakState? {
        do {
            return try await client
                .from("streak_states")
                .select("current_days,best_days,available_tickets,used_tickets")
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
        let path = "\(userID.uuidString)/\(sessionID.uuidString)/timelapse.mov"
        _ = try await client.storage
            .from(mediaBucket)
            .upload(
                path,
                fileURL: localURL,
                options: FileOptions(contentType: "video/quicktime", upsert: true)
            )
        return path
    }

    func markMediaUploaded(
        sessionID: UUID,
        videoPath: String?,
        thumbnailPath: String? = nil
    ) async throws {
        try await client
            .from("study_sessions")
            .update(
                MediaUpdate(
                    videoPath: videoPath,
                    thumbnailPath: thumbnailPath,
                    mediaState: .synced
                )
            )
            .eq("id", value: sessionID.uuidString)
            .execute()
    }

    func playableURL(for remotePath: String) async throws -> URL {
        try await client.storage
            .from(mediaBucket)
            .createSignedURL(path: remotePath, expiresIn: 60 * 30)
    }

    func deleteSession(id: UUID) async throws {
        try await client
            .from("study_sessions")
            .delete()
            .eq("id", value: id.uuidString)
            .execute()
    }
}
