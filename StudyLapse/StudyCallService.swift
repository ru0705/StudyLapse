//
//  StudyCallService.swift
//  StudyLapse
//

import AVFoundation
import Combine
import Foundation
import os
import Supabase
import WebRTC

enum StudyCallConnectionState: Equatable {
    case idle
    case subscribing
    case waitingForPeer
    case negotiating
    case connectingMedia
    case connected
    case failed(String)
}

private struct StudyCallSignal: Codable {
    enum Kind: String, Codable {
        case ready
        case offer
        case answer
        case ice
        case restart
    }

    let senderID: UUID
    let type: Kind
    let sdp: String?
    let candidate: String?
    let sdpMid: String?
    let sdpMLineIndex: Int32?
}

@MainActor
final class StudyCallService: NSObject, ObservableObject {
    @Published private(set) var state: StudyCallConnectionState = .idle
    @Published var isMuted = false

    let localVideoTrack: RTCVideoTrack
    @Published private(set) var remoteVideoTrack: RTCVideoTrack

    private let factory: RTCPeerConnectionFactory
    private let localAudioTrack: RTCAudioTrack
    private let videoSource: RTCVideoSource
    private let videoCapturer: RTCCameraVideoCapturer
    private var peerConnection: RTCPeerConnection?
    private var channel: RealtimeChannelV2?
    private var signalTask: Task<Void, Never>?
    private var readyRetryTask: Task<Void, Never>?
    private var connectionTimeoutTask: Task<Void, Never>?
    private var callID: UUID?
    private var localUserID: UUID?
    private var isCaller = false
    private var hasSentReady = false
    private var hasReceivedPeerReady = false
    private var hasSentOffer = false
    private var hasRemoteDescription = false
    private var pendingRemoteCandidates: [RTCIceCandidate] = []
    private var isTearingDown = false
    private var currentInvite: CloudCallInvite?
    private let logger = Logger(subsystem: "app.kubota.haruka.StudyLapse", category: "StudyCall")

    override init() {
        RTCInitializeSSL()
        factory = RTCPeerConnectionFactory()
        videoSource = factory.videoSource()
        localVideoTrack = factory.videoTrack(with: videoSource, trackId: "studylapse-local-video")
        remoteVideoTrack = factory.videoTrack(with: factory.videoSource(), trackId: "studylapse-remote-video")
        localAudioTrack = factory.audioTrack(withTrackId: "studylapse-local-audio")
        videoCapturer = RTCCameraVideoCapturer(delegate: videoSource)
        super.init()
    }

    deinit {
        signalTask?.cancel()
        readyRetryTask?.cancel()
        connectionTimeoutTask?.cancel()
        RTCShutdownInternalTracer()
        RTCCleanupSSL()
    }

    func connect(invite: CloudCallInvite, localUserID: UUID) async {
        guard invite.status == "accepted" else { return }
        await teardown(resetState: false)
        guard await requestMediaAccess() else {
            state = .failed("カメラとマイクの利用許可が必要です。")
            return
        }

        self.callID = invite.id
        self.currentInvite = invite
        self.localUserID = localUserID
        self.isCaller = invite.callerUserId == localUserID
        self.hasSentReady = false
        self.hasReceivedPeerReady = false
        self.hasSentOffer = false
        self.hasRemoteDescription = false
        self.pendingRemoteCandidates.removeAll(keepingCapacity: false)
        self.isTearingDown = false
        state = .subscribing

        configureAudioSession()
        configurePeerConnection()
        guard await subscribeToSignals(callID: invite.id) else { return }
        startCamera()
        state = .waitingForPeer
        startReadyHandshake()
        startConnectionTimeout()
    }

    func reconnect(invite: CloudCallInvite, localUserID: UUID) async {
        if let localUserID = self.localUserID {
            try? await sendSignal(.init(senderID: localUserID, type: .restart, sdp: nil, candidate: nil, sdpMid: nil, sdpMLineIndex: nil))
            try? await Task.sleep(for: .milliseconds(150))
        }
        await connect(invite: invite, localUserID: localUserID)
    }

    func toggleMute() {
        isMuted.toggle()
        localAudioTrack.isEnabled = !isMuted
    }

    func end() async {
        await teardown(resetState: true)
    }

    private func teardown(resetState: Bool) async {
        guard !isTearingDown else { return }
        isTearingDown = true
        signalTask?.cancel()
        signalTask = nil
        readyRetryTask?.cancel()
        readyRetryTask = nil
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        await videoCapturer.stopCapture()
        peerConnection?.close()
        peerConnection = nil
        if let channel {
            await channel.unsubscribe()
            await SupabaseClientProvider.client.realtimeV2.removeChannel(channel)
        }
        channel = nil
        callID = nil
        currentInvite = nil
        localUserID = nil
        pendingRemoteCandidates.removeAll(keepingCapacity: false)
        hasRemoteDescription = false
        hasReceivedPeerReady = false
        hasSentOffer = false
        hasSentReady = false
        isTearingDown = false
        if resetState { state = .idle }
    }

