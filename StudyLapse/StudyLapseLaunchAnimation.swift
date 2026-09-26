import UIKit
import QuartzCore
import SwiftUI

// MARK: - StudyLapse Apple-reference animation (Core Animation native)
//
// This version intentionally removes all custom pen-pressure / tip-width pulses.
// The line width is constant. The final-e effect is ONLY the tiny path settle/morph
// derived from the supplied Apple hello Lottie JSON.
//
// Animation engine:
// - CAShapeLayer
// - CAKeyframeAnimation for strokeStart / strokeEnd / opacity
// - CAKeyframeAnimation for the final-e path settle
// - CAAnimationGroup for synchronized playback
// - No CADisplayLink-driven per-frame mutation

public enum StudyLapsePlaybackMode: Equatable {
    /// Reproduce the full Apple-like 0...720 frame cycle, including the left-to-right erase.
    case fullCycle
    /// Draw the word, perform the final-e settle, then hold. Best for splash -> app transition.
    case drawAndHold
}

public struct StudyLapseCoreAnimationConfiguration: Equatable {
    /// 1.0 = reference timing. Lower values are slower.
    public var speed: Double
    /// Constant stroke width. No pen-pressure width modulation is applied.
    public var lineWidth: CGFloat
    public var crossbarWidthMultiplier: CGFloat
    public var scale: CGFloat
    public var mode: StudyLapsePlaybackMode
    public var loops: Bool
    public var endpointSettle: Bool

    public init(
        speed: Double = 1.0,
        lineWidth: CGFloat = 17,
        crossbarWidthMultiplier: CGFloat = 0.94,
        scale: CGFloat = 0.88,
        mode: StudyLapsePlaybackMode = .drawAndHold,
        loops: Bool = false,
        endpointSettle: Bool = true
    ) {
        self.speed = max(0.05, speed)
        self.lineWidth = max(0.1, lineWidth)
        self.crossbarWidthMultiplier = max(0.65, min(1.15, crossbarWidthMultiplier))
        self.scale = max(0.05, scale)
        self.mode = mode
        self.loops = loops
        self.endpointSettle = endpointSettle
    }
}
public final class StudyLapseCoreAnimationView: UIView, CAAnimationDelegate {
    private let leadLayer = CAShapeLayer()
    private let tailLayer = CAShapeLayer()
    private let crossLayer = CAShapeLayer()

    private var lastBounds: CGRect = .null
    private var currentRunID = UUID()

    public var configuration = StudyLapseCoreAnimationConfiguration() {
        didSet { setNeedsLayout() }
    }

    public var strokeColor: UIColor = .black {
        didSet {
            [leadLayer, tailLayer, crossLayer].forEach { $0.strokeColor = strokeColor.cgColor }
        }
    }

    /// Fires when the word + t crossbar + final-e settle are visually complete.
    /// This is the ideal hook for the splash -> main-screen transition.
    public var onWordmarkReady: (() -> Void)?

