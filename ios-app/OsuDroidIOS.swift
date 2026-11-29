import AVFoundation
import OsuDroidCore
import QuartzCore
import SpriteKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
struct OsuDroidIOS: App {
    var body: some Scene {
        WindowGroup {
            BeatmapPreview()
        }
    }
}

private struct PreviewMap: Identifiable {
    let id: String
    let header: IosBeatmapHeader

    var difficultyName: String {
        header.version.isEmpty ? id : header.version
    }
}

private enum PreviewError: LocalizedError {
    case noMaps, missingAudio, audioTooLarge, playback

    var errorDescription: String? {
        switch self {
        case .noMaps: return "Elegí una carpeta que contenga un mapa estándar .osu y su audio."
        case .missingAudio: return "No se encontró el archivo de audio indicado por el mapa."
        case .audioTooLarge: return "Esta prueba admite archivos de audio de hasta 64 MB."
        case .playback: return "No se pudo reproducir el audio de este mapa."
        }
    }
}

private struct BeatmapPreview: View {
    @State private var importing = false
    @State private var folder: URL?
    @State private var maps: [PreviewMap] = []
    @State private var selectedID: String?
    @State private var audio: AVAudioPlayer?
    @State private var game: CircleSession?
    @State private var errorMessage: String?

    private var selectedMap: PreviewMap? { maps.first { $0.id == selectedID } }

