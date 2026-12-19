import Foundation
import UIKit
import AVFoundation
import ImageIO

struct Track: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let filename: String
    let original: String
    let bytes: Int64
    var title: String
    var artist: String
    var duration: Double
    var favorite = false
    var cover: String?
    var background: Int
    var waveform: [Float]
    var url: URL { Disk.library.appendingPathComponent(filename) }
    var key: String { original + "|" + String(bytes) }
}

struct Draft: Identifiable, Sendable {
    var track: Track
    var file: URL?
    var jpeg: Data?
    var removeCover = false
    var id: UUID { track.id }
}

struct Batch: Identifiable {
    let id = UUID()
    var items: [Draft]
    let editing: Bool
    var skipped = 0
}

struct ImportResult: Sendable {
    var drafts: [Draft] = []
    var duplicates = 0
    var failures: [String] = []
    var message: String {
        var lines: [String] = []
        if duplicates > 0 { lines.append("Уже в медиатеке или в этой подборке: \(duplicates).") }
        lines.append(contentsOf: failures.prefix(3))
        if failures.count > 3 { lines.append("Ещё файлов с ошибкой: \(failures.count - 3).") }
        return lines.isEmpty ? "Не удалось получить выбранные файлы." : lines.joined(separator: "\n")
    }
}

func clock(_ seconds: Double) -> String {
    let n = seconds.isFinite ? Int(max(0, seconds)) : 0
    return String(format: "%d:%02d", n / 60, n % 60)
}

enum Disk {
    static let library = URL.applicationSupportDirectory.appendingPathComponent("MONO", isDirectory: true)
    static let staging = FileManager.default.temporaryDirectory.appendingPathComponent("MONO-Staging", isDirectory: true)
    static let index = library.appendingPathComponent("library.json")
    static func open() throws -> [Track] {
        let fm = FileManager.default
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        try? fm.removeItem(at: staging)
        guard fm.fileExists(atPath: index.path) else { return [] }
        return try JSONDecoder().decode([Track].self, from: Data(contentsOf: index))
    }
    static func write(_ tracks: [Track]) throws {
        try JSONEncoder().encode(tracks).write(to: index, options: .atomic)
    }

    // Decode progressively. Only the envelope and a small PCM buffer stay in memory.
    static func peaks(_ file: AVAudioFile) throws -> [Float] {
        let count = 92
        var peaks = [Float](repeating: 0, count: count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16384) else { return [] }
        let length = max(1, file.length)
        while file.framePosition < length {
            try Task.checkCancellation()
            let start = file.framePosition
            try file.read(into: buffer, frameCount: 16384)
            guard buffer.frameLength > 0, let data = buffer.floatChannelData else { break }
            let channels = Int(buffer.format.channelCount)
            for i in stride(from: 0, to: Int(buffer.frameLength), by: 12) {
                let k = min(count - 1, Int((start + Int64(i)) * Int64(count) / length))
                for c in 0..<channels { peaks[k] = max(peaks[k], abs(data[c][i])) }
            }
        }
        let norm = max(0.001, peaks.max() ?? 1)
        return peaks.map { $0.isFinite ? min(1, $0 / norm) : 0 }
    }