    /// Fires when the selected playback mode ends.
    public var onPlaybackFinished: (() -> Void)?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        configureLayers()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureLayers()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if lastBounds != bounds {
            lastBounds = bounds
            updateGeometry()
        }
    }

    private func configureLayers() {
        backgroundColor = .clear
        for shape in [leadLayer, tailLayer, crossLayer] {
            shape.fillColor = UIColor.clear.cgColor
            shape.strokeColor = strokeColor.cgColor
            shape.lineCap = .round
            shape.lineJoin = .round
            shape.contentsScale = UIScreen.main.scale
            layer.addSublayer(shape)
        }
    }

    private func updateGeometry() {
        var t = StudyLapseGeometry.transform(in: bounds, scaleMultiplier: configuration.scale)
        leadLayer.path = StudyLapseGeometry.lead.copy(using: &t)
        tailLayer.path = StudyLapseGeometry.tail(settle: configuration.endpointSettle ? 1 : 0).copy(using: &t)
        crossLayer.path = StudyLapseGeometry.cross.copy(using: &t)

        let geometryScale = StudyLapseGeometry.scale(in: bounds, scaleMultiplier: configuration.scale)
        leadLayer.lineWidth = configuration.lineWidth * geometryScale
        tailLayer.lineWidth = configuration.lineWidth * geometryScale
        crossLayer.lineWidth = configuration.lineWidth * configuration.crossbarWidthMultiplier * geometryScale
    }

    public func stop() {
        currentRunID = UUID()
        for shape in [leadLayer, tailLayer, crossLayer] {
            shape.removeAllAnimations()
        }
        applyModelState(frame: 0)
    }

    public func play() {
        layoutIfNeeded()
        guard bounds.width > 0, bounds.height > 0 else { return }

        currentRunID = UUID()
        let runID = currentRunID
        for shape in [leadLayer, tailLayer, crossLayer] { shape.removeAllAnimations() }

        updateGeometry()
        let endFrame: Double = configuration.mode == .fullCycle ? Motion.compEndFrame : Motion.readyFrame
        let duration = (endFrame / Motion.fps) / configuration.speed

        // Set model layers to the selected final state first; animations render over it.
        applyModelState(frame: endFrame)

        addTimelineAnimation(
            to: leadLayer,
            segment: .lead,
            endFrame: endFrame,
            duration: duration,
            key: "studyLapse.timeline.lead"
        )
        addTimelineAnimation(
            to: tailLayer,
            segment: .tail,
            endFrame: endFrame,
            duration: duration,
            key: "studyLapse.timeline.tail"
        )
        addTimelineAnimation(
            to: crossLayer,
            segment: .cross,
            endFrame: endFrame,
            duration: duration,
            key: "studyLapse.timeline.cross"
        )

        if configuration.endpointSettle {
            addTailPathSettle(endFrame: endFrame, duration: duration)
        }

        let readyDelay = (Motion.readyFrame / Motion.fps) / configuration.speed
        DispatchQueue.main.asyncAfter(deadline: .now() + readyDelay) { [weak self] in
            guard let self, self.currentRunID == runID else { return }
            self.onWordmarkReady?()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.currentRunID == runID else { return }
            self.onPlaybackFinished?()
            if self.configuration.loops {
                self.play()
            }
        }
    }

    private enum Segment { case lead, tail, cross }

    private func addTimelineAnimation(
        to shape: CAShapeLayer,
        segment: Segment,
        endFrame: Double,
        duration: CFTimeInterval,
        key: String
    ) {
        let sampleStep = 2
        let maxFrame = Int(endFrame.rounded(.down))
        var keyTimes: [NSNumber] = []
        var starts: [NSNumber] = []
        var ends: [NSNumber] = []
        var opacities: [NSNumber] = []

        var frame = 0
        while frame <= maxFrame {
            appendSample(
                frame: Double(frame),
                endFrame: endFrame,
                segment: segment,
                keyTimes: &keyTimes,
                starts: &starts,
                ends: &ends,
                opacities: &opacities
            )
            frame += sampleStep
        }
        if maxFrame % sampleStep != 0 {
            appendSample(
                frame: endFrame,
                endFrame: endFrame,
                segment: segment,
                keyTimes: &keyTimes,
                starts: &starts,
                ends: &ends,
                opacities: &opacities
            )
        }

        let strokeStart = CAKeyframeAnimation(keyPath: "strokeStart")
        strokeStart.values = starts
        strokeStart.keyTimes = keyTimes
        strokeStart.calculationMode = .linear

        let strokeEnd = CAKeyframeAnimation(keyPath: "strokeEnd")
        strokeEnd.values = ends
        strokeEnd.keyTimes = keyTimes
        strokeEnd.calculationMode = .linear

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = opacities
        opacity.keyTimes = keyTimes
        opacity.calculationMode = .discrete

        let group = CAAnimationGroup()
        group.animations = [strokeStart, strokeEnd, opacity]
        group.duration = duration
        group.fillMode = .both
        group.isRemovedOnCompletion = false
        shape.add(group, forKey: key)
    }

    private func appendSample(
        frame: Double,
        endFrame: Double,
        segment: Segment,
        keyTimes: inout [NSNumber],
        starts: inout [NSNumber],
        ends: inout [NSNumber],
        opacities: inout [NSNumber]
    ) {
        let state = Motion.state(frame: frame)
        let range = localRange(for: segment, frame: frame, state: state)
        let normalized = endFrame <= 0 ? 0 : min(1, max(0, frame / endFrame))
        keyTimes.append(NSNumber(value: normalized))
        starts.append(NSNumber(value: range.start))
        ends.append(NSNumber(value: range.end))
        opacities.append(NSNumber(value: range.visible ? 1.0 : 0.0))
    }

    private func localRange(for segment: Segment, frame: Double, state: Motion.State) -> (start: Double, end: Double, visible: Bool) {
        let segmentStart: Double
        let segmentEnd: Double

        if frame < Motion.eraseStartFrame {
            switch segment {
            case .lead:
                segmentStart = 0
                segmentEnd = StudyLapseGeometry.drawLeadEndWeight
            case .tail:
                segmentStart = StudyLapseGeometry.drawLeadEndWeight
                segmentEnd = StudyLapseGeometry.drawWordEndWeight
            case .cross:
                segmentStart = StudyLapseGeometry.drawWordEndWeight
                segmentEnd = 1
            }
        } else {
            // Erase ordering keeps the t crossbar from lingering alone at the end.
            switch segment {
            case .lead:
                segmentStart = 0
                segmentEnd = StudyLapseGeometry.eraseLeadEndWeight
            case .cross:
                segmentStart = StudyLapseGeometry.eraseLeadEndWeight
                segmentEnd = StudyLapseGeometry.eraseCrossEndWeight
            case .tail:
                segmentStart = StudyLapseGeometry.eraseCrossEndWeight
                segmentEnd = 1
            }
        }

        return Self.localRange(
            globalStart: state.trimStart,
            globalEnd: state.trimEnd,
            segmentStart: segmentStart,
            segmentEnd: segmentEnd
        )
    }

    private func addTailPathSettle(endFrame: Double, duration: CFTimeInterval) {
        guard endFrame > Motion.drawCompleteFrame else { return }
        var t0 = StudyLapseGeometry.transform(in: bounds, scaleMultiplier: configuration.scale)
        var t1 = t0
        guard let startPath = StudyLapseGeometry.tail(settle: 0).copy(using: &t0),
              let endPath = StudyLapseGeometry.tail(settle: 1).copy(using: &t1) else { return }

        let settleEnd = min(Motion.readyFrame, endFrame)
        let pathAnim = CAKeyframeAnimation(keyPath: "path")
        pathAnim.values = [startPath, startPath, endPath, endPath]
        pathAnim.keyTimes = [
            0,
            NSNumber(value: Motion.drawCompleteFrame / endFrame),
            NSNumber(value: settleEnd / endFrame),
            1
        ]
        pathAnim.timingFunctions = [
            CAMediaTimingFunction(name: .linear),
            CAMediaTimingFunction(controlPoints: 0.281, 0.613, 0.596, 1.0),
            CAMediaTimingFunction(name: .linear)
        ]
        pathAnim.duration = duration
        pathAnim.fillMode = .both
        pathAnim.isRemovedOnCompletion = false
        tailLayer.add(pathAnim, forKey: "studyLapse.finalESettle")
    }

    private func applyModelState(frame: Double) {
        let state = Motion.state(frame: frame)
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for (layer, segment) in [(leadLayer, Segment.lead), (tailLayer, Segment.tail), (crossLayer, Segment.cross)] {
            let r = localRange(for: segment, frame: frame, state: state)
            layer.strokeStart = CGFloat(r.start)
            layer.strokeEnd = CGFloat(r.end)
            layer.opacity = r.visible ? 1 : 0
        }

        CATransaction.commit()
    }

    private static func localRange(
        globalStart: Double,
        globalEnd: Double,
        segmentStart: Double,
        segmentEnd: Double
    ) -> (start: Double, end: Double, visible: Bool) {
        let length = max(0.000001, segmentEnd - segmentStart)
        let localStart = clamp((globalStart - segmentStart) / length)
        let localEnd = clamp((globalEnd - segmentStart) / length)
        return (localStart, localEnd, localEnd - localStart > 0.00001)
    }

    private static func clamp(_ x: Double) -> Double { max(0, min(1, x)) }
}