    var body: some View {
        NavigationStack {
            Form {
                Button("Abrir carpeta del mapa") { importing = true }

                if let map = selectedMap {
                    Section {
                        LabeledContent("Canción", value: map.header.title)
                        LabeledContent("Artista", value: map.header.artist)
                        Picker("Dificultad", selection: $selectedID) {
                            ForEach(maps) { map in
                                Text(map.difficultyName).tag(Optional(map.id))
                            }
                        }
                        LabeledContent("Audio", value: map.header.audioFilename)
                        LabeledContent("Ventanas de acierto (300 / 100 / 50)", value: hitWindows(map))
                    }

                    Section {
                        if map.header.supportsCirclePlay {
                            Button("Jugar") { startGame(map) }
                        } else {
                            Text("Elegí una dificultad que solo tenga círculos para jugar esta versión.")
                                .foregroundStyle(.secondary)
                        }
                        Button("Reproducir desde el inicio") { play(map) }
                        Button("Detener") { stop() }.disabled(audio == nil)
                    }
                }

                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
            .navigationTitle("osu!droid · iOS")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
            do { try open(result.get()) }
            catch { errorMessage = error.localizedDescription }
        }
        .fullScreenCover(item: $game) { session in
            CircleGameView(session: session)
        }
        .onChange(of: selectedID) {
            stop()
            errorMessage = nil
        }
    }

    private func hitWindows(_ map: PreviewMap) -> String {
        let header = map.header
        let milliseconds = [header.greatWindow, header.okWindow, header.mehWindow]
            .map { $0.formatted(.number.precision(.fractionLength(0...2))) }
            .joined(separator: " / ")
        return "\(milliseconds) ms"
    }

    private func open(_ url: URL) throws {
        stop()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let files = try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]
        )
        let reader = IosBeatmapHeaderReader()
        let loaded = files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { file -> PreviewMap? in
            guard file.pathExtension.lowercased() == "osu",
                  let properties = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  properties.isRegularFile == true,
                  let bytes = properties.fileSize, bytes <= 16 * 1024 * 1024,
                  let data = try? Data(contentsOf: file),
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252),
                  let header = reader.read(text: text) else { return nil }
            return PreviewMap(id: file.lastPathComponent, header: header)
        }
        guard let first = loaded.first else { throw PreviewError.noMaps }

        folder = url
        maps = loaded
        selectedID = first.id
        errorMessage = nil
    }

    private func loadAudio(_ map: PreviewMap) throws -> AVAudioPlayer {
        guard let folder else { throw PreviewError.missingAudio }
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }

        let filename = map.header.audioFilename.replacingOccurrences(of: "\\", with: "/")
        let root = folder.standardizedFileURL.resolvingSymlinksInPath()
        let file = root.appendingPathComponent(filename).standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard file.path.hasPrefix(rootPath),
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let bytes = values.fileSize else {
            throw PreviewError.missingAudio
        }
        guard bytes <= 64 * 1024 * 1024 else { throw PreviewError.audioTooLarge }
        return try AVAudioPlayer(data: Data(contentsOf: file))
    }

    private func startGame(_ map: PreviewMap) {
        stop()
        errorMessage = nil
        do {
            game = CircleSession(header: map.header, player: try loadAudio(map))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func play(_ map: PreviewMap) {
        stop()
        errorMessage = nil
        do {
            let player = try loadAudio(map)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
            guard player.play() else { throw PreviewError.playback }
            audio = player
        } catch {
            try? AVAudioSession.sharedInstance().setActive(false)
            errorMessage = error.localizedDescription
        }
    }

    private func stop() {
        guard let audio else { return }
        audio.stop()
        self.audio = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

private struct CircleSession: Identifiable {
    let id = UUID()
    let header: IosBeatmapHeader
    let player: AVAudioPlayer
}

private struct CircleGameView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var scene: CircleGameScene

    init(session: CircleSession) {
        _scene = State(initialValue: CircleGameScene(session: session))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            SpriteView(scene: scene, preferredFramesPerSecond: 60)
            Button("Salir") { dismiss() }
                .buttonStyle(.bordered)
                .tint(.white)
                .padding(8)
        }
        .onDisappear { scene.stop() }
        .onChange(of: scenePhase) {
            if scenePhase != .active { dismiss() }
        }
    }
}

private final class CircleGameScene: SKScene {
    private enum Result: Int {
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

    private let session: CircleSession
    private let hitCircles = SKNode()
    private let feedback = SKNode()
    private let hud = SKLabelNode(fontNamed: "Menlo-Bold")
    private let message = SKLabelNode(fontNamed: "Menlo-Bold")
    private var visuals: [Int: SKNode] = [:]
    private var firstUnresolved = 0
    private var nextVisible = 0
    private var combo = 0
    private var score = 0
    private var hits = 0
    private var audioStart: CFTimeInterval?
    private var finishedAt: Double?

    private var notes: [IosBeatmapCircle] { session.header.circles }
    private var radius: CGFloat { CGFloat(session.header.circleRadius) }
    private var fieldScale: CGFloat {
        max(0.01, min((size.width - 24) / (512 + 4 * radius), (size.height - 104) / (512 + 4 * radius)))
    }

    init(session: CircleSession) {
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
            player.prepareToPlay()
            let firstTime = notes.first?.time ?? 0
            let delay = max(0.15, max(session.header.audioLeadIn, session.header.preempt - firstTime + 100) / 1000)
            let deviceStart = player.deviceCurrentTime + delay
            let hostStart = CACurrentMediaTime() + delay
            guard player.play(atTime: deviceStart) else { throw PreviewError.playback }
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
            layer.position = CGPoint(x: center.x - 256 * scale, y: center.y + 208 * scale)
        }
        hud.position = CGPoint(x: size.width / 2, y: size.height - 60)
        message.position = center
    }

    private func now() -> Double? {
        guard let audioStart else { return nil }
        let elapsed = CACurrentMediaTime() - audioStart
        let player = session.player
        return (elapsed >= 0 && player.isPlaying ? player.currentTime : elapsed) * 1000
    }

    override func update(_ currentTime: TimeInterval) {
        guard let time = now() else { return }
        expire(before: time)
        if firstUnresolved == notes.count {
            if finishedAt == nil { finishedAt = time + 400 }
            if let finishedAt, time >= finishedAt {
                stop()
                message.text = "Fin · \(hits)/\(notes.count) aciertos"
            }
            return
        }

        let preempt = session.header.preempt
        while nextVisible < notes.count, notes[nextVisible].time - preempt <= time {
            if nextVisible >= firstUnresolved { show(index: nextVisible) }
            nextVisible += 1
        }
        for (index, visual) in visuals {
            let remaining = notes[index].time - time
            let progress = max(0, min(1, remaining / preempt))
            visual.alpha = CGFloat(min(1, (1 - progress) * preempt / 400))
            visual.childNode(withName: "approach")?.setScale(CGFloat(1 + 2 * progress))
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let time = now() else { return }
        expire(before: time)
        for touch in touches {
            guard firstUnresolved < notes.count else { break }
            let index = firstUnresolved
            let note = notes[index]
            let timingError = abs(note.time - time)
            guard timingError <= session.header.mehWindow else { continue }
            let position = touch.location(in: hitCircles)
            guard hypot(position.x - CGFloat(note.x), position.y + CGFloat(note.y)) <= radius else { continue }

            let result: Result
            if timingError <= session.header.greatWindow { result = .great }
            else if timingError <= session.header.okWindow { result = .good }
            else { result = .meh }
            register(index, result: result)
        }
    }

    private func expire(before time: Double) {
        while firstUnresolved < notes.count, notes[firstUnresolved].time + session.header.mehWindow < time {
            register(firstUnresolved, result: .miss)
        }
    }

    private func show(index: Int) {
        let note = notes[index]
        let visual = SKNode()
        visual.position = CGPoint(x: CGFloat(note.x), y: -CGFloat(note.y))
        visual.zPosition = -CGFloat(index)
        let circle = SKShapeNode(circleOfRadius: radius)
        circle.fillColor = UIColor(red: 0.12, green: 0.50, blue: 0.56, alpha: 0.9)
        circle.strokeColor = .white
        circle.lineWidth = 2.5

        let number = SKLabelNode(text: String(note.comboNumber))
        number.fontName = "AvenirNext-DemiBold"
        number.fontSize = radius
        number.verticalAlignmentMode = .center
        number.zPosition = 1

        let approach = SKShapeNode(circleOfRadius: radius)
        approach.name = "approach"
        approach.strokeColor = .systemTeal
        approach.lineWidth = 2
        approach.zPosition = 2

        visual.addChild(circle)
        visual.addChild(number)
        visual.addChild(approach)
        hitCircles.addChild(visual)
        visuals[index] = visual
    }

    private func register(_ index: Int, result: Result) {
        visuals.removeValue(forKey: index)?.removeFromParent()
        firstUnresolved += 1

        if result == .miss {
            combo = 0
        } else {
            let bonus = Double(result.rawValue * combo) * session.header.scoreMultiplier / 25
            score += max(0, result.rawValue + Int(bonus))
            combo += 1
            hits += 1
        }
        updateHUD()

        let note = notes[index]
        let label = SKLabelNode(text: result == .miss ? "Miss" : String(result.rawValue))
        label.fontName = "AvenirNext-Bold"
        label.fontSize = 25
        label.fontColor = result.color
        label.position = CGPoint(x: CGFloat(note.x), y: -CGFloat(note.y))
        label.zPosition = 20
        feedback.addChild(label)
        label.run(.sequence([.fadeOut(withDuration: 0.35), .removeFromParent()]))
    }

    private func updateHUD() {
        hud.text = "Puntos \(score)   Combo \(combo)×"
    }

    func stop() {
        audioStart = nil
        session.player.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
