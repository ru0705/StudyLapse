//
//  StudyModels.swift
//  StudyLapse
//
//  Created by OpenAI Codex on 2026/06/14.
//

import Foundation
import SwiftData

@Model
final class StudySessionRecord {
    @Attribute(.unique) var id: UUID
    var subject: String
    var memo: String
    var startedAt: Date
    var endedAt: Date
    var modeRawValue: String
    var friendName: String
    var recordingFileName: String?
    var remoteVideoPath: String?
    var remoteThumbnailPath: String?
    // Optional keeps stores created before cloud sync compatible with lightweight migration.
    var syncStateRawValue: String?
    var lastSyncError: String?

    init(
        id: UUID,
        subject: String,
        memo: String,
        startedAt: Date,
        endedAt: Date,
        modeRawValue: String,
        friendName: String,
        recordingFileName: String?,
        remoteVideoPath: String? = nil,
        remoteThumbnailPath: String? = nil,
        syncStateRawValue: String? = "local",
        lastSyncError: String? = nil
    ) {
        self.id = id
        self.subject = subject
        self.memo = memo
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.modeRawValue = modeRawValue
        self.friendName = friendName
        self.recordingFileName = recordingFileName
        self.remoteVideoPath = remoteVideoPath
        self.remoteThumbnailPath = remoteThumbnailPath
        self.syncStateRawValue = syncStateRawValue
        self.lastSyncError = lastSyncError
    }
}

@Model
final class ActiveStudySessionRecord {
    @Attribute(.unique) var id: UUID
    var subject: String
    var memo: String
    var startedAt: Date
    var modeRawValue: String
    var friendName: String
    var recordingFileName: String?

    init(
        id: UUID,
        subject: String,
        memo: String,
        startedAt: Date,
        modeRawValue: String,
        friendName: String,
        recordingFileName: String?
    ) {
        self.id = id
        self.subject = subject
        self.memo = memo
        self.startedAt = startedAt
        self.modeRawValue = modeRawValue
        self.friendName = friendName
        self.recordingFileName = recordingFileName
    }
}
