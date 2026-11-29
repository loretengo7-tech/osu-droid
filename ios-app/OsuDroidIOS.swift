import AVFoundation
import OsuDroidCore
import SwiftUI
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
    private enum ImportSource {
        case folder, maps, skins

        var archiveKind: LocalContentKind? {
            switch self {
            case .folder: return nil
            case .maps: return .maps
            case .skins: return .skins
            }
        }
    }

    @AppStorage("localAimAssist") private var aimAssist = false
    @AppStorage("localTimingAssist") private var timingAssist = false
    @AppStorage("approachMotionBlur") private var motionBlur = true
    @AppStorage("osuDroidTimingOffset") private var timingOffset = 0.0
    @AppStorage("osuDroidLocalSpeed") private var songSpeed = 1.0
    @AppStorage("localSkinID") private var skinID = ""
    @State private var importSource = ImportSource.folder
    @State private var importingContent = false
    @State private var songLibrary: [StoredContent] = []
    @State private var skinLibrary: [StoredContent] = []
    @State private var importing = false
    @State private var folder: URL?
    @State private var maps: [PreviewMap] = []
    @State private var selectedID: String?
    @State private var audio: AVAudioPlayer?
    @State private var game: PlaySession?
    @State private var errorMessage: String?

    private var selectedMap: PreviewMap? { maps.first { $0.id == selectedID } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Mapas") {
                    Link("Buscar y descargar mapas", destination: URL(string: "https://osu.ppy.sh/beatmapsets")!)
                    Button("Importar mapa .osz") { choose(.maps) }
                    Button("Abrir carpeta del mapa") { choose(.folder) }
                    ForEach(songLibrary) { entry in
                        Button(entry.name) {
                            do { try openImportedMap(entry) }
                            catch { errorMessage = error.localizedDescription }
                        }
                    }
                }
                .disabled(importingContent)

                Section("Skins") {
                    Link("Buscar skins de la comunidad", destination: URL(string: "https://osu.ppy.sh/wiki/en/Skinning")!)
                    Button("Importar skin .osk") { choose(.skins) }
                    Picker("Skin", selection: $skinID) {
                        Text("Predeterminada").tag("")
                        ForEach(skinLibrary) { entry in
                            Text(entry.name).tag(entry.id)
                        }
                    }
                }
                .disabled(importingContent)

                Section("Ajustes de juego local") {
                    Toggle("Ayuda de puntería", isOn: $aimAssist)
                    Toggle("Ayuda de toque", isOn: $timingAssist)
                    Toggle("Desenfoque de movimiento", isOn: $motionBlur)
                    Picker("Velocidad", selection: $songSpeed) {
                        Text("Half Time · 0,75×").tag(0.75)
                        Text("Normal · 1×").tag(1.0)
                        Text("Double Time · 1,5×").tag(1.5)
                    }
                    LabeledContent("Retraso de notas", value: timingOffset.formatted(.number.sign(strategy: .always(includingZero: true))) + " ms")
                    Slider(value: $timingOffset, in: -150...150, step: 1)
                        .accessibilityLabel("Retraso de notas")
                    if timingOffset != 0 {
                        Button("Restablecer retraso") { timingOffset = 0 }
                    }
                }

                if importingContent {
                    ProgressView("Importando…")
                }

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
                        if map.header.supportsPlay {
                            Button("Jugar") { startGame(map) }
                        } else {
                            Text("Esta dificultad contiene datos que esta versión todavía no puede cargar.")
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
        .fileImporter(isPresented: $importing, allowedContentTypes: importSource.archiveKind.map { [$0.allowedArchiveType, .zip] } ?? [.folder]) { result in
            do {
                let url = try result.get()
                if let kind = importSource.archiveKind {
                    importArchive(url, kind: kind)
                } else {
                    try open(url)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .onOpenURL { url in
            guard url.isFileURL else { return }
            switch url.pathExtension.lowercased() {
            case "osz": importArchive(url, kind: .maps)
            case "osk": importArchive(url, kind: .skins)
            default: break
            }
        }
        .task { reloadLibrary() }
        .fullScreenCover(item: $game) { session in
            PlaySessionView(session: session)
        }
        .onChange(of: selectedID) {
            stop()
            errorMessage = nil
        }
    }

    private func choose(_ source: ImportSource) {
        importSource = source
        importing = true
    }

    private func reloadLibrary() {
        songLibrary = ContentLibrary.list(.maps)
        skinLibrary = ContentLibrary.list(.skins)
        if !skinLibrary.contains(where: { $0.id == skinID }) { skinID = "" }
    }

    private func importArchive(_ url: URL, kind: LocalContentKind) {
        guard !importingContent else {
            errorMessage = "Esperá a que termine la importación actual."
            return
        }
        importingContent = true
        errorMessage = nil
        Task {
            defer { importingContent = false }
            do {
                let entry = try await Task.detached(priority: .userInitiated) {
                    try ContentLibrary.importArchive(url, kind: kind)
                }.value
                reloadLibrary()
                if kind == .maps {
                    try openImportedMap(entry)
                } else {
                    skinID = entry.id
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func openImportedMap(_ entry: StoredContent) throws {
        for directory in ContentLibrary.directories(containingFileExtension: "osu", in: entry.folder) {
            do {
                try open(directory)
                return
            } catch PreviewError.noMaps {
                continue
            }
        }
        throw PreviewError.noMaps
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
            let options = GameplayOptions(
                aimAssist: aimAssist, timingAssist: timingAssist, motionBlur: motionBlur,
                timingOffset: timingOffset, songSpeed: songSpeed
            )
            let textureFolder = skinLibrary.first { $0.id == skinID }?.folder
            game = PlaySession(
                header: map.header, player: try loadAudio(map), options: options,
                skin: textureFolder.flatMap { SkinTextures(folder: $0) }
            )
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
