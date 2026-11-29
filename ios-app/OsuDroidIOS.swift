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
    @State private var importing = false
    @State private var folder: URL?
    @State private var maps: [PreviewMap] = []
    @State private var selectedID: String?
    @State private var audio: AVAudioPlayer?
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

    private func play(_ map: PreviewMap) {
        stop()
        errorMessage = nil
        guard let folder else { return }

        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }

        do {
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

            let player = try AVAudioPlayer(data: Data(contentsOf: file))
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
