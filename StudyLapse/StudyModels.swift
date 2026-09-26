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
    var visibilityRawValue: String?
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
        visibilityRawValue: String? = "フレンドに公開",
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
        self.visibilityRawValue = visibilityRawValue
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
    var visibilityRawValue: String?
    var pausedAt: Date?
    // Optional preserves compatibility with sessions saved before AI status checking existed.
    var focusAnalysisEnabled: Bool?

    init(
        id: UUID,
        subject: String,
        memo: String,
        startedAt: Date,
        modeRawValue: String,
        friendName: String,
        recordingFileName: String?,
        visibilityRawValue: String? = "自分のみ",
        pausedAt: Date? = nil,
        focusAnalysisEnabled: Bool? = nil
    ) {
        self.id = id
        self.subject = subject
        self.memo = memo
        self.startedAt = startedAt
        self.modeRawValue = modeRawValue
        self.friendName = friendName
        self.recordingFileName = recordingFileName
        self.visibilityRawValue = visibilityRawValue
        self.pausedAt = pausedAt
        self.focusAnalysisEnabled = focusAnalysisEnabled
    }
}