// MARK: - Apple hello reference motion evaluator

private enum Motion {
    static let fps: Double = 120
    static let compEndFrame: Double = 720
    static let drawCompleteFrame: Double = 300
    static let readyFrame: Double = 373
    static let eraseStartFrame: Double = 499
    static let eraseCompleteFrame: Double = 690

    struct State {
        var trimStart: Double
        var trimEnd: Double
    }

    private static let trimEndEase = UnitBezier(0.302, 0.14, 0.665, 1.0)
    private static let trimStartLeadEase = UnitBezier(0.053, 0.0, 0.833, 1.0)
    private static let trimStartEraseEase = UnitBezier(0.477, 0.0, 0.729, 1.0)

    static func state(frame f: Double) -> State {
        State(trimStart: trimStart(frame: f), trimEnd: trimEnd(frame: f))
    }

    private static func trimEnd(frame f: Double) -> Double {
        if f <= 25 { return 0 }
        if f >= 300 { return 1 }
        let u = (f - 25) / (300 - 25)
        return trimEndEase.solve(u)
    }

    private static func trimStart(frame f: Double) -> Double {
        if f <= 25 { return 0 }
        if f < 300 {
            let u = (f - 25) / (300 - 25)
            return 0.01 * trimStartLeadEase.solve(u)
        }
        if f <= 499 { return 0.01 }
        if f < 690 {
            let u = (f - 499) / (690 - 499)
            return 0.01 + 0.99 * trimStartEraseEase.solve(u)
        }
        return 1
    }
}

