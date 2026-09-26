//
//  CameraRecorder.swift
//  StudyLapse
//
//  Created by OpenAI Codex on 2026/06/14.
//

import AVFoundation
import Combine
import Foundation
import ImageIO
import SwiftUI
import UIKit

enum StudyMediaLayout {
    static let thumbnailAspectRatio: CGFloat = 4.0 / 3.0
    static let videoAspectRatio: CGFloat = 4.0 / 3.0
    static let calendarAspectRatio: CGFloat = 3.0 / 4.0
    static let calendarCellThumbnailAspectRatio: CGFloat = 9.0 / 16.0
}

private enum StudyVideoStoragePolicy {
    static let maximumRawDuration: TimeInterval = 60 * 60
    static let maximumRawFileSize: Int64 = 350 * 1024 * 1024
    static let maximumExportDimension: CGFloat = 720
}

enum CameraAccessState: Equatable {
    case idle
    case requesting
    case granted
    case denied
    case restricted
    case unavailable
}

final class CameraRecorder: NSObject, ObservableObject, @unchecked Sendable {
    @Published private(set) var accessState: CameraAccessState = .idle
    @Published private(set) var isSessionRunning = false
    @Published private(set) var isRecording = false
    @Published private(set) var latestRecordingURL: URL?
    @Published private(set) var errorMessage: String?
    @Published private(set) var cameraPosition: AVCaptureDevice.Position = .back
    @Published private(set) var isSwitchingCamera = false
    @Published private(set) var isCameraCapturePaused = false
    @Published private(set) var isCameraCaptureTransitioning = false

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "app.kubota.haruka.StudyLapse.camera")
    private let focusFrameQueue = DispatchQueue(label: "app.kubota.haruka.StudyLapse.camera.focus-frames", qos: .userInitiated)
    private let movieOutput = AVCaptureMovieFileOutput()
    private let videoDataOutput = AVCaptureVideoDataOutput()
    let focusAnalyzer = StudyFocusAnalyzer()
    private var isConfigured = false
    private var isFocusAnalysisEnabled = false
    private var pendingCompletion: ((Result<URL, Error>) -> Void)?
    private var pendingAutoStart = false
    private var currentVideoInput: AVCaptureDeviceInput?
    private var recordedSegmentURLs: [URL] = []
    private var pendingCameraPosition: AVCaptureDevice.Position?
    private var isPausingForBackground = false
    private var isPausingCameraCapture = false

    func prepare(shouldAutoStartRecording: Bool = false) {
        pendingAutoStart = shouldAutoStartRecording

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            accessState = .granted
            configureAndStartSession(startRecordingWhenReady: shouldAutoStartRecording)
        case .notDetermined:
            accessState = .requesting
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                DispatchQueue.main.async {
                    self.accessState = granted ? .granted : .denied
                    if granted {
                        self.configureAndStartSession(startRecordingWhenReady: self.pendingAutoStart)
                    }
                }
            }
        case .denied:
            accessState = .denied
        case .restricted:
            accessState = .restricted
        @unknown default:
            accessState = .unavailable
        }
    }

    func retryPermissionFlow() {
        prepare(shouldAutoStartRecording: pendingAutoStart)
    }

    func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    func startRecording() {
        guard accessState == .granted else {
            errorMessage = "カメラの利用許可が必要です。"
            return
        }

        pendingAutoStart = false
        configureAndStartSession(startRecordingWhenReady: true)
    }

    func stopRecording(completion: ((Result<URL, Error>) -> Void)? = nil) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.pendingCompletion = completion

            guard self.movieOutput.isRecording else {
                let pendingCompletion = self.pendingCompletion
                self.pendingCompletion = nil
                let sourceURLs = self.recordedSegmentURLs
                self.recordedSegmentURLs.removeAll(keepingCapacity: false)
                guard !sourceURLs.isEmpty else {
                    self.publish { recorder in
                        recorder.isRecording = false
                        recorder.errorMessage = nil
                    }
                    pendingCompletion?(.failure(CameraRecorderError.noRecordedSegments))
                    return
                }
                self.finalizeRecording(from: sourceURLs, completion: pendingCompletion)
                return
            }

            self.movieOutput.stopRecording()
        }
    }

    /// Stops or resumes physical camera capture without stopping the study timer.
    /// Paused intervals are deliberately excluded from the saved time-lapse.
    func toggleCameraCapture() {
        sessionQueue.async { [weak self] in
            guard let self, !self.isCameraCaptureTransitioning else { return }

            if self.movieOutput.isRecording {
                self.isPausingCameraCapture = true
                self.publish { recorder in
                    recorder.isCameraCaptureTransitioning = true
                    recorder.errorMessage = nil
                }
                self.movieOutput.stopRecording()
                return
            }

            self.publish { recorder in
                recorder.isCameraCaptureTransitioning = true
                recorder.errorMessage = nil
            }
            do {
                try self.configureSessionIfNeededLocked()
                self.startSessionIfNeededLocked()
                try self.startRecordingLocked()
                self.publish { recorder in
                    recorder.isCameraCapturePaused = false
                    recorder.isCameraCaptureTransitioning = false
                }
            } catch {
                self.publish { recorder in
                    recorder.isCameraCaptureTransitioning = false
                    recorder.errorMessage = error.localizedDescription
                }
            }
        }
    }

    /// Stops capture when the app leaves the foreground without finalizing the study movie.
    /// The recorded segment stays in memory and is joined to the next segment after resume.
    func pauseRecordingForBackground() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.pendingAutoStart = false
            self.isPausingForBackground = true
            self.pendingCameraPosition = nil

            guard self.movieOutput.isRecording else {
                self.stopSessionLocked()
                return
            }
            self.movieOutput.stopRecording()
        }
    }

    func stopSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.stopSessionLocked()
            self.publish { recorder in
                recorder.isCameraCapturePaused = false
                recorder.isCameraCaptureTransitioning = false
            }
        }
    }

    func startFocusAnalysis() {
        sessionQueue.async { [weak self] in
            self?.isFocusAnalysisEnabled = true
            self?.focusAnalyzer.start()
        }
    }

    func stopFocusAnalysis() {
        sessionQueue.async { [weak self] in
            self?.isFocusAnalysisEnabled = false
            self?.focusAnalyzer.stop()
        }
    }

    func switchCamera() {
        sessionQueue.async { [weak self] in
            guard let self else { return }

            guard !self.isSwitchingCamera else { return }

            if self.movieOutput.isRecording {
                self.publish { recorder in
                    recorder.isSwitchingCamera = true
                    recorder.errorMessage = nil
                }
                self.pendingCameraPosition = self.cameraPosition == .back ? .front : .back
                self.movieOutput.stopRecording()
                return
            }

            do {
                try self.configureSessionIfNeededLocked()
                try self.switchCameraLocked()
            } catch {
                self.publish { recorder in
                    recorder.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func configureAndStartSession(startRecordingWhenReady: Bool) {
        sessionQueue.async { [weak self] in
            guard let self else { return }

            do {
                try self.configureSessionIfNeededLocked()
                self.startSessionIfNeededLocked()

                if startRecordingWhenReady || self.pendingAutoStart {
                    self.pendingAutoStart = false
                    try self.startRecordingLocked()
                }
            } catch {
                self.publish { recorder in
                    recorder.accessState = .unavailable
                    recorder.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func configureSessionIfNeededLocked() throws {
        guard !isConfigured else { return }

        session.beginConfiguration()
        // Keep the temporary source movie bounded before it is converted into a timelapse.
        session.sessionPreset = .hd1280x720

        do {
            let input = try makeVideoInput(for: cameraPosition)
            if session.canAddInput(input) {
                session.addInput(input)
                currentVideoInput = input
            } else {
                throw CameraRecorderError.cannotAddInput
            }

            if session.canAddOutput(movieOutput) {
                session.addOutput(movieOutput)
            } else {
                throw CameraRecorderError.cannotAddOutput
            }

            videoDataOutput.alwaysDiscardsLateVideoFrames = true
            videoDataOutput.setSampleBufferDelegate(self, queue: focusFrameQueue)
            if session.canAddOutput(videoDataOutput) {
                session.addOutput(videoDataOutput)
            } else {
                throw CameraRecorderError.cannotAddOutput
            }

            movieOutput.movieFragmentInterval = .invalid
            movieOutput.maxRecordedDuration = CMTime(
                seconds: StudyVideoStoragePolicy.maximumRawDuration,
                preferredTimescale: 600
            )
            movieOutput.maxRecordedFileSize = StudyVideoStoragePolicy.maximumRawFileSize
            if let connection = movieOutput.connection(with: .video),
               connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }

            isConfigured = true
            session.commitConfiguration()
        } catch {
            session.commitConfiguration()
            throw error
        }
    }

    private func switchCameraLocked() throws {
        let nextPosition: AVCaptureDevice.Position = cameraPosition == .back ? .front : .back
        try switchCameraLocked(to: nextPosition)
    }

    private func switchCameraLocked(to nextPosition: AVCaptureDevice.Position) throws {
        let newInput = try makeVideoInput(for: nextPosition)

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if let currentVideoInput {
            session.removeInput(currentVideoInput)
        }

        guard session.canAddInput(newInput) else {
            if let currentVideoInput, session.canAddInput(currentVideoInput) {
                session.addInput(currentVideoInput)
            }
            throw CameraRecorderError.cannotAddInput
        }

        session.addInput(newInput)
        currentVideoInput = newInput

        if let connection = movieOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
            if connection.isVideoMirroringSupported {
                connection.isVideoMirrored = nextPosition == .front
            }
        }

        publish { recorder in
            recorder.cameraPosition = nextPosition
            recorder.errorMessage = nil
        }
    }

    private func makeVideoInput(for position: AVCaptureDevice.Position) throws -> AVCaptureDeviceInput {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else {
#if targetEnvironment(simulator)
            throw CameraRecorderError.simulatorCameraUnsupported
#else
            throw CameraRecorderError.cameraUnavailable
#endif
        }

        return try AVCaptureDeviceInput(device: camera)
    }

    private func startSessionIfNeededLocked() {
        guard !session.isRunning else { return }
        session.startRunning()
        publish { recorder in
            recorder.isSessionRunning = true
        }
    }

    private func stopSessionLocked() {
        guard session.isRunning else { return }
        session.stopRunning()
        publish { recorder in
            recorder.isSessionRunning = false
        }
    }

    private func startRecordingLocked() throws {
        guard !movieOutput.isRecording else { return }

        if recordedSegmentURLs.isEmpty {
            pendingCameraPosition = nil
        }
        let outputURL = Self.makeRawOutputURL()
        movieOutput.startRecording(to: outputURL, recordingDelegate: self)

        publish { recorder in
            recorder.errorMessage = nil
            recorder.latestRecordingURL = nil
            recorder.isRecording = true
            recorder.isCameraCapturePaused = false
        }
    }

    private func finalizeRecording(from sourceURLs: [URL], completion: ((Result<URL, Error>) -> Void)?) {
        Task { [weak self] in
            guard let self else { return }

            do {
                // A single composition track keeps every segment in chronological order.
                // This is more reliable than per-camera transforms on physical devices.
                let exportURL = try await Self.exportSimpleTimelapse(from: sourceURLs)
                sourceURLs.forEach { try? FileManager.default.removeItem(at: $0) }

                self.publish { recorder in
                    recorder.isRecording = false
                    recorder.latestRecordingURL = exportURL
                    recorder.errorMessage = nil
                    completion?(.success(exportURL))
                }
            } catch {
                // Retry with per-segment transforms for devices that reject a plain composition.
                do {
                    let fallbackURL = try await Self.exportTimelapse(from: sourceURLs)
                    sourceURLs.forEach { try? FileManager.default.removeItem(at: $0) }

                    self.publish { recorder in
                        recorder.isRecording = false
                        recorder.latestRecordingURL = fallbackURL
                        recorder.errorMessage = error.localizedDescription
                        completion?(.success(fallbackURL))
                    }
                } catch {
                    self.publish { recorder in
                        recorder.isRecording = false
                        recorder.errorMessage = error.localizedDescription
                        completion?(.failure(error))
                    }
                }
            }
        }
    }

    private static func exportTimelapse(from sourceURLs: [URL]) async throws -> URL {
        guard let firstURL = sourceURLs.first else { throw CameraRecorderError.videoTrackUnavailable }
        let firstAsset = AVURLAsset(url: firstURL)
        let firstTracks = try await firstAsset.loadTracks(withMediaType: .video)
        guard let firstTrack = firstTracks.first else { throw CameraRecorderError.videoTrackUnavailable }

        let preferredTransform = try await firstTrack.load(.preferredTransform)
        let naturalSize = try await firstTrack.load(.naturalSize)
        let composition = AVMutableComposition()
        let renderSize = renderSize(
            for: CGRect(origin: .zero, size: naturalSize).applying(preferredTransform).standardized.size,
            aspectRatio: StudyMediaLayout.videoAspectRatio
        )
        var segments: [(track: AVMutableCompositionTrack, sourceTrack: AVAssetTrack, start: CMTime, duration: CMTime)] = []
        var insertionTime = CMTime.zero
        for sourceURL in sourceURLs {
            let asset = AVURLAsset(url: sourceURL)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard let track = tracks.first else { continue }
            let duration = try await asset.load(.duration)
            guard let compositionTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else {
                throw CameraRecorderError.cannotCreateComposition
            }
            try compositionTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration),
                of: track,
                at: insertionTime
            )
            segments.append((compositionTrack, track, insertionTime, duration))
            insertionTime = insertionTime + duration
        }

        guard !segments.isEmpty else { throw CameraRecorderError.videoTrackUnavailable }

        let sourceSeconds = max(CMTimeGetSeconds(insertionTime), 1)
        let targetSeconds = min(max(sourceSeconds / 30.0, 4.0), 12.0)
        let scaledDuration = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        composition.scaleTimeRange(
            CMTimeRange(start: .zero, duration: insertionTime),
            toDuration: scaledDuration
        )

        let scale = targetSeconds / sourceSeconds
        var instructions: [AVVideoCompositionInstruction] = []
        for segment in segments {
            let sourceTransform = try await segment.sourceTrack.load(.preferredTransform)
            let sourceSize = try await segment.sourceTrack.load(.naturalSize)
            let timeRange = CMTimeRange(
                start: CMTime(seconds: CMTimeGetSeconds(segment.start) * scale, preferredTimescale: 600),
                duration: CMTime(seconds: CMTimeGetSeconds(segment.duration) * scale, preferredTimescale: 600)
            )
            var layerConfiguration = AVVideoCompositionLayerInstruction.Configuration(assetTrack: segment.track)
            layerConfiguration.setTransform(
                aspectFillTransform(
                    naturalSize: sourceSize,
                    preferredTransform: sourceTransform,
                    renderSize: renderSize
                ),
                at: timeRange.start
            )
            let layerInstruction = AVVideoCompositionLayerInstruction(configuration: layerConfiguration)
            let instruction = AVVideoCompositionInstruction(
                configuration: .init(
                    layerInstructions: [layerInstruction],
                    timeRange: timeRange
                )
            )
            instructions.append(instruction)
        }
        let videoComposition = AVVideoComposition(
            configuration: .init(
                frameDuration: CMTime(value: 1, timescale: 30),
                instructions: instructions,
                renderSize: renderSize
            )
        )

        let exportURL = makeFinalOutputURL()
        try? FileManager.default.removeItem(at: exportURL)

        guard let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetMediumQuality) else {
            throw CameraRecorderError.cannotCreateExportSession
        }

        exportSession.shouldOptimizeForNetworkUse = true
        exportSession.videoComposition = videoComposition
        try await exportSession.export(to: exportURL, as: .mov)
        return exportURL
    }

    private static func exportSimpleTimelapse(from sourceURLs: [URL]) async throws -> URL {
        let composition = AVMutableComposition()
        guard let compositionTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw CameraRecorderError.cannotCreateComposition
        }

        var insertionTime = CMTime.zero
        for sourceURL in sourceURLs {
            let asset = AVURLAsset(url: sourceURL)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { continue }
            let duration = try await asset.load(.duration)
            try compositionTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration),
                of: track,
                at: insertionTime
            )
            insertionTime = insertionTime + duration
        }

        guard insertionTime > .zero else { throw CameraRecorderError.videoTrackUnavailable }
        let sourceSeconds = max(CMTimeGetSeconds(insertionTime), 1)
        let targetSeconds = min(max(sourceSeconds / 30.0, 4.0), 12.0)
        compositionTrack.scaleTimeRange(
            CMTimeRange(start: .zero, duration: insertionTime),
            toDuration: CMTime(seconds: targetSeconds, preferredTimescale: 600)
        )

        let exportURL = makeFinalOutputURL()
        try? FileManager.default.removeItem(at: exportURL)
        guard let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetMediumQuality) else {
            throw CameraRecorderError.cannotCreateExportSession
        }
        exportSession.shouldOptimizeForNetworkUse = true
        try await exportSession.export(to: exportURL, as: .mov)
        return exportURL
    }

    private static func aspectFillTransform(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        renderSize: CGSize
    ) -> CGAffineTransform {
        let transformedBounds = CGRect(origin: .zero, size: naturalSize)
            .applying(preferredTransform)
            .standardized
        let orientedSize = transformedBounds.size
        let scale = max(renderSize.width / max(orientedSize.width, 1), renderSize.height / max(orientedSize.height, 1))
        let scaledSize = CGSize(width: orientedSize.width * scale, height: orientedSize.height * scale)
        let normalizedTransform = preferredTransform
            .translatedBy(
            x: -transformedBounds.origin.x,
            y: -transformedBounds.origin.y
        )
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
        return normalizedTransform.concatenating(
            CGAffineTransform(
                translationX: (renderSize.width - scaledSize.width) / 2,
                y: (renderSize.height - scaledSize.height) / 2
            )
        )
    }

    private static func renderSize(for sourceSize: CGSize, aspectRatio: CGFloat) -> CGSize {
        guard sourceSize.width > 0, sourceSize.height > 0 else { return sourceSize }

        let sourceAspectRatio = sourceSize.width / sourceSize.height
        let uncappedSize: CGSize
        if sourceAspectRatio > aspectRatio {
            uncappedSize = CGSize(width: floor(sourceSize.height * aspectRatio), height: floor(sourceSize.height))
        } else {
            uncappedSize = CGSize(width: floor(sourceSize.width), height: floor(sourceSize.width / aspectRatio))
        }
        let maximumDimension = max(uncappedSize.width, uncappedSize.height)
        guard maximumDimension > StudyVideoStoragePolicy.maximumExportDimension else { return uncappedSize }
        let scale = StudyVideoStoragePolicy.maximumExportDimension / maximumDimension
        return CGSize(
            width: floor(uncappedSize.width * scale / 2) * 2,
            height: floor(uncappedSize.height * scale / 2) * 2
        )
    }

    private static func makeRawOutputURL() -> URL {
        let directory = recordingDirectory().appendingPathComponent("raw", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mov")
    }

    private static func makeFinalOutputURL() -> URL {
        recordingDirectory()
            .appendingPathComponent("timelapse-\(UUID().uuidString)")
            .appendingPathExtension("mov")
    }

    private static func recordingDirectory() -> URL {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StudyRecordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func publish(_ updates: @escaping (CameraRecorder) -> Void) {
        if Thread.isMainThread {
            updates(self)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                updates(self)
            }
        }
    }
}

