import AVFoundation
import OsuDroidCore
import QuartzCore
import SpriteKit
import SwiftUI
import UIKit

struct GameplayOptions {
    let aimAssist: Bool
    let timingAssist: Bool
    let motionBlur: Bool
    let timingOffset: Double
    let songSpeed: Double

    var isAssisted: Bool { aimAssist || timingAssist }
    var aimingScale: CGFloat { aimAssist ? 1.30 : 1 }
    var extraTiming: Double { timingAssist ? 45 : 0 }
}

struct PlaySession: Identifiable {
    let id = UUID()
    let header: IosBeatmapHeader
    let player: AVAudioPlayer
    let options: GameplayOptions
    let skin: SkinTextures?
}

private struct PlayResults {
    let score: Int
    let maxCombo: Int
    let great: Int
    let good: Int
    let meh: Int
    let misses: Int
    let assisted: Bool

    var accuracy: Double {
        let count = great + good + meh + misses
        return count == 0 ? 1 : Double(great * 6 + good * 2 + meh) / Double(count * 6)
    }
}

struct PlaySessionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var scene: PlayfieldScene
    @State private var results: PlayResults?

    init(session: PlaySession) {
        _scene = State(initialValue: PlayfieldScene(session: session))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            SpriteView(scene: scene, preferredFramesPerSecond: 120)
            if let results {
                Color.black.opacity(0.78)
                VStack(spacing: 16) {
                    Text("Resultados").font(.title2.bold())
                    Text(results.score.formatted()).font(.largeTitle.monospacedDigit().bold())
                    Text(results.accuracy.formatted(.percent.precision(.fractionLength(2))) + " de precisión")
                    Text("Combo máximo \(results.maxCombo)×")
                    Text("300: \(results.great)   100: \(results.good)   50: \(results.meh)   Fallos: \(results.misses)")
                        .font(.subheadline.monospacedDigit())
                        .multilineTextAlignment(.center)
                    if results.assisted {
                        Text("Partida asistida").foregroundStyle(.secondary)
                    }
                    Button("Volver al mapa") { dismiss() }.buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
                .foregroundStyle(.white)
            }

            Button("Salir") { dismiss() }
                .buttonStyle(.bordered)
                .tint(.white)
                .padding(8)
        }
        .onAppear { scene.onFinish = { results = $0 } }
        .onDisappear {
            scene.onFinish = nil
            scene.stop()
        }
        .onChange(of: scenePhase) {
            if scenePhase != .active { dismiss() }
        }
    }
}

@MainActor
private final class PlayfieldScene: SKScene {
    private enum Result: Int, Hashable {
        case miss = 0, meh = 50, good = 100, great = 300

        var color: UIColor {
            switch self {
            case .miss: return .systemRed
            case .meh: return .systemOrange
            case .good: return .systemGreen
            case .great: return .systemTeal
            }
        }
    }

    private let session: PlaySession
    private let hitCircles = SKNode()
    private let feedback = SKNode()
    private let hud = SKLabelNode(fontNamed: "Menlo-Bold")
    private let message = SKLabelNode(fontNamed: "Menlo-Bold")
    private final class TrackedObject {
        var checkpoints = 0
        var hits = 0
        var tailHit = false
        var touch: ObjectIdentifier?
        var angle: Double?
        var rotation = 0.0
        var turns = 0
    }

    private var visuals: [Int: SKNode] = [:]
    private var tracking: [Int: TrackedObject] = [:]
    private var touchesOnField: [ObjectIdentifier: CGPoint] = [:]
    private var nextHead = 0
    private var nextVisible = 0
    private var combo = 0
    private var score = 0
    private var maxCombo = 0
    private var counts: [Result: Int] = [:]
    var onFinish: ((PlayResults) -> Void)?
    private var audioStart: CFTimeInterval?
    private var finishedAt: Double?

    private var notes: [IosBeatmapObject] { session.header.objects }
    private var skin: SkinTextures { session.skin ?? SkinTextures(bundled: true) }
    private var radius: CGFloat { CGFloat(session.header.circleRadius) }
    private var tapRadius: CGFloat { radius * session.options.aimingScale }
    private var timingLimit: Double { session.header.mehWindow + session.options.extraTiming }
    private var fieldScale: CGFloat {
        max(0.01, min((size.width - 24) / (512 + 2 * radius), (size.height - 104) / (384 + 2 * radius)))
    }

