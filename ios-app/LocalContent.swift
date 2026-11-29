import Foundation
import SpriteKit
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation

enum LocalContentKind: String, Sendable {
    case maps, skins

    var archiveExtension: String { self == .maps ? "osz" : "osk" }

    var allowedArchiveType: UTType {
        UTType("tech.loretengo7.osudroid." + archiveExtension)
            ?? UTType(filenameExtension: archiveExtension, conformingTo: .zip) ?? .zip
    }

    var maximumSize: UInt64 { self == .maps ? 512 * 1024 * 1024 : 256 * 1024 * 1024 }

    var requiredExtensions: Set<String> {
        self == .maps ? ["osu"] : ["png", "jpg", "jpeg"]
    }
}

struct StoredContent: Identifiable, Sendable {
    let id: String
    let folder: URL
    var name: String { folder.lastPathComponent }
}

enum ContentLibrary {
    enum ImportError: LocalizedError {
        case wrongFile, invalidArchive, invalidPath, tooLarge, missingContent

        var errorDescription: String? {
            switch self {
            case .wrongFile: return "Elegí un archivo .osz para mapas o .osk para skins."
            case .invalidArchive: return "No se pudo leer el archivo descargado."
            case .invalidPath: return "El archivo contiene rutas duplicadas o no válidas."
            case .tooLarge: return "El archivo supera el tamaño permitido."
            case .missingContent: return "El archivo no contiene el mapa o los gráficos esperados."
            }
        }
    }

    static func list(_ kind: LocalContentKind) -> [StoredContent] {
        let manager = FileManager.default
        guard let root = try? rootDirectory(kind),
              let items = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }

        return items.compactMap { item in
            guard let id = UUID(uuidString: item.lastPathComponent),
                  let folders = try? manager.contentsOfDirectory(at: item, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]),
                  let folder = folders.first(where: { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }) else {
                return nil
            }
            return StoredContent(id: id.uuidString, folder: folder)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func importArchive(_ url: URL, kind: LocalContentKind) throws -> StoredContent {
        guard url.pathExtension.lowercased() == kind.archiveExtension else { throw ImportError.wrongFile }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 0, UInt64(size) <= kind.maximumSize else { throw ImportError.tooLarge }
        guard let archive = try? Archive(url: url, accessMode: .read) else { throw ImportError.invalidArchive }

        let root = try rootDirectory(kind)
        let id = UUID().uuidString
        let temporary = root.appendingPathComponent(".staging-" + id, isDirectory: true)
        defer { try? manager.removeItem(at: temporary) }

        let stem = url.deletingPathExtension().lastPathComponent
        let name = String(stem.drop(while: { $0 == "." }).prefix(70))
        let folderName = name.isEmpty ? (kind == .maps ? "Mapa importado" : "Skin importada") : name
        let destination = temporary.appendingPathComponent(folderName, isDirectory: true)
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        var bytesWritten: UInt64 = 0
        var entryCount = 0
        var foundContent = false

        for entry in archive {
            entryCount += 1
            guard entryCount <= 10_000 else { throw ImportError.tooLarge }
            guard entry.type != .symlink,
                  let relative = relativePath(entry.path, isDirectory: entry.type == .directory) else {
                throw ImportError.invalidPath
            }
            if relative.hasPrefix("__MACOSX/") || relative == "__MACOSX" { continue }
            let target = destination.appendingPathComponent(relative)
            if entry.type == .directory {
                try manager.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }

            let expected = entry.uncompressedSize
            guard expected <= kind.maximumSize - bytesWritten else { throw ImportError.tooLarge }
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard !manager.fileExists(atPath: target.path), manager.createFile(atPath: target.path, contents: nil) else {
                throw ImportError.invalidPath
            }
            let file = try FileHandle(forWritingTo: target)
            defer { try? file.close() }
            var entryBytes: UInt64 = 0
            let checksum = try archive.extract(entry) { data in
                let count = UInt64(data.count)
                guard count <= expected - entryBytes else { throw ImportError.invalidArchive }
                try file.write(contentsOf: data)
                entryBytes += count
            }
            guard expected == entryBytes, checksum == entry.checksum else { throw ImportError.invalidArchive }
            bytesWritten += entryBytes
            foundContent = foundContent || kind.requiredExtensions.contains(target.pathExtension.lowercased())
        }

        guard foundContent else { throw ImportError.missingContent }
        let final = root.appendingPathComponent(id, isDirectory: true)
        try manager.moveItem(at: temporary, to: final)
        return StoredContent(id: id, folder: final.appendingPathComponent(folderName, isDirectory: true))
    }

