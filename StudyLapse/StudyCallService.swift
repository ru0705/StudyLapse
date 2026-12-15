//
//  StudyCallService.swift
//  StudyLapse
//

@preconcurrency import AVFoundation
import Combine
import CoreImage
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

/// A durable signaling row avoids Realtime Broadcast authorization races during
/// the short period immediately after a call is accepted.
private struct PersistedCallSignal: Codable {
    let id: Int64?
    let callId: UUID
    let senderId: UUID
    let type: String
    let sdp: String?
    let candidate: String?
    let sdpMid: String?
    let sdpMLineIndex: Int32?

    init(callID: UUID, signal: StudyCallSignal) {
        id = nil
        callId = callID
        senderId = signal.senderID
        type = signal.type.rawValue
        sdp = signal.sdp
        candidate = signal.candidate
        sdpMid = signal.sdpMid
        sdpMLineIndex = signal.sdpMLineIndex
    }

    var studyCallSignal: StudyCallSignal? {
        guard let kind = StudyCallSignal.Kind(rawValue: type) else { return nil }
        return .init(
            senderID: senderId,
            type: kind,
            sdp: sdp,
            candidate: candidate,
            sdpMid: sdpMid,
            sdpMLineIndex: sdpMLineIndex
        )
    }
}

@MainActor
final class StudyCallService: NSObject, ObservableObject {
    @Published private(set) var state: StudyCallConnectionState = .idle
    @Published var isMuted = false
    @Published private(set) var isCameraSending = true
    @Published private(set) var cameraPosition: AVCaptureDevice.Position = .front
    @Published private(set) var isSwitchingCamera = false

    let localVideoTrack: RTCVideoTrack
    @Published private(set) var remoteVideoTrack: RTCVideoTrack

    private let factory: RTCPeerConnectionFactory
    private let localAudioTrack: RTCAudioTrack
    private let videoSource: RTCVideoSource
    /// Uses the same camera source but is never sent to the peer, so recording
    /// continues while the caller hides their video.
    private let recordingVideoTrack: RTCVideoTrack
    private let videoCapturer: RTCCameraVideoCapturer
    private let timelapseRecorder = CallTimelapseRecorder()
    let focusAnalyzer = StudyFocusAnalyzer()
    private lazy var focusAnalysisRenderer = StudyFocusVideoRenderer(analyzer: focusAnalyzer)
    private var isTimelapseRendererAttached = false
    private var isFocusAnalysisRendererAttached = false
    private var peerConnection: RTCPeerConnection?
    private var signalPollingTask: Task<Void, Never>?
    private var lastReceivedSignalID: Int64 = 0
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
    private let cloudRepository = StudyCloudRepository()
    private static let negotiatingSignalPollingInterval: Duration = .milliseconds(750)
    private static let connectedSignalPollingInterval: Duration = .seconds(5)
    private let logger = Logger(subsystem: "app.kubota.haruka.StudyLapse", category: "StudyCall")

    override init() {
        RTCInitializeSSL()
        factory = RTCPeerConnectionFactory()
        videoSource = factory.videoSource()
        localVideoTrack = factory.videoTrack(with: videoSource, trackId: "studylapse-local-video")
        recordingVideoTrack = factory.videoTrack(with: videoSource, trackId: "studylapse-recording-video")
        remoteVideoTrack = factory.videoTrack(with: factory.videoSource(), trackId: "studylapse-remote-video")
        localAudioTrack = factory.audioTrack(withTrackId: "studylapse-local-audio")
        videoCapturer = RTCCameraVideoCapturer(delegate: videoSource)
        super.init()
    }

    deinit {
        signalPollingTask?.cancel()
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
        let turnServers: [CloudTURNIceServer]
        do {
            turnServers = try await cloudRepository.fetchTURNIceServers()
        } catch {
            // Direct/STUN connectivity remains available while the TURN endpoint is
            // unavailable, but the relay should be restored by the next call.
            turnServers = []
            logger.error("Failed to fetch TURN credentials")
        }
        configurePeerConnection(turnServers: turnServers)
        localVideoTrack.isEnabled = isCameraSending
        guard await subscribeToSignals(callID: invite.id) else { return }
        startCamera()
        startFocusAnalysis()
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

    /// Hides video from the peer only. Local time-lapse recording and focus
    /// analysis remain attached to the separate local recording track.
    func toggleCameraSending() {
        isCameraSending.toggle()
        localVideoTrack.isEnabled = isCameraSending
    }

    func switchCamera() {
        guard !isSwitchingCamera else { return }
        let nextPosition: AVCaptureDevice.Position = cameraPosition == .front ? .back : .front
        guard let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == nextPosition }),
              let format = preferredCameraFormat(for: device) else {
            return
        }

