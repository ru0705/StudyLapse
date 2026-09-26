//
//  StudyFocusAnalyzer.swift
//  StudyLapse
//

import AVFoundation
import Combine
import CoreML
import Foundation
import ImageIO
import SwiftUI
import Vision
import WebRTC

enum StudyFocusStatus: Equatable {
    case idle
    case collecting
    case studyingStill
    case studyingMoving
    case away
    case uncertain
    case unavailable
    case error(String)

    var title: String {
        switch self {
        case .idle: "AI状態確認を準備中"
        case .collecting: "状態を確認中"
        case .studyingStill: "集中して勉強中"
        case .studyingMoving: "手を動かして勉強中"
        case .away: "離席中"
        case .uncertain: "状態を確認できません"
        case .unavailable, .error: "AI認識でエラーが出ています"
        }
    }

    var systemImage: String {
        switch self {
        case .idle, .collecting: "viewfinder"
        case .studyingStill: "brain.head.profile"
        case .studyingMoving: "hand.raised.fill"
        case .away: "figure.walk"
        case .uncertain: "questionmark.circle"
        case .unavailable, .error: "exclamationmark.triangle.fill"
        }
    }

    var errorDetail: String? {
        switch self {
        case .unavailable:
            "モデルを読み込めませんでした。アプリを再起動してください。"
        case .error(let message):
            message
        default:
            nil
        }
    }
}

/// Runs the action classifier completely on-device. Camera frames and pose data never leave the device.
final class StudyFocusAnalyzer: ObservableObject, @unchecked Sendable {
    @Published private(set) var status: StudyFocusStatus = .idle

    private static let keypoints: [VNHumanBodyPoseObservation.JointName] = [
        .nose, .neck,
        .rightShoulder, .rightElbow, .rightWrist,
        .leftShoulder, .leftElbow, .leftWrist,
        .rightHip, .rightKnee, .rightAnkle,
        .leftHip, .leftKnee, .leftAnkle,
        .rightEye, .leftEye, .rightEar, .leftEar
    ]

    private let queue = DispatchQueue(label: "app.kubota.haruka.StudyLapse.focus-analysis", qos: .userInitiated)
    private let analysisInterval: TimeInterval = 15
    private let classificationWindowDuration: TimeInterval = 2
    private let sampleInterval: TimeInterval = 1.0 / 30.0
    private let maximumCollectionDuration: TimeInterval = 10
    private let confidenceThreshold: Float = 0.55
    private var model: MLModel?
    private var isEnabled = false
    private var isCollecting = false
    private var nextAnalysisDate = Date.distantPast
    private var lastSampleDate = Date.distantPast
    private var collectionStartedAt = Date.distantPast
    private var framesWithRecognizedBody = 0
    private var poseFrames: [[PosePoint]] = []