extension CameraRecorder: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        sessionQueue.async { [weak self] in
            guard let self else { return }

            if self.isPausingForBackground {
                self.isPausingForBackground = false
                self.pendingCameraPosition = nil
                if error == nil {
                    self.recordedSegmentURLs.append(outputFileURL)
                }
                self.stopSessionLocked()
                self.publish { recorder in
                    recorder.isRecording = false
                    recorder.isSwitchingCamera = false
                    recorder.errorMessage = error?.localizedDescription
                }
                return
            }

            if self.isPausingCameraCapture {
                self.isPausingCameraCapture = false
                if error == nil {
                    self.recordedSegmentURLs.append(outputFileURL)
                }
                self.stopSessionLocked()
                self.publish { recorder in
                    recorder.isRecording = false
                    recorder.isCameraCapturePaused = true
                    recorder.isCameraCaptureTransitioning = false
                    recorder.errorMessage = error?.localizedDescription
                }
                return
            }

            if let nextPosition = self.pendingCameraPosition {
                self.pendingCameraPosition = nil
                if let error {
                    self.publish { recorder in
                        recorder.isRecording = false
                        recorder.isSwitchingCamera = false
                        recorder.errorMessage = error.localizedDescription
                    }
                    return
                }

                self.recordedSegmentURLs.append(outputFileURL)
                do {
                    try self.switchCameraLocked(to: nextPosition)
                    try self.startRecordingLocked()
                    self.publish { recorder in
                        recorder.isSwitchingCamera = false
                    }
                } catch {
                    self.publish { recorder in
                        recorder.isRecording = false
                        recorder.isSwitchingCamera = false
                        recorder.errorMessage = error.localizedDescription
                    }
                }
                return
            }