    private func requestMediaAccess() async -> Bool {
        let cameraGranted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: cameraGranted = true
        case .notDetermined: cameraGranted = await AVCaptureDevice.requestAccess(for: .video)
        default: cameraGranted = false
        }

        let microphoneGranted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphoneGranted = true
        case .notDetermined: microphoneGranted = await AVCaptureDevice.requestAccess(for: .audio)
        default: microphoneGranted = false
        }
        return cameraGranted && microphoneGranted
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .videoChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try? session.setActive(true)
    }

    private func configurePeerConnection() {
        let configuration = RTCConfiguration()
        configuration.iceServers = [RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"])]
        configuration.sdpSemantics = .unifiedPlan
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let connection = factory.peerConnection(with: configuration, constraints: constraints, delegate: self)
        _ = connection?.add(localVideoTrack, streamIds: ["studylapse"])
        _ = connection?.add(localAudioTrack, streamIds: ["studylapse"])
        peerConnection = connection
    }

    private func startCamera() {
        guard let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == .front })
            ?? RTCCameraVideoCapturer.captureDevices().first,
              let format = preferredCameraFormat(for: device) else {
            state = .failed("利用できるカメラが見つかりません。")
            return
        }
        videoCapturer.startCapture(with: device, format: format, fps: 24)
    }

    private func preferredCameraFormat(for device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        return formats.min { lhs, rhs in
            let left = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            let leftDistance = abs(Int(left.width) - 1280) + abs(Int(left.height) - 720)
            let rightDistance = abs(Int(right.width) - 1280) + abs(Int(right.height) - 720)
            return leftDistance < rightDistance
        }
    }

    private func subscribeToSignals(callID: UUID) async -> Bool {
        let client = SupabaseClientProvider.client
        do {
            let accessToken = try await client.auth.session.accessToken
            await client.realtimeV2.setAuth(accessToken)
        } catch {
            state = .failed("サインイン情報を確認できませんでした。もう一度サインインしてください。")
            return false
        }

        let topic = "study-call:\(callID.uuidString.lowercased())"
        let channel = client.realtimeV2.channel(topic) {
            $0.isPrivate = true
            $0.broadcast.acknowledgeBroadcasts = true
        }
        self.channel = channel
        signalTask = Task { [weak self, weak channel] in
            guard let channel else { return }
            for await payload in channel.broadcastStream(event: "signal") {
                guard !Task.isCancelled else { return }
                await self?.handleSignal(payload)
            }
        }
        do {
            try await channel.subscribeWithError()
            logger.info("Subscribed to study call channel \(callID.uuidString.prefix(8), privacy: .public)")
            return true
        } catch {
            logger.error("Failed to subscribe to study call channel \(callID.uuidString.prefix(8), privacy: .public)")
            state = .failed("通話チャンネルに接続できませんでした。もう一度お試しください。")
            signalTask?.cancel()
            signalTask = nil
            await channel.unsubscribe()
            await client.realtimeV2.removeChannel(channel)
            self.channel = nil
            return false
        }
    }

    private func sendReady() async {
        guard let localUserID else { return }
        do {
            try await sendSignal(.init(senderID: localUserID, type: .ready, sdp: nil, candidate: nil, sdpMid: nil, sdpMLineIndex: nil))
            hasSentReady = true
            await makeOfferIfReady()
        } catch {
            state = .failed("通話の準備に失敗しました。")
        }
    }

    private func startReadyHandshake() {
        readyRetryTask?.cancel()
        readyRetryTask = Task { [weak self] in
            for _ in 0..<6 {
                guard !Task.isCancelled else { return }
                await self?.sendReady()
                guard !(self?.hasReceivedPeerReady ?? true) else { return }
                do {
                    try await Task.sleep(for: .milliseconds(500))
                } catch {
                    return
                }
            }
        }
    }

    private func makeOfferIfReady() async {
        guard isCaller, hasReceivedPeerReady, !hasSentOffer else { return }
        hasSentOffer = true
        await makeOffer()
    }

    private func startConnectionTimeout() {
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(20))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.state != .connected, self.state != .idle else { return }
                self.state = .failed("通話を開始できませんでした。再接続してください。")
            }
        }
    }

    private func makeOffer() async {
        guard let peerConnection else { return }
        let constraints = RTCMediaConstraints(
            mandatoryConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "true"],
            optionalConstraints: nil
        )
        do {
            state = .negotiating
            let offer = try await peerConnection.offer(for: constraints)
            try await peerConnection.setLocalDescription(offer)
            try await sendSignal(.init(senderID: localUserID!, type: .offer, sdp: offer.sdp, candidate: nil, sdpMid: nil, sdpMLineIndex: nil))
        } catch {
            state = .failed("接続情報を作成できませんでした。")
        }
    }

    private func handleSignal(_ payload: JSONObject) async {
        guard let innerPayload = payload["payload"]?.objectValue else {
            logger.error("Received malformed study call broadcast envelope")
            return
        }
        guard let data = try? JSONEncoder().encode(innerPayload),
              let signal = try? JSONDecoder().decode(StudyCallSignal.self, from: data) else {
            logger.error("Received malformed study call signal")
            return
        }
        guard signal.senderID != localUserID, let peerConnection else { return }
        logger.debug("Received study call signal \(signal.type.rawValue, privacy: .public)")
        do {
            switch signal.type {
            case .ready:
                hasReceivedPeerReady = true
                readyRetryTask?.cancel()
                readyRetryTask = nil
                // Reply even if the peer's first ready arrives before our retry task runs.
                if !hasSentReady {
                    await sendReady()
                }
                await makeOfferIfReady()
            case .offer:
                guard let sdp = signal.sdp else { return }
                state = .negotiating
                try await peerConnection.setRemoteDescription(RTCSessionDescription(type: .offer, sdp: sdp))
                hasRemoteDescription = true
                await flushPendingRemoteCandidates()
                let constraints = RTCMediaConstraints(mandatoryConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "true"], optionalConstraints: nil)
                let answer = try await peerConnection.answer(for: constraints)
                try await peerConnection.setLocalDescription(answer)
                try await sendSignal(.init(senderID: localUserID!, type: .answer, sdp: answer.sdp, candidate: nil, sdpMid: nil, sdpMLineIndex: nil))
                state = .connectingMedia
            case .answer:
                guard let sdp = signal.sdp else { return }
                try await peerConnection.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: sdp))
                hasRemoteDescription = true
                await flushPendingRemoteCandidates()
                state = .connectingMedia
            case .ice:
                guard let candidate = signal.candidate else { return }
                let iceCandidate = RTCIceCandidate(
                    sdp: candidate,
                    sdpMLineIndex: signal.sdpMLineIndex ?? 0,
                    sdpMid: signal.sdpMid
                )
                if hasRemoteDescription {
                    try await peerConnection.add(iceCandidate)
                } else {
                    pendingRemoteCandidates.append(iceCandidate)
                }
            case .restart:
                await reconnectAfterPeerRequest()
            }
        } catch {
            state = .failed("接続情報の交換に失敗しました。")
        }
    }

    private func flushPendingRemoteCandidates() async {
        guard let peerConnection, hasRemoteDescription else { return }
        let candidates = pendingRemoteCandidates
        pendingRemoteCandidates.removeAll(keepingCapacity: false)
        for candidate in candidates {
            do {
                try await peerConnection.add(candidate)
            } catch {
                state = .failed("接続情報の交換に失敗しました。")
                return
            }
        }
    }

    private func sendSignal(_ signal: StudyCallSignal) async throws {
        guard let channel else {
            throw CancellationError()
        }
        try await channel.broadcast(event: "signal", message: signal)
        logger.debug("Sent study call signal \(signal.type.rawValue, privacy: .public)")
    }

    private func reconnectAfterPeerRequest() async {
        guard let currentInvite, let localUserID else { return }
        logger.info("Restarting study call after peer request")
        await connect(invite: currentInvite, localUserID: localUserID)
    }
}