    func start() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isEnabled = true
            self.isCollecting = false
            self.poseFrames.removeAll(keepingCapacity: true)
            self.nextAnalysisDate = .distantPast
            self.lastSampleDate = .distantPast
            if let error = self.loadModelIfNeeded() {
                self.publish(.error(error))
            } else {
                self.publish(.idle)
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isEnabled = false
            self.isCollecting = false
            self.poseFrames.removeAll(keepingCapacity: false)
            self.framesWithRecognizedBody = 0
            self.publish(.idle)
        }
    }

    /// Safe to call from an AVCapture or WebRTC renderer queue.
    func consume(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) {
        queue.async { [weak self] in
            self?.consumeFrame(pixelBuffer: pixelBuffer, orientation: orientation)
        }
    }

    private func loadModelIfNeeded() -> String? {
        guard model == nil else { return nil }
        guard let url = Bundle.main.url(forResource: "StudyLapsePose", withExtension: "mlmodelc") else {
            return "モデルファイルが見つかりません。"
        }

        do {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .all
            model = try MLModel(contentsOf: url, configuration: configuration)
            return nil
        } catch {
            model = nil
            return "モデルを読み込めませんでした。"
        }
    }

    private func consumeFrame(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) {
        guard isEnabled else { return }
        guard model != nil else {
            publish(.unavailable)
            return
        }

        let now = Date()
        if isCollecting, now.timeIntervalSince(collectionStartedAt) > maximumCollectionDuration {
            completeCollection(with: .error("映像フレームを十分に取得できませんでした。"), at: now)
            return
        }
        if !isCollecting {
            guard now >= nextAnalysisDate else { return }
            isCollecting = true
            poseFrames.removeAll(keepingCapacity: true)
            lastSampleDate = .distantPast
            collectionStartedAt = now
            framesWithRecognizedBody = 0
            publish(.collecting)
        }

        guard now.timeIntervalSince(lastSampleDate) >= sampleInterval else { return }
        lastSampleDate = now
        let pose = detectPose(in: pixelBuffer, orientation: orientation)
        if pose.contains(where: { $0.confidence > 0 }) {
            framesWithRecognizedBody += 1
        }
        poseFrames.append(pose)

        guard poseFrames.count == 60 else { return }
        let result: StudyFocusStatus = framesWithRecognizedBody >= 6
            ? classify(poseFrames)
            : .error("人体のポーズを取得できません。上半身をカメラに映してください。")
        completeCollection(with: result, at: now)
    }

    private func completeCollection(with result: StudyFocusStatus, at date: Date) {
        poseFrames.removeAll(keepingCapacity: true)
        framesWithRecognizedBody = 0
        isCollecting = false
        // A 60-frame window represents about two seconds, so start the next
        // collection early enough that completed results arrive every 15 seconds.
        nextAnalysisDate = date.addingTimeInterval(analysisInterval - classificationWindowDuration)
        publish(result)
    }

    private func detectPose(in pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> [PosePoint] {
        let request = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation)

        do {
            try handler.perform([request])
            guard let observation = request.results?.first else {
                return Array(repeating: .zero, count: Self.keypoints.count)
            }
            let recognized = try observation.recognizedPoints(.all)
            return Self.keypoints.map { keypoint in
                guard let point = recognized[keypoint], point.confidence > 0 else { return .zero }
                return PosePoint(
                    x: Float(point.location.x),
                    y: Float(point.location.y),
                    confidence: point.confidence
                )
            }
        } catch {
            return Array(repeating: .zero, count: Self.keypoints.count)
        }
    }

    private func classify(_ frames: [[PosePoint]]) -> StudyFocusStatus {
        guard let model else { return .unavailable }

        do {
            let poses = try MLMultiArray(shape: [60, 3, 18], dataType: .float32)
            for (frameIndex, frame) in frames.enumerated() {
                for (jointIndex, point) in frame.enumerated() {
                    poses[[NSNumber(value: frameIndex), 0, NSNumber(value: jointIndex)]] = NSNumber(value: point.x)
                    poses[[NSNumber(value: frameIndex), 1, NSNumber(value: jointIndex)]] = NSNumber(value: point.y)
                    poses[[NSNumber(value: frameIndex), 2, NSNumber(value: jointIndex)]] = NSNumber(value: point.confidence)
                }
            }

            let input = try MLDictionaryFeatureProvider(dictionary: ["poses": MLFeatureValue(multiArray: poses)])
            let prediction = try model.prediction(from: input)
            let label = prediction.featureValue(for: "label")?.stringValue ?? "uncertain"
            let probabilities = prediction.featureValue(for: "labelProbabilities")?.dictionaryValue
            let confidence = (probabilities?[label] as? NSNumber)?.floatValue ?? 0

            guard confidence >= confidenceThreshold else { return .uncertain }
            switch label {
            case "studying_still": return .studyingStill
            case "studying_moving": return .studyingMoving
            case "away": return .away
            default: return .uncertain
            }
        } catch {
            return .error("モデルの推論に失敗しました。")
        }
    }

    private func publish(_ newStatus: StudyFocusStatus) {
        DispatchQueue.main.async { [weak self] in
            self?.status = newStatus
        }
    }
}

private struct PosePoint {
    static let zero = PosePoint(x: 0, y: 0, confidence: 0)

    let x: Float
    let y: Float
    let confidence: Float
}

struct StudyFocusStatusBadge: View {
    @ObservedObject var analyzer: StudyFocusAnalyzer

    private var tint: Color {
        switch analyzer.status {
        case .studyingStill: .green
        case .studyingMoving: .blue
        case .away: .orange
        case .uncertain: .gray
        case .unavailable, .error: .red
        case .idle, .collecting: .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(analyzer.status.title, systemImage: analyzer.status.systemImage)
                .font(.caption.weight(.semibold))
                .lineLimit(1)

            if let errorDetail = analyzer.status.errorDetail {
                Text(errorDetail)
                    .font(.caption2)
                    .lineLimit(2)
            }
        }
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(.black.opacity(0.58), in: Capsule())
            .overlay(Capsule().stroke(tint.opacity(0.9), lineWidth: 1))
            .accessibilityLabel("AIによる状態: \(analyzer.status.title)")
    }
}

/// Adapts WebRTC's local camera track to the same on-device analyzer.
final class StudyFocusVideoRenderer: NSObject, RTCVideoRenderer {
    private let analyzer: StudyFocusAnalyzer

    init(analyzer: StudyFocusAnalyzer) {
        self.analyzer = analyzer
    }

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame,
              let pixelBuffer = (frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer else {
            return
        }

        let orientation: CGImagePropertyOrientation
        switch frame.rotation {
        case ._0: orientation = .right
        case ._90: orientation = .down
        case ._180: orientation = .left
        case ._270: orientation = .up
        @unknown default: orientation = .right
        }
        analyzer.consume(pixelBuffer: pixelBuffer, orientation: orientation)
    }
}
