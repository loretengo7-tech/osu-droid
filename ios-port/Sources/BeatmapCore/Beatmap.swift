import Foundation

/// Minimal, platform-neutral .osu parser foundation.
/// This intentionally parses chart data only; gameplay timing/scoring is implemented separately.
public struct Beatmap: Sendable {
    public struct Metadata: Sendable {
        public var title = ""
        public var artist = ""
        public var creator = ""
        public var version = ""
        public var audioFilename = ""
        public var previewTimeMilliseconds = -1
    }

    public struct TimingPoint: Sendable {
        public let time: Double
        public let beatLength: Double
        public let meter: Int
        public let sampleSet: Int
        public let sampleIndex: Int
        public let volume: Int
        public let uninherited: Bool
        public let effects: Int
    }

    public enum HitObject: Sendable {
        case circle(x: Double, y: Double, time: Double, type: Int, hitSound: Int, extras: String)
        case slider(x: Double, y: Double, time: Double, type: Int, hitSound: Int, curve: String, slides: Int, length: Double, extras: String)
        case spinner(x: Double, y: Double, time: Double, endTime: Double, type: Int, hitSound: Int, extras: String)
        case hold(x: Double, y: Double, time: Double, endTime: Double, type: Int, hitSound: Int, extras: String)
        case unsupported(raw: String)
    }

    public var formatVersion = 0
    public var metadata = Metadata()
    public var timingPoints: [TimingPoint] = []
    public var hitObjects: [HitObject] = []

    public init() {}

    public static func parse(_ text: String) throws -> Beatmap {
        var map = Beatmap()
        var section = ""
        for (lineNumber, rawLine) in text.components(separatedBy: .newlines).enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("//") { continue }
            if line.hasPrefix("osu file format v") {
                map.formatVersion = Int(line.replacingOccurrences(of: "osu file format v", with: "")) ?? 0
                continue
            }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                section = String(line.dropFirst().dropLast())
                continue
            }

            switch section {
            case "General":
                let pair = splitKeyValue(line)
                switch pair.key {
                case "AudioFilename": map.metadata.audioFilename = pair.value
                case "PreviewTime": map.metadata.previewTimeMilliseconds = Int(pair.value) ?? -1
                default: break
                }
            case "Metadata":
                let pair = splitKeyValue(line)
                switch pair.key {
                case "Title", "TitleUnicode": if map.metadata.title.isEmpty || pair.key == "TitleUnicode" { map.metadata.title = pair.value }
                case "Artist", "ArtistUnicode": if map.metadata.artist.isEmpty || pair.key == "ArtistUnicode" { map.metadata.artist = pair.value }
                case "Creator": map.metadata.creator = pair.value
                case "Version": map.metadata.version = pair.value
                default: break
                }
            case "TimingPoints":
                let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                guard fields.count >= 2,
                      let time = Double(fields[0]),
                      let beatLength = Double(fields[1]) else {
                    throw ParseError.invalidLine(section: section, line: lineNumber + 1, content: line)
                }
                func intField(_ index: Int, _ fallback: Int) -> Int {
                    guard fields.indices.contains(index) else { return fallback }
                    return Int(fields[index]) ?? fallback
                }
                map.timingPoints.append(.init(
                    time: time, beatLength: beatLength,
                    meter: intField(2, 4), sampleSet: intField(3, 0),
                    sampleIndex: intField(4, 0), volume: intField(5, 100),
                    uninherited: intField(6, 1) == 1, effects: intField(7, 0)
                ))
            case "HitObjects":
                guard let object = parseHitObject(line) else {
                    throw ParseError.invalidLine(section: section, line: lineNumber + 1, content: line)
                }
                map.hitObjects.append(object)
            default:
                break
            }
        }
        map.timingPoints.sort { $0.time < $1.time }
        map.hitObjects.sort { objectTime($0) < objectTime($1) }
        return map
    }

    public enum ParseError: Error, LocalizedError {
        case invalidLine(section: String, line: Int, content: String)
        public var errorDescription: String? {
            switch self {
            case let .invalidLine(section, line, content):
                return "Invalid \(section) data at line \(line): \(content)"
            }
        }
    }

    private static func splitKeyValue(_ line: String) -> (key: String, value: String) {
        guard let colon = line.firstIndex(of: ":") else { return (line, "") }
        return (String(line[..<colon]).trimmingCharacters(in: .whitespaces),
                String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
    }

    private static func parseHitObject(_ line: String) -> HitObject? {
        let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 5,
              let x = Double(fields[0]), let y = Double(fields[1]),
              let time = Double(fields[2]), let type = Int(fields[3]),
              let hitSound = Int(fields[4]) else { return nil }
        let extras = fields.count > 5 ? fields.dropFirst(5).joined(separator: ",") : ""
        if type & 1 != 0 {
            return .circle(x: x, y: y, time: time, type: type, hitSound: hitSound, extras: extras)
        }
        if type & 2 != 0 {
            guard fields.count >= 8 else { return nil }
            return .slider(x: x, y: y, time: time, type: type, hitSound: hitSound,
                           curve: fields[5], slides: Int(fields[6]) ?? 1,
                           length: Double(fields[7]) ?? 0,
                           extras: fields.count > 8 ? fields.dropFirst(8).joined(separator: ",") : "")
        }
        if type & 8 != 0 {
            guard fields.count >= 6, let end = Double(fields[5]) else { return nil }
            return .spinner(x: x, y: y, time: time, endTime: end, type: type, hitSound: hitSound,
                           extras: fields.count > 6 ? fields.dropFirst(6).joined(separator: ",") : "")
        }
        if type & 128 != 0 {
            guard fields.count >= 6,
                  let end = Double(fields[5].split(separator: ":").first.map(String.init) ?? "") else { return nil }
            return .hold(x: x, y: y, time: time, endTime: end, type: type, hitSound: hitSound,
                         extras: fields.count > 6 ? fields.dropFirst(6).joined(separator: ",") : "")
        }
        return .unsupported(raw: line)
    }

    private static func objectTime(_ object: HitObject) -> Double {
        switch object {
        case let .circle(_, _, time, _, _, _),
             let .slider(_, _, time, _, _, _, _, _, _),
             let .spinner(_, _, time, _, _, _, _),
             let .hold(_, _, time, _, _, _, _): return time
        case .unsupported: return .infinity
        }
    }
}