            let completion = self.pendingCompletion
            self.pendingCompletion = nil

            if !Self.recordingFinishedSuccessfully(error) {
                self.publish { recorder in
                    recorder.isRecording = false
                    recorder.errorMessage = error?.localizedDescription
                    completion?(.failure(error ?? CameraRecorderError.notRecording))
                }
                return
            }

            let sourceURLs = self.recordedSegmentURLs + [outputFileURL]
            self.recordedSegmentURLs.removeAll(keepingCapacity: false)
            self.finalizeRecording(from: sourceURLs, completion: completion)
        }
    }

    private static func recordingFinishedSuccessfully(_ error: Error?) -> Bool {
        guard let error else { return true }
        return (error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? false
    }
}

extension CameraRecorder: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard isFocusAnalysisEnabled,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        let orientation: CGImagePropertyOrientation = cameraPosition == .front ? .leftMirrored : .right
        focusAnalyzer.consume(pixelBuffer: pixelBuffer, orientation: orientation)
    }
}

private enum CameraRecorderError: LocalizedError {
    case cameraUnavailable
    case simulatorCameraUnsupported
    case cannotAddInput
    case cannotAddOutput
    case notRecording
    case noRecordedSegments
    case videoTrackUnavailable
    case cannotCreateComposition
    case cannotCreateExportSession

    var errorDescription: String? {
        switch self {
        case .cameraUnavailable:
            return "この端末ではカメラを利用できません。"
        case .simulatorCameraUnsupported:
            return "iPhoneシミュレーターでは実際のカメラ撮影はできません。録画確認は実機で試してください。"
        case .cannotAddInput:
            return "カメラ入力を設定できませんでした。"
        case .cannotAddOutput:
            return "録画出力を設定できませんでした。"
        case .notRecording:
            return "録画はまだ開始されていません。"
        case .noRecordedSegments:
            return "保存できる録画がありません。"
        case .videoTrackUnavailable:
            return "動画トラックを読み込めませんでした。"
        case .cannotCreateComposition:
            return "タイムラプス変換の準備に失敗しました。"
        case .cannotCreateExportSession:
            return "タイムラプス書き出しを開始できませんでした。"
        }
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewContainerView {
        let view = PreviewContainerView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewContainerView, context: Context) {
        uiView.previewLayer.session = session
    }
}

final class PreviewContainerView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        guard let layer = layer as? AVCaptureVideoPreviewLayer else {
            return AVCaptureVideoPreviewLayer()
        }
        return layer
    }
}