extension StudyCallService: RTCPeerConnectionDelegate {
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    nonisolated func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        Task { @MainActor [weak self] in
            switch newState {
            case .connected, .completed:
                self?.connectionTimeoutTask?.cancel()
                self?.state = .connected
            case .failed: self?.state = .failed("この回線では接続できません。別の回線で再試行してください。")
            case .checking: self?.state = .connectingMedia
            default: break
            }
        }
    }
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        Task { @MainActor [weak self] in
            guard let self, let localUserID else { return }
            try? await sendSignal(.init(senderID: localUserID, type: .ice, sdp: nil, candidate: candidate.sdp, sdpMid: candidate.sdpMid, sdpMLineIndex: candidate.sdpMLineIndex))
        }
    }
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didChange connectionState: RTCPeerConnectionState) {
        Task { @MainActor [weak self] in
            switch connectionState {
            case .connected:
                self?.connectionTimeoutTask?.cancel()
                self?.state = .connected
            case .connecting:
                self?.state = .connectingMedia
            case .failed:
                self?.state = .failed("通話接続に失敗しました。再接続してください。")
            default:
                break
            }
        }
    }
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didStartReceivingOn transceiver: RTCRtpTransceiver) {}
    nonisolated func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams: [RTCMediaStream]) {
        guard let track = rtpReceiver.track as? RTCVideoTrack else { return }
        Task { @MainActor [weak self] in
            self?.remoteVideoTrack = track
        }
    }
}