    static func directories(containingFileExtension ext: String, in root: URL) -> [URL] {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var directories = Set<URL>()
        for item in enumerator {
            guard let url = item as? URL, url.pathExtension.lowercased() == ext,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            directories.insert(url.deletingLastPathComponent())
        }
        return directories.sorted { $0.path < $1.path }
    }

    private static func rootDirectory(_ kind: LocalContentKind) throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return support.appendingPathComponent("OsuDroidContent", isDirectory: true).appendingPathComponent(kind.rawValue, isDirectory: true)
    }

    private static func relativePath(_ path: String, isDirectory: Bool) -> String? {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        let relative = isDirectory && normalized.hasSuffix("/") ? String(normalized.dropLast()) : normalized
        let components = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !relative.contains(":"), !relative.contains("\0"), relative.utf8.count <= 1_024,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            return nil
        }
        return relative
    }
}

@MainActor
struct SkinTextures {
    let hitCircle: SKTexture?
    let hitCircleOverlay: SKTexture?
    let approachCircle: SKTexture?
    let digits: [String: SKTexture]
    let results: [Int: SKTexture]

    init(bundled: Bool) {
        func texture(_ filename: String) -> SKTexture? {
            guard bundled,
                  let url = Bundle.main.url(forResource: filename, withExtension: "png", subdirectory: "assets/gfx"),
                  let image = UIImage(contentsOfFile: url.path),
                  image.size.width <= 4_096, image.size.height <= 4_096 else { return nil }
            return SKTexture(image: image)
        }
        hitCircle = texture("hitcircle")
        hitCircleOverlay = texture("hitcircleoverlay")
        approachCircle = texture("approachcircle")
        digits = Dictionary(uniqueKeysWithValues: (0...9).compactMap { digit in
            texture("default-\\(digit)").map { (String(digit), $0) }
        })
        results = Dictionary(uniqueKeysWithValues: [0, 50, 100, 300].compactMap { result in
            texture("hit\\(result)").map { (result, $0) }
        })
    }

    init?(folder: URL) {
        let manager = FileManager.default
        let candidates = [folder] + ContentLibrary.directories(containingFileExtension: "png", in: folder)
        for candidate in candidates {
            guard let files = try? manager.contentsOfDirectory(at: candidate, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            var urls: [String: URL] = [:]
            for file in files where (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                urls[file.lastPathComponent.lowercased()] = file
            }
            func texture(_ name: String) -> SKTexture? {
                for key in [name.lowercased() + "@2x.png", name.lowercased() + ".png"] {
                    guard let url = urls[key],
                          let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                          size <= 16 * 1024 * 1024,
                          let image = UIImage(contentsOfFile: url.path),
                          image.size.width <= 4_096, image.size.height <= 4_096 else { continue }
                    return SKTexture(image: image)
                }
                return nil
            }
            let circle = texture("hitcircle")
            let overlay = texture("hitcircleoverlay")
            let approach = texture("approachcircle")
            guard circle != nil || overlay != nil || approach != nil else { continue }
            let ini = urls["skin.ini"].flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            let prefix = ini.split(whereSeparator: { $0.isNewline }).compactMap { line -> String? in
                let parts = line.split(separator: ":", maxSplits: 1)
                guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "hitcircleprefix" else { return nil }
                return parts[1].trimmingCharacters(in: .whitespaces)
            }.first ?? "default"
            hitCircle = circle
            hitCircleOverlay = overlay
            approachCircle = approach
            digits = Dictionary(uniqueKeysWithValues: (0...9).compactMap { digit in
                texture("\(prefix)-\(digit)").map { (String(digit), $0) }
            })
            results = Dictionary(uniqueKeysWithValues: [0, 50, 100, 300].compactMap { result in
                texture("hit\(result)").map { (result, $0) }
            })
            return
        }
        return nil
    }
}