private struct UnitBezier {
    let x1: Double, y1: Double, x2: Double, y2: Double
    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2
    }

    func solve(_ x: Double) -> Double {
        let target = max(0, min(1, x))
        var t = target
        for _ in 0..<8 {
            let xAtT = cubic(t, 0, x1, x2, 1)
            let d = cubicDerivative(t, 0, x1, x2, 1)
            if abs(d) < 1e-7 { break }
            let next = t - (xAtT - target) / d
            if next < 0 || next > 1 { break }
            t = next
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<20 {
            let xAtT = cubic(t, 0, x1, x2, 1)
            if abs(xAtT - target) < 1e-7 { break }
            if xAtT < target { lo = t } else { hi = t }
            t = (lo + hi) * 0.5
        }
        return cubic(t, 0, y1, y2, 1)
    }

    private func cubic(_ t: Double, _ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double) -> Double {
        let u = 1 - t
        return u*u*u*p0 + 3*u*u*t*p1 + 3*u*t*t*p2 + t*t*t*p3
    }

    private func cubicDerivative(_ t: Double, _ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double) -> Double {
        let u = 1 - t
        return 3*u*u*(p1-p0) + 6*u*t*(p2-p1) + 3*t*t*(p3-p2)
    }
}

// MARK: - SwiftUI wrapper

public struct StudyLapseCoreAnimationLogo: UIViewRepresentable {
    public var configuration: StudyLapseCoreAnimationConfiguration
    public var color: UIColor
    public var autoplay: Bool
    public var onWordmarkReady: (() -> Void)?

    public init(
        speed: Double = 1.0,
        lineWidth: CGFloat = 17,
        crossbarWidthMultiplier: CGFloat = 0.94,
        scale: CGFloat = 0.88,
        mode: StudyLapsePlaybackMode = .drawAndHold,
        loops: Bool = false,
        endpointSettle: Bool = true,
        color: UIColor = .black,
        autoplay: Bool = true,
        onWordmarkReady: (() -> Void)? = nil
    ) {
        self.configuration = StudyLapseCoreAnimationConfiguration(
            speed: speed,
            lineWidth: lineWidth,
            crossbarWidthMultiplier: crossbarWidthMultiplier,
            scale: scale,
            mode: mode,
            loops: loops,
            endpointSettle: endpointSettle
        )
        self.color = color
        self.autoplay = autoplay
        self.onWordmarkReady = onWordmarkReady
    }

    public func makeUIView(context: Context) -> StudyLapseCoreAnimationView {
        let view = StudyLapseCoreAnimationView()
        view.configuration = configuration
        view.strokeColor = color
        view.onWordmarkReady = onWordmarkReady
        if autoplay {
            DispatchQueue.main.async { view.play() }
        }
        return view
    }

    public func updateUIView(_ uiView: StudyLapseCoreAnimationView, context: Context) {
        uiView.configuration = configuration
        uiView.strokeColor = color
        uiView.onWordmarkReady = onWordmarkReady
    }
}

// MARK: - StudyLapse geometry

private enum StudyLapseGeometry {
    static let canvas = CGRect(x: 0, y: 0, width: 1325, height: 401)

    // DRAW timing:
    // lead -> tail = the complete StudyLapse word, then t crossbar last.
    // drawWordEndWeight is the Apple Trim-End value around reference frame 277,
    // leaving ~23 frames (277 -> 300) for the detached crossbar.
    static let drawLeadEndWeight: Double = 0.27224776943651996
    static let drawWordEndWeight: Double = 0.983248797499159

    // ERASE timing is intentionally different: lead -> t crossbar -> tail.
    // This preserves the earlier fix where the t crossbar does not remain alone
    // at the very end of the disappearance animation.
    static let eraseLeadEndWeight: Double = 0.2461891916679345
    static let eraseCrossEndWeight: Double = 0.35705343431794095

    static let lead: CGPath = SVGPathParser.parse("""
    M 244 72 C 267 38 253 22 208 38 C 159 51 95 91 69 122 C 38 153 70 154 116 164 C 151 170 171 177 182 191 C 207 223 176 253 141 276 C 108 297 51 320 36 302 C 13 280 95 232 142 209 C 196 187 256 157 280 130 C 292 116 299 96 305 91 C 290 110 263 170 250 209 C 224 281 302 240 345 190
    """)

    static let cross: CGPath = SVGPathParser.parse("""
    M 240 139 C 267 134 308 127 338 128
    """)