    init(session: PlaySession) {
        self.session = session
        super.init(size: CGSize(width: 640, height: 600))
        scaleMode = .resizeFill
    }

    required init?(coder: NSCoder) { return nil }

    override func didMove(to view: SKView) {
        guard hitCircles.parent == nil else { return }
        view.isMultipleTouchEnabled = true
        backgroundColor = UIColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 1)
        addChild(hitCircles)
        addChild(feedback)
        addChild(hud)
        addChild(message)
        hud.fontSize = 13
        hud.zPosition = 20
        message.zPosition = 20
        message.fontSize = 16
        updateHUD()
        positionLayers()

        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback)
            try audio.setActive(true)
            let player = session.player
            player.enableRate = true
            player.rate = Float(session.options.songSpeed)
            player.prepareToPlay()
            let firstTime = notes.first?.time ?? 0
            let leadIn = max(session.header.audioLeadIn, session.header.preempt - firstTime + 100 - session.options.timingOffset)
            let delay = max(0.15, leadIn / (1000 * session.options.songSpeed))
            let deviceStart = player.deviceCurrentTime + delay
            let hostStart = CACurrentMediaTime() + delay
            guard player.play(atTime: deviceStart) else {
                stop()
                message.text = "Error al iniciar el audio"
                return
            }
            audioStart = hostStart
        } catch {
            stop()
            message.text = "Error al iniciar el audio"
        }
    }

    override func didChangeSize(_ oldSize: CGSize) {
        positionLayers()
    }

    private func positionLayers() {
        let scale = fieldScale
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        for layer in [hitCircles, feedback] {
            layer.setScale(scale)
            layer.position = CGPoint(x: center.x - 256 * scale, y: center.y + 192 * scale)
        }
        hud.position = CGPoint(x: size.width / 2, y: size.height - 60)
        message.position = center
    }

    private func now() -> Double? {
        guard let audioStart else { return nil }
        let elapsed = CACurrentMediaTime() - audioStart
        let player = session.player
        let playbackTime = elapsed >= 0 && player.isPlaying ? player.currentTime : elapsed * session.options.songSpeed
        return playbackTime * 1000 - session.options.timingOffset
    }

    override func update(_ currentTime: TimeInterval) {
        guard let time = now() else { return }
        let preempt = session.header.preempt
        while nextVisible < notes.count, notes[nextVisible].time - preempt <= time {
            if nextVisible >= nextHead { show(index: nextVisible) }
            nextVisible += 1
        }
        advanceHeads(to: time)
        updateTracking(to: time)

        if nextHead == notes.count && tracking.isEmpty {
            if finishedAt == nil { finishedAt = time + 400 }
            if let finishedAt, time >= finishedAt {
                stop()
                onFinish?(PlayResults(
                    score: score, maxCombo: maxCombo, great: counts[.great, default: 0],
                    good: counts[.good, default: 0], meh: counts[.meh, default: 0],
                    misses: counts[.miss, default: 0], assisted: session.options.isAssisted
                ))
            }
            return
        }

        for (index, visual) in visuals where tracking[index] == nil {
            let remaining = notes[index].time - time
            let progress = max(0, min(1, remaining / preempt))
            visual.alpha = CGFloat(min(1, (1 - progress) * preempt / 400))
            visual.childNode(withName: "approach")?.setScale(CGFloat(1 + 2 * progress))
            if let trail = visual.childNode(withName: "approachTrail") {
                let previous = min(1, max(0, (remaining + 42) / preempt))
                trail.setScale(CGFloat(1 + 2 * previous))
                trail.alpha = remaining > 0 ? 0.22 : 0
            }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let time = now() else { return }
        remember(touches)
        advanceHeads(to: time)
        var candidates = touches.map { $0.location(in: hitCircles) }
        while nextHead < notes.count && !candidates.isEmpty {
            let index = nextHead
            let note = notes[index]
            guard note.spinner == nil else { break }
            let timingError = abs(note.time - time)
            guard timingError <= timingLimit else { break }

            let center = origin(note)
            guard let match = candidates.indices.min(by: {
                distance(candidates[$0], center) < distance(candidates[$1], center)
            }), distance(candidates[match], center) <= tapRadius else { break }
            candidates.remove(at: match)
            nextHead += 1

            if note.slider != nil {
                beginTracking(index, hitHead: true)
            } else {
                let result: Result
                if timingError <= session.header.greatWindow { result = .great }
                else if timingError <= session.header.okWindow { result = .good }
                else { result = .meh }
                register(index, result: result)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        remember(touches)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { touchesOnField.removeValue(forKey: ObjectIdentifier(touch)) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesEnded(touches, with: event)
    }

    private func remember(_ touches: Set<UITouch>) {
        for touch in touches { touchesOnField[ObjectIdentifier(touch)] = touch.location(in: hitCircles) }
    }

    private func origin(_ note: IosBeatmapObject) -> CGPoint {
        note.spinner == nil ? CGPoint(x: CGFloat(note.x), y: -CGFloat(note.y)) : CGPoint(x: 256, y: -192)
    }

    private func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat {
        hypot(first.x - second.x, first.y - second.y)
    }

    private func advanceHeads(to time: Double) {
        while nextHead < notes.count {
            let index = nextHead
            let note = notes[index]
            if note.spinner != nil {
                guard time >= note.time else { return }
                nextHead += 1
                beginTracking(index, hitHead: false)
            } else {
                let headWindow = min(note.slider?.duration ?? timingLimit, timingLimit)
                guard time > note.time + headWindow else { return }
                nextHead += 1
                if note.slider != nil {
                    beginTracking(index, hitHead: false)
                } else {
                    register(index, result: .miss)
                }
            }
        }
    }

    private func beginTracking(_ index: Int, hitHead: Bool) {
        if visuals[index] == nil { show(index: index) }
        let state = TrackedObject()
        tracking[index] = state
        visuals[index]?.alpha = 1
        visuals[index]?.childNode(withName: "approach")?.isHidden = true
        visuals[index]?.childNode(withName: "approachTrail")?.isHidden = true
        visuals[index]?.childNode(withName: "comboNumber")?.isHidden = true

        if notes[index].slider != nil {
            if hitHead {
                state.hits = 1
                addSliderPart(30, hit: true)
            } else {
                addSliderPart(30, hit: false)
            }
        }
    }

    private func updateTracking(to time: Double) {
        for index in tracking.keys.sorted() {
            guard let state = tracking[index] else { continue }
            let note = notes[index]
            let elapsed = time - note.time
            if let slider = note.slider {
                updateSlider(index, slider, state, elapsed: elapsed)
            } else if let spinner = note.spinner {
                updateSpinner(index, spinner, state, elapsed: elapsed)
            }
        }
    }

    private func updateSlider(_ index: Int, _ slider: IosSlider, _ state: TrackedObject, elapsed: Double) {
        guard elapsed >= 0 else { return }
        let note = notes[index]
        let center = origin(note)
        let point = slider.pointAt(elapsed: elapsed)
        let relative = CGPoint(x: CGFloat(point.x), y: -CGFloat(point.y))
        let position = CGPoint(x: center.x + relative.x, y: center.y + relative.y)
        let following = touchesOnField.values.contains { distance($0, position) <= tapRadius * 2.4 }
        if let ball = visuals[index]?.childNode(withName: "sliderBall") {
            ball.isHidden = false
            ball.position = relative
            ball.setScale(following ? 1.12 : 0.85)
            ball.alpha = following ? 1 : 0.75
        }

        let checkpoints = slider.checkpoints
        while state.checkpoints < checkpoints.count, checkpoints[state.checkpoints].time <= elapsed {
            let checkpoint = checkpoints[state.checkpoints]
            let marker = slider.pointAt(elapsed: checkpoint.time)
            let location = CGPoint(x: center.x + CGFloat(marker.x), y: center.y - CGFloat(marker.y))
            let hit = touchesOnField.values.contains { distance($0, location) <= tapRadius * 2.4 }
            if hit { state.hits += 1 }
            if checkpoint.kind == 0 {
                state.tailHit = hit
                if !hit { combo = 0 }
            } else {
                addSliderPart(Int(checkpoint.kind), hit: hit)
            }
            state.checkpoints += 1
        }

        guard elapsed >= slider.duration else { return }
        let total = checkpoints.count + 1
        let result: Result
        if state.hits == total { result = .great }
        else if state.hits >= total / 2 { result = .good }
        else if state.hits > 0 { result = .meh }
        else { result = .miss }
        tracking.removeValue(forKey: index)
        register(index, result: result, at: position, incrementCombo: state.tailHit)
    }

    private func addSliderPart(_ amount: Int, hit: Bool) {
        if hit {
            score += amount
            combo += 1
        } else {
            combo = 0
        }
        updateHUD()
    }

    private func updateSpinner(_ index: Int, _ spinner: IosSpinner, _ state: TrackedObject, elapsed: Double) {
        let center = origin(notes[index])
        if let touch = state.touch, touchesOnField[touch] == nil {
            state.touch = nil
            state.angle = nil
        }
        if state.touch == nil {
            state.touch = touchesOnField.first { distance($0.value, center) >= 15 }?.key
        }
        if let id = state.touch, let position = touchesOnField[id] {
            if distance(position, center) >= 15 {
                let angle = atan2(Double(position.y - center.y), Double(position.x - center.x))
                if let previous = state.angle {
                    var change = angle - previous
                    if change > .pi { change -= .pi * 2 }
                    if change < -.pi { change += .pi * 2 }
                    state.rotation += change
                }
                state.angle = angle
            } else {
                state.angle = nil
            }
        }
        let turns = abs(state.rotation / (.pi * 2))
        let whole = Int(turns)
        while state.turns < whole {
            state.turns += 1
            score += Double(state.turns) >= spinner.requiredTurns ? 1_000 : 100
            updateHUD()
        }
        if let wheel = visuals[index]?.childNode(withName: "spinner") {
            wheel.zRotation = CGFloat(state.rotation)
        }
        if let meter = visuals[index]?.childNode(withName: "spinnerMeter") as? SKLabelNode {
            meter.text = "\(Int(min(1, turns / spinner.requiredTurns) * 100))%"
        }

        guard elapsed >= spinner.duration else { return }
        let progress = spinner.duration < 50 ? 1 : turns / spinner.requiredTurns
        let result: Result
        if progress >= 1 { result = .great }
        else if progress > 0.95 { result = .good }
        else if progress > 0.90 { result = .meh }
        else { result = .miss }
        tracking.removeValue(forKey: index)
        register(index, result: result)
    }

    private func show(index: Int) {
        let note = notes[index]
        let visual = SKNode()
        visual.position = origin(note)
        visual.zPosition = -CGFloat(index)
        if note.spinner != nil {
            let wheel = SKShapeNode(circleOfRadius: 88)
            wheel.name = "spinner"
            wheel.strokeColor = .systemTeal
            wheel.lineWidth = 5
            let mark = SKShapeNode(circleOfRadius: 7)
            mark.position = CGPoint(x: 0, y: 88)
            mark.fillColor = .white
            wheel.addChild(mark)
            visual.addChild(wheel)
            let meter = SKLabelNode(text: "Girá")
            meter.name = "spinnerMeter"
            meter.fontName = "AvenirNext-Bold"
            meter.verticalAlignmentMode = .center
            meter.fontSize = 23
            visual.addChild(meter)
        } else {
            if let slider = note.slider {
                let path = CGMutablePath()
                for (i, point) in slider.vertices.enumerated() {
                    let coordinate = CGPoint(x: CGFloat(point.x), y: -CGFloat(point.y))
                    if i == 0 { path.move(to: coordinate) }
                    else { path.addLine(to: coordinate) }
                }
                let border = SKShapeNode(path: path)
                border.strokeColor = .white
                border.lineWidth = radius * 1.95
                border.lineCap = .round
                border.lineJoin = .round
                border.zPosition = -2
                visual.addChild(border)
                let track = SKShapeNode(path: path)
                track.strokeColor = UIColor(red: 0.10, green: 0.28, blue: 0.32, alpha: 1)
                track.lineWidth = radius * 1.75
                track.lineCap = .round
                track.lineJoin = .round
                track.zPosition = -1
                visual.addChild(track)

                let ball = circleNode(texture: nil, filled: true)
                ball.name = "sliderBall"
                ball.isHidden = true
                ball.zPosition = 3
                visual.addChild(ball)
            }

            visual.addChild(circleNode(texture: skin..hitCircle, filled: true))
            if let overlay = session.skin?.hitCircleOverlay {
                let decoration = circleNode(texture: overlay, filled: false)
                decoration.zPosition = 0.5
                visual.addChild(decoration)
            }
            let number = comboNode(Int(note.comboNumber))
            number.name = "comboNumber"
            number.zPosition = 1
            visual.addChild(number)

            let approach = circleNode(texture: session.skin?.approachCircle, filled: false)
            approach.name = "approach"
            approach.zPosition = 2
            visual.addChild(approach)

            if session.options.motionBlur {
                let trail = circleNode(texture: session.skin?.approachCircle, filled: false)
                trail.name = "approachTrail"
                trail.zPosition = 1.5
                trail.alpha = 0
                visual.addChild(trail)
            }
        }
        hitCircles.addChild(visual)
        visuals[index] = visual
    }

    private func circleNode(texture: SKTexture?, filled: Bool) -> SKNode {
        if let texture {
            return SKSpriteNode(texture: texture, size: CGSize(width: radius * 2, height: radius * 2))
        }
        let shape = SKShapeNode(circleOfRadius: radius)
        shape.strokeColor = filled ? .white : .systemTeal
        shape.lineWidth = filled ? 2.5 : 2
        if filled {
            shape.fillColor = UIColor(red: 0.12, green: 0.50, blue: 0.56, alpha: 0.9)
        }
        return shape
    }

    private func comboNode(_ value: Int) -> SKNode {
        let text = String(value)
        let digits = text.compactMap { session.skin?.digits[String($0)] }
        if digits.count == text.count {
            let group = SKNode()
            let spacing = min(radius * 0.55, radius * 1.6 / CGFloat(digits.count))
            for (index, texture) in digits.enumerated() {
                let digit = SKSpriteNode(texture: texture)
                let size = texture.size()
                let aspect = size.width / max(1, size.height)
                digit.size = CGSize(width: min(spacing, radius * aspect), height: min(radius, spacing / max(0.1, aspect)))
                digit.position.x = (CGFloat(index) - CGFloat(digits.count - 1) / 2) * spacing
                group.addChild(digit)
            }
            return group
        }
        let label = SKLabelNode(text: text)
        label.fontName = "AvenirNext-DemiBold"
        label.fontSize = radius
        label.verticalAlignmentMode = .center
        return label
    }

    private func register(_ index: Int, result: Result, at position: CGPoint? = nil, incrementCombo: Bool = true) {
        visuals.removeValue(forKey: index)?.removeFromParent()

        if result == .miss {
            combo = 0
        } else {
            let bonus = Double(result.rawValue * combo) * session.header.scoreMultiplier / 25
            score += max(0, result.rawValue + Int(bonus))
            if incrementCombo { combo += 1 }
        }
        counts[result, default: 0] += 1
        updateHUD()

        let note = notes[index]
        let indicator: SKNode
        if let image = session.skin?.results[result.rawValue] {
            let size = image.size()
            indicator = SKSpriteNode(texture: image, size: CGSize(width: radius * 2, height: radius * 2 * size.height / max(1, size.width)))
        } else {
            let label = SKLabelNode(text: result == .miss ? "Miss" : String(result.rawValue))
            label.fontName = "AvenirNext-Bold"
            label.fontSize = 25
            label.fontColor = result.color
            indicator = label
        }
        indicator.position = position ?? origin(note)
        indicator.zPosition = 20
        feedback.addChild(indicator)
        indicator.run(.sequence([.fadeOut(withDuration: 0.35), .removeFromParent()]))
    }

    private func updateHUD() {
        maxCombo = max(maxCombo, combo)
        let assisted = session.options.isAssisted ? " · Ayuda" : ""
        hud.text = "Puntos \(score)   Combo \(combo)×\(assisted)"
    }

    func stop() {
        audioStart = nil
        session.player.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