    static func prepare(_ urls: [URL], existing: [Track],
                        progress: @Sendable (Int) async -> Void) async -> ImportResult {
        let fm = FileManager.default
        var result = ImportResult()
        do { try fm.createDirectory(at: staging, withIntermediateDirectories: true) }
        catch {
            result.failures.append("Не удалось создать временную папку. " + error.localizedDescription)
            return result
        }
        var known = Set(existing.map(\.key))
        for (index, url) in urls.enumerated() {
            await progress(index + 1)
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let id = UUID()
            let name = id.uuidString + "." + url.pathExtension.lowercased()
            let copy = staging.appendingPathComponent(name)
            var copied = false
            do {
                try fm.copyItem(at: url, to: copy)
                let size = Int64(try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                guard size > 0 else { throw CocoaError(.fileReadCorruptFile) }
                copied = true
                guard !known.contains(url.lastPathComponent + "|" + String(size)) else {
                    result.duplicates += 1
                    try? fm.removeItem(at: copy)
                    continue
                }
                let player = try AVAudioPlayer(contentsOf: copy)
                guard player.duration.isFinite, player.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
                let artwork = await embeddedArtwork(copy)
                let raw = url.deletingPathExtension().lastPathComponent
                    .replacingOccurrences(of: " — ", with: " - ").replacingOccurrences(of: " – ", with: " - ")
                let tokens = raw.components(separatedBy: " - ")
                let artist = tokens.count > 1 ? tokens[0] : "Мои файлы"
                let title = tokens.count > 1 ? tokens.dropFirst().joined(separator: " — ") : raw
                let t = Track(id: id, filename: name, original: url.lastPathComponent, bytes: size,
                              title: title, artist: artist, duration: player.duration,
                              background: (existing.count + result.drafts.count) % 4, waveform: [])
                known.insert(t.key)
                result.drafts.append(Draft(track: t, file: copy, jpeg: artwork))
            } catch {
                try? fm.removeItem(at: copy)
                let detail = copied
                    ? "Формат не поддерживается, файл повреждён или защищён."
                    : "Не удалось скопировать файл. Проверь загрузку в «Файлах» и свободное место."
                result.failures.append("«\(url.lastPathComponent)». \(detail) \(error.localizedDescription)")
            }
        }
        return result
    }

    // Only artwork may come from tags. Text always comes from the filename or user input.
    static func embeddedArtwork(_ file: URL) async -> Data? {
        let asset = AVURLAsset(url: file)
        if let common = try? await asset.load(.commonMetadata) {
            for item in common where item.commonKey == .commonKeyArtwork {
                if let raw = try? await item.load(.dataValue), let jpeg = square(raw) { return jpeg }
            }
        }
        if let metadata = try? await asset.load(.metadata) {
            for item in metadata {
                let key = item.identifier?.rawValue ?? ""
                guard key.hasSuffix("/APIC") || key.hasSuffix("/covr") || key.hasSuffix("/PIC") else { continue }
                if let raw = try? await item.load(.dataValue), let jpeg = square(raw) { return jpeg }
            }
        }
        if file.pathExtension.lowercased() == "flac" { return try? flacCover(file) }
        return nil
    }

    // Some FLAC files expose a PICTURE block but no common AVFoundation artwork.
    private static func flacCover(_ url: URL) throws -> Data? {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try file.read(upToCount: 4) == Data("fLaC".utf8) else { return nil }
        var fallback: Data?
        for _ in 0..<128 {
            guard let header = try file.read(upToCount: 4), header.count == 4 else { break }
            let size = header.dropFirst().reduce(0) { ($0 << 8) | Int($1) }
            if (header[0] & 127) == 6 {
                guard let block = try file.read(upToCount: size), block.count == size else { break }
                if let (type, image) = pictureBlock(block), let jpeg = square(image) {
                    if type == 3 { return jpeg }
                    if fallback == nil { fallback = jpeg }
                }
            } else {
                let start = try file.offset()
                try file.seek(toOffset: start + UInt64(size))
            }
            if (header[0] & 128) != 0 { break }
        }
        return fallback
    }

    private static func pictureBlock(_ data: Data) -> (Int, Data)? {
        var cursor = 0
        func number() -> Int? {
            guard cursor + 4 <= data.count else { return nil }
            let n = data[cursor..<(cursor + 4)].reduce(0) { ($0 << 8) | Int($1) }
            cursor += 4
            return n
        }
        guard let type = number() else { return nil }
        for _ in 0..<2 {
            guard let length = number(), length <= data.count - cursor else { return nil }
            cursor += length
        }
        cursor += 16
        guard let length = number(), length > 0, length <= data.count - cursor else { return nil }
        return (type, data.subdata(in: cursor..<(cursor + length)))
    }

    static func discard(_ drafts: [Draft]) {
        for d in drafts { if let file = d.file { try? FileManager.default.removeItem(at: file) } }
    }

    // Write new files before replacing the catalog. Keep the old cover until commit.
    static func commit(_ items: [Draft], into tracks: [Track]) throws -> [Track] {
        var result = tracks
        var created: [URL] = []
        var outdated: [URL] = []
        let fm = FileManager.default
        do {
            for d in items {
                var t = d.track
                t.title = t.title.trimmingCharacters(in: .whitespacesAndNewlines)
                t.artist = t.artist.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.artist.isEmpty { t.artist = "Мои файлы" }
                if let file = d.file {
                    try fm.copyItem(at: file, to: t.url)
                    created.append(t.url)
                }
                if d.removeCover || d.jpeg != nil {
                    if let old = t.cover { outdated.append(library.appendingPathComponent(old)) }
                    t.cover = nil
                    if let image = d.jpeg {
                        let name = UUID().uuidString + ".jpg"
                        let path = library.appendingPathComponent(name)
                        try image.write(to: path, options: .atomic)
                        created.append(path)
                        t.cover = name
                    }
                }
                if let i = result.firstIndex(where: { $0.id == t.id }) {
                    t.favorite = result[i].favorite
                    result[i] = t
                } else { result.append(t) }
            }
            try write(result)
        } catch {
            for path in created { try? fm.removeItem(at: path) }
            throw error
        }
        for path in outdated { try? fm.removeItem(at: path) }
        discard(items)
        return result
    }

    static func square(_ data: Data) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let side = min(image.width, image.height)
        let bounds = CGRect(x: (image.width - side)/2, y: (image.height - side)/2, width: side, height: side)
        guard let crop = image.cropping(to: bounds) else { return nil }
        return UIImage(cgImage: crop).jpegData(compressionQuality: 0.88)
    }
}

@MainActor
enum Art {
    static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 56 * 1024 * 1024
        return cache
    }()
    static func image(_ track: Track, small: Bool = false) -> UIImage {
        let fallback = "Horizon\(track.background)"
        guard let name = track.cover else { return UIImage(named: fallback) ?? UIImage() }
        let key = (name + (small ? "-s" : "-l")) as NSString
        if let img = cache.object(forKey: key) { return img }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: small ? 180 : 1280
        ]
        let url = Disk.library.appendingPathComponent(name)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else {
            return UIImage(named: fallback) ?? UIImage()
        }
        let img = UIImage(cgImage: cg)
        cache.setObject(img, forKey: key, cost: cg.bytesPerRow * cg.height)
        return img
    }
}