        isSwitchingCamera = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.videoCapturer.stopCapture()
            guard !Task.isCancelled else {
                self.isSwitchingCamera = false
                return
            }
            do {
                try await self.videoCapturer.startCapture(with: device, format: format, fps: 24)
                self.cameraPosition = nextPosition
            } catch {
                self.state = .failed("カメラの切替に失敗しました。")
            }
            self.isSwitchingCamera = false
        }
    }

    func end() async {
        detachTimelapseRecorder()
        stopFocusAnalysis()
        await teardown(resetState: true)
    }

    /// Records only frames produced by this device's local WebRTC camera track.
    /// The remote participant's track is never added to this recorder.
    func startTimelapseRecording() {
        guard !isTimelapseRendererAttached else { return }
        timelapseRecorder.start()
        recordingVideoTrack.add(timelapseRecorder)
        isTimelapseRendererAttached = true
    }

    func stopTimelapseRecording(completion: @escaping (Result<URL, Error>) -> Void) {
        detachTimelapseRecorder()
        timelapseRecorder.stop(completion: completion)
    }

    private func detachTimelapseRecorder() {
        guard isTimelapseRendererAttached else { return }
        recordingVideoTrack.remove(timelapseRecorder)
        isTimelapseRendererAttached = false
    }

    private func startFocusAnalysis() {
        guard !isFocusAnalysisRendererAttached else { return }
        focusAnalyzer.start()
        recordingVideoTrack.add(focusAnalysisRenderer)
        isFocusAnalysisRendererAttached = true
    }

    private func stopFocusAnalysis() {
        guard isFocusAnalysisRendererAttached else {
            focusAnalyzer.stop()
            return
        }
        recordingVideoTrack.remove(focusAnalysisRenderer)
        isFocusAnalysisRendererAttached = false
        focusAnalyzer.stop()
    }

    private func teardown(resetState: Bool) async {
        guard !isTearingDown else { return }
        isTearingDown = true
        detachTimelapseRecorder()
        stopFocusAnalysis()
        signalPollingTask?.cancel()
        signalPollingTask = nil
        readyRetryTask?.cancel()
        readyRetryTask = nil
        connectionTimeoutTask?.cancel()
        connectionTimeoutTask = nil
        await videoCapturer.stopCapture()
        peerConnection?.close()
        peerConnection = nil
        lastReceivedSignalID = 0
        callID = nil
        currentInvite = nil
        localUserID = nil
        pendingRemoteCandidates.removeAll(keepingCapacity: false)
        hasRemoteDescription = false
        hasReceivedPeerReady = false
        hasSentOffer = false
        hasSentReady = false
        isTearingDown = false
        if resetState {
            isCameraSending = true
            localVideoTrack.isEnabled = true
            state = .idle
        }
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

    private func configurePeerConnection(turnServers: [CloudTURNIceServer]) {
        let configuration = RTCConfiguration()
        let relayServers = turnServers.map { server in
            RTCIceServer(
                urlStrings: server.urls,
                username: server.username ?? "",
                credential: server.credential ?? ""
            )
        }
        configuration.iceServers = relayServers + [
            RTCIceServer(urlStrings: ["stun:stun.cloudflare.com:3478"]),
            RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"])
        ]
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
        cameraPosition = device.position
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
            _ = try await client.auth.session
        } catch {
            state = .failed("サインイン情報を確認できませんでした。もう一度サインインしてください。")
            return false
        }
        startSignalPolling(callID: callID)
        logger.info("Started durable study call signaling \(callID.uuidString.prefix(8), privacy: .public)")
        return true
    }

    private func startSignalPolling(callID: UUID) {
        signalPollingTask?.cancel()
        lastReceivedSignalID = 0
        signalPollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    let signals: [PersistedCallSignal] = try await SupabaseClientProvider.client
                        .from("call_signals")
                        .select()
                        .eq("call_id", value: callID.uuidString)
                        .gt("id", value: String(self.lastReceivedSignalID))
                        .order("id", ascending: true)
                        .execute()
                        .value
                    for signal in signals {
                        if let id = signal.id { self.lastReceivedSignalID = max(self.lastReceivedSignalID, id) }
                        if let decoded = signal.studyCallSignal, decoded.senderID != self.localUserID {
                            await self.handleSignal(decoded)
                        }
                    }
                } catch {
                    self.logger.error("Failed to fetch study call signals")
                }
                let interval = self.state == .connected
                    ? Self.connectedSignalPollingInterval
                    : Self.negotiatingSignalPollingInterval
                try? await Task.sleep(for: interval)
            }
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
            // The two devices can finish joining the private Realtime channel at
            // different times. Keep the handshake alive long enough for either
            // side to receive the other's readiness signal.
            for _ in 0..<20 {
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

    private func handleSignal(_ signal: StudyCallSignal) async {
        guard signal.senderID != localUserID, let peerConnection else { return }
        logger.debug("Received study call signal \(signal.type.rawValue, privacy: .public)")
        do {
            switch signal.type {
            case .ready:
                hasReceivedPeerReady = true
                readyRetryTask?.cancel()
                readyRetryTask = nil
                // The caller can subscribe after the callee's initial retry window.
                // The callee therefore acknowledges every caller-ready signal once more,
                // so the caller can always start the offer regardless of join order.
                if !isCaller || !hasSentReady {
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
        guard let callID else {
            throw CancellationError()
        }
        try await SupabaseClientProvider.client
            .from("call_signals")
            .insert(PersistedCallSignal(callID: callID, signal: signal))
            .execute()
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
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let videoTrack = rtpReceiver.track as? RTCVideoTrack {
                self.remoteVideoTrack = videoTrack
            } else if let audioTrack = rtpReceiver.track as? RTCAudioTrack {
                audioTrack.isEnabled = true
            }
        }
    }
}

private enum CallTimelapseRecorderError: LocalizedError {
    case noFrames
    case writerUnavailable

    var errorDescription: String? {
        switch self {
        case .noFrames:
            "通話中のカメラ映像を取得できませんでした。"
        case .writerUnavailable:
            "タイムラプス動画の保存を開始できませんでした。"
        }
    }
}

/// Writes sampled frames from the local WebRTC track to one portrait movie.
/// A fixed canvas keeps front/back camera changes in the same saved video.
private final class CallTimelapseRecorder: NSObject, RTCVideoRenderer, @unchecked Sendable {
    // WebRTC invokes `renderFrame` synchronously on its own threads. Every
    // mutable recorder property is accessed exclusively on `queue`, and no
    // mutable reference escapes this type.
    private let queue = DispatchQueue(label: "app.kubota.haruka.StudyLapse.call-timelapse")
    // Fixed 9:16 canvas with a 720px long edge and sampled frames keeps call
    // recordings compact even during long study sessions.
    private let outputSize = CGSize(width: 405, height: 720)
    private let sampleInterval: TimeInterval = 0.5
    private let frameDuration = CMTime(value: 1, timescale: 30)
    private let ciContext = CIContext(options: [.cacheIntermediates: false])

    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var outputURL: URL?
    private var isRecording = false
    private var didWriteFrame = false
    private var lastSampleDate = Date.distantPast
    private var frameIndex: Int64 = 0

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.resetWriterState(removeOutput: true)
            self.isRecording = true
            self.lastSampleDate = .distantPast
            self.frameIndex = 0
        }
    }

    func stop(completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.isRecording = false
            guard self.didWriteFrame,
                  let writer = self.writer,
                  let input = self.videoInput,
                  let outputURL = self.outputURL else {
                self.resetWriterState(removeOutput: true)
                DispatchQueue.main.async {
                    completion(.failure(CallTimelapseRecorderError.noFrames))
                }
                return
            }

            input.markAsFinished()
            writer.finishWriting { [weak self] in
                guard let self else { return }
                self.queue.async {
                    let result: Result<URL, Error>
                    if self.writer?.status == .completed {
                        result = .success(outputURL)
                    } else {
                        result = .failure(self.writer?.error ?? CallTimelapseRecorderError.writerUnavailable)
                        try? FileManager.default.removeItem(at: outputURL)
                    }
                    self.resetWriterState(removeOutput: false)
                    DispatchQueue.main.async {
                        completion(result)
                    }
                }
            }
        }
    }

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame,
              let cvBuffer = frame.buffer as? RTCCVPixelBuffer else {
            return
        }

        let sourceBuffer = UncheckedSendablePixelBuffer(cvBuffer.pixelBuffer)
        let rotation = Int(frame.rotation.rawValue)
        queue.async { [weak self] in
            self?.append(sourceBuffer.value, rotation: rotation)
        }
    }

    private func append(_ sourceBuffer: CVPixelBuffer, rotation: Int) {
        guard isRecording, Date().timeIntervalSince(lastSampleDate) >= sampleInterval else { return }
        guard prepareWriterIfNeeded(),
              let input = videoInput,
              let adaptor = pixelBufferAdaptor,
              input.isReadyForMoreMediaData,
              let destinationBuffer = adaptor.pixelBufferPool.flatMap({ pool in
                  var buffer: CVPixelBuffer?
                  return CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess ? buffer : nil
              }) else {
            return
        }

        var image = CIImage(cvPixelBuffer: sourceBuffer)
        switch rotation {
        case 90:
            image = image.oriented(.right)
        case 180:
            image = image.oriented(.down)
        case 270:
            image = image.oriented(.left)
        default:
            break
        }

        let sourceExtent = image.extent
        guard sourceExtent.width > 0, sourceExtent.height > 0 else { return }
        let scale = max(outputSize.width / sourceExtent.width, outputSize.height / sourceExtent.height)
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let translatedExtent = image.extent
        image = image.transformed(by: CGAffineTransform(
            translationX: (outputSize.width - translatedExtent.width) / 2 - translatedExtent.origin.x,
            y: (outputSize.height - translatedExtent.height) / 2 - translatedExtent.origin.y
        ))

        ciContext.render(
            image,
            to: destinationBuffer,
            bounds: CGRect(origin: .zero, size: outputSize),
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        let presentationTime = CMTimeMultiply(frameDuration, multiplier: Int32(frameIndex))
        guard adaptor.append(destinationBuffer, withPresentationTime: presentationTime) else { return }
        didWriteFrame = true
        frameIndex += 1
        lastSampleDate = Date()
    }

    private func prepareWriterIfNeeded() -> Bool {
        if writer != nil { return true }

        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StudyRecordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory
            .appendingPathComponent("call-timelapse-\(UUID().uuidString)")
            .appendingPathExtension("mov")
        try? FileManager.default.removeItem(at: url)

        do {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
            let input = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.h264,
                    AVVideoWidthKey: Int(outputSize.width),
                    AVVideoHeightKey: Int(outputSize.height),
                    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 700_000]
                ]
            )
            input.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: Int(outputSize.width),
                    kCVPixelBufferHeightKey as String: Int(outputSize.height),
                    kCVPixelBufferIOSurfacePropertiesKey as String: [:]
                ]
            )
            guard writer.canAdd(input) else { return false }
            writer.add(input)
            guard writer.startWriting() else { return false }
            writer.startSession(atSourceTime: .zero)
            self.writer = writer
            self.videoInput = input
            self.pixelBufferAdaptor = adaptor
            self.outputURL = url
            return true
        } catch {
            return false
        }
    }

    private func resetWriterState(removeOutput: Bool) {
        if removeOutput, let outputURL {
            try? FileManager.default.removeItem(at: outputURL)
        }
        writer = nil
        videoInput = nil
        pixelBufferAdaptor = nil
        outputURL = nil
        didWriteFrame = false
    }
}

/// Core Video buffers are reference-counted objects. This wrapper transfers a
/// frame to the recorder's single serial queue without allowing concurrent use.
private final class UncheckedSendablePixelBuffer: @unchecked Sendable {
    let value: CVPixelBuffer

    init(_ value: CVPixelBuffer) {
        self.value = value
    }
}
