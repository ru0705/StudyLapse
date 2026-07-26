//
//  CameraRecorder.swift
//  StudyLapse
//
//  Created by OpenAI Codex on 2026/06/14.
//

import AVFoundation
import Combine
import Foundation
import SwiftUI
import UIKit

enum StudyMediaLayout {
    static let thumbnailAspectRatio: CGFloat = 4.0 / 3.0
    static let videoAspectRatio: CGFloat = 4.0 / 3.0
    static let calendarAspectRatio: CGFloat = 3.0 / 4.0
    static let calendarCellThumbnailAspectRatio: CGFloat = 9.0 / 16.0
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

    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "app.kubota.haruka.StudyLapse.camera")
    private let movieOutput = AVCaptureMovieFileOutput()
    private var isConfigured = false
    private var pendingCompletion: ((Result<URL, Error>) -> Void)?
    private var pendingAutoStart = false
    private var currentVideoInput: AVCaptureDeviceInput?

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
                let error = CameraRecorderError.notRecording
                let pendingCompletion = self.pendingCompletion
                self.pendingCompletion = nil
                self.publish { recorder in
                    recorder.errorMessage = error.localizedDescription
                }
                pendingCompletion?(.failure(error))
                return
            }

            self.movieOutput.stopRecording()
        }
    }

    func stopSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard self.session.isRunning else { return }
            self.session.stopRunning()
            self.publish { recorder in
                recorder.isSessionRunning = false
            }
        }
    }

    func switchCamera() {
        sessionQueue.async { [weak self] in
            guard let self else { return }

            guard !self.movieOutput.isRecording else {
                self.publish { recorder in
                    recorder.errorMessage = "録画中はカメラを切り替えられません。"
                }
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
        session.sessionPreset = .high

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

            movieOutput.movieFragmentInterval = .invalid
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

    private func startRecordingLocked() throws {
        guard !movieOutput.isRecording else { return }

        let outputURL = Self.makeRawOutputURL()
        movieOutput.startRecording(to: outputURL, recordingDelegate: self)

        publish { recorder in
            recorder.errorMessage = nil
            recorder.latestRecordingURL = nil
            recorder.isRecording = true
        }
    }

    private func finalizeRecording(from sourceURL: URL, completion: ((Result<URL, Error>) -> Void)?) {
        Task { [weak self] in
            guard let self else { return }

            do {
                let exportURL = try await Self.exportTimelapse(from: sourceURL)
                try? FileManager.default.removeItem(at: sourceURL)

                self.publish { recorder in
                    recorder.isRecording = false
                    recorder.latestRecordingURL = exportURL
                    recorder.errorMessage = nil
                    completion?(.success(exportURL))
                }
            } catch {
                // Keep a playable fallback when timelapse composition fails on-device.
                let fallbackURL = Self.makeFinalOutputURL()
                do {
                    try? FileManager.default.removeItem(at: fallbackURL)
                    try FileManager.default.moveItem(at: sourceURL, to: fallbackURL)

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

    private static func exportTimelapse(from sourceURL: URL) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw CameraRecorderError.videoTrackUnavailable
        }

        let sourceDuration = try await asset.load(.duration)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let naturalSize = try await videoTrack.load(.naturalSize)
        let composition = AVMutableComposition()
        guard let compositionTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw CameraRecorderError.cannotCreateComposition
        }

        try compositionTrack.insertTimeRange(
            CMTimeRange(start: .zero, duration: sourceDuration),
            of: videoTrack,
            at: .zero
        )

        let sourceSeconds = max(CMTimeGetSeconds(sourceDuration), 1)
        let targetSeconds = min(max(sourceSeconds / 30.0, 4.0), 12.0)
        let scaledDuration = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        compositionTrack.scaleTimeRange(
            CMTimeRange(start: .zero, duration: sourceDuration),
            toDuration: scaledDuration
        )

        let videoComposition = makeVideoComposition(
            naturalSize: naturalSize,
            preferredTransform: preferredTransform,
            duration: scaledDuration
        )

        let exportURL = makeFinalOutputURL()
        try? FileManager.default.removeItem(at: exportURL)

        guard let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw CameraRecorderError.cannotCreateExportSession
        }

        exportSession.shouldOptimizeForNetworkUse = true
        exportSession.videoComposition = videoComposition
        try await exportSession.export(to: exportURL, as: .mov)
        return exportURL
    }

    private static func makeVideoComposition(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        duration: CMTime
    ) -> AVMutableVideoComposition {
        let transformedBounds = CGRect(origin: .zero, size: naturalSize)
            .applying(preferredTransform)
            .standardized
        let orientedSize = transformedBounds.size
        let renderSize = renderSize(for: orientedSize, aspectRatio: StudyMediaLayout.videoAspectRatio)

        let cropOffsetX = max((orientedSize.width - renderSize.width) / 2, 0)
        let cropOffsetY = max((orientedSize.height - renderSize.height) / 2, 0)
        let normalizedTransform = preferredTransform.translatedBy(
            x: -transformedBounds.origin.x,
            y: -transformedBounds.origin.y
        )
        let croppedTransform = normalizedTransform.translatedBy(x: -cropOffsetX, y: -cropOffsetY)

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)

        let layerInstruction = AVMutableVideoCompositionLayerInstruction()
        layerInstruction.setTransform(croppedTransform, at: .zero)
        instruction.layerInstructions = [layerInstruction]

        let videoComposition = AVMutableVideoComposition()
        videoComposition.instructions = [instruction]
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        return videoComposition
    }

    private static func renderSize(for sourceSize: CGSize, aspectRatio: CGFloat) -> CGSize {
        guard sourceSize.width > 0, sourceSize.height > 0 else { return sourceSize }

        let sourceAspectRatio = sourceSize.width / sourceSize.height
        if sourceAspectRatio > aspectRatio {
            return CGSize(width: floor(sourceSize.height * aspectRatio), height: floor(sourceSize.height))
        } else {
            return CGSize(width: floor(sourceSize.width), height: floor(sourceSize.width / aspectRatio))
        }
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

            let completion = self.pendingCompletion
            self.pendingCompletion = nil

            if let error {
                self.publish { recorder in
                    recorder.isRecording = false
                    recorder.errorMessage = error.localizedDescription
                    completion?(.failure(error))
                }
                return
            }

            self.finalizeRecording(from: outputFileURL, completion: completion)
        }
    }
}

private enum CameraRecorderError: LocalizedError {
    case cameraUnavailable
    case simulatorCameraUnsupported
    case cannotAddInput
    case cannotAddOutput
    case notRecording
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