    private static let tailSource = """
    M 345 190 C 330 211 319 245 344 243 C 364 242 386 213 399 196 C 385 226 388 253 419 239 C 444 228 460 185 500 183 C 480 178 459 204 450 222 C 430 263 484 241 511 191 C 523 142 547 89 572 70 C 601 48 565 135 514 197 C 492 231 535 259 591 180 C 574 202 565 235 590 231 C 612 230 638 201 656 182 C 658 225 638 297 607 335 C 579 371 537 382 539 353 C 538 320 613 260 651 244 C 685 224 720 202 745 183 C 765 137 800 34 848 33 C 901 31 851 111 745 180 C 734 205 724 230 717 250 C 700 286 770 257 810 237 C 826 209 850 180 877 184 C 852 174 820 206 812 232 C 800 269 855 248 887 192 C 868 215 874 249 897 244 C 919 238 944 211 963 193 C 947 232 918 304 904 345 C 914 313 942 236 961 210 C 979 190 1004 165 1021 180 C 1046 204 1003 247 971 243 C 1008 243 1068 212 1102 169 C 1099 185 1123 211 1113 226 C 1100 250 1061 260 1074 242 C 1082 230 1101 232 1120 224 C 1140 220 1149 222 1160 215 C 1187 209 1219 186 1212 172 C 1200 150 1173 180 1163 204 C 1137 263 1224 249 1297 200
    """

    // Source hello endpoint delta is (-1.61, +1.611) in a 500-wide comp.
    // The same proportional micro-settle is applied to the final e endpoint.
    static func tail(settle: Double) -> CGPath {
        let s = CGFloat(max(0, min(1, settle)))
        let offset = CGPoint(x: -4.2665 * s, y: 4.26915 * s)
        return SVGPathParser.parse(tailSource, finalPointOffset: offset)
    }

    static func scale(in rect: CGRect, scaleMultiplier: CGFloat) -> CGFloat {
        guard rect.width > 0, rect.height > 0 else { return 0 }
        return min(rect.width / canvas.width, rect.height / canvas.height) * scaleMultiplier
    }

    static func transform(in rect: CGRect, scaleMultiplier: CGFloat) -> CGAffineTransform {
        let s = scale(in: rect, scaleMultiplier: scaleMultiplier)
        let size = CGSize(width: canvas.width * s, height: canvas.height * s)
        return CGAffineTransform.identity
            .translatedBy(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
            .scaledBy(x: s, y: s)
    }
}

private enum SVGPathParser {
    static func parse(_ source: String, finalPointOffset: CGPoint = .zero) -> CGPath {
        let tokens = tokenize(source)
        let path = CGMutablePath()
        var index = 0

        func isCommand(_ token: String) -> Bool { token.count == 1 && token.first!.isLetter }
        func number() -> CGFloat? {
            guard index < tokens.count, !isCommand(tokens[index]), let d = Double(tokens[index]) else { return nil }
            index += 1
            return CGFloat(d)
        }

        while index < tokens.count {
            let cmd = tokens[index]; index += 1
            switch cmd {
            case "M":
                guard let x = number(), let y = number() else { continue }
                path.move(to: CGPoint(x: x, y: y))
            case "C":
                while index < tokens.count, !isCommand(tokens[index]) {
                    guard let x1 = number(), let y1 = number(),
                          let x2 = number(), let y2 = number(),
                          let rawX = number(), let rawY = number() else { break }
                    let isFinalPoint = index >= tokens.count
                    let x = rawX + (isFinalPoint ? finalPointOffset.x : 0)
                    let y = rawY + (isFinalPoint ? finalPointOffset.y : 0)
                    path.addCurve(
                        to: CGPoint(x: x, y: y),
                        control1: CGPoint(x: x1, y: y1),
                        control2: CGPoint(x: x2, y: y2)
                    )
                }
            default:
                break
            }
        }
        return path
    }

    private static func tokenize(_ source: String) -> [String] {
        var result: [String] = []
        var current = ""
        func flush() { if !current.isEmpty { result.append(current); current = "" } }
        for scalar in source.unicodeScalars {
            if CharacterSet.letters.contains(scalar) {
                flush(); result.append(String(Character(scalar)))
            } else if CharacterSet.whitespacesAndNewlines.contains(scalar) || scalar.value == 44 {
                flush()
            } else if scalar.value == 45 && !current.isEmpty && !current.hasSuffix("e") && !current.hasSuffix("E") {
                flush(); current.append("-")
            } else {
                current.append(Character(scalar))
            }
        }
        flush()
        return result
    }
}
