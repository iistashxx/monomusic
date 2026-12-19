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

    static func prepare(_ urls: [URL], existing: [Track]) -> [Draft] {
        let fm = FileManager.default
        try? fm.createDirectory(at: staging, withIntermediateDirectories: true)
        var known = Set(existing.map(\.key))
        var drafts: [Draft] = []
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let id = UUID()
            let name = id.uuidString + "." + url.pathExtension.lowercased()
            let copy = staging.appendingPathComponent(name)
            do {
                try fm.copyItem(at: url, to: copy)
                let size = Int64(try copy.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                guard !known.contains(url.lastPathComponent + "|" + String(size)) else {
                    try? fm.removeItem(at: copy)
                    continue
                }
                let player = try AVAudioPlayer(contentsOf: copy)
                guard player.duration.isFinite, player.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
                let envelope = (try? peaks(AVAudioFile(forReading: copy, commonFormat: .pcmFormatFloat32, interleaved: false))) ?? []
                let raw = url.deletingPathExtension().lastPathComponent
                    .replacingOccurrences(of: " — ", with: " - ").replacingOccurrences(of: " – ", with: " - ")
                let tokens = raw.components(separatedBy: " - ")
                let artist = tokens.count > 1 ? tokens[0] : "Мои файлы"
                let title = tokens.count > 1 ? tokens.dropFirst().joined(separator: " — ") : raw
                let t = Track(id: id, filename: name, original: url.lastPathComponent, bytes: size,
                              title: title, artist: artist, duration: player.duration,
                              background: (existing.count + drafts.count) % 4, waveform: envelope)
                known.insert(t.key)
                drafts.append(Draft(track: t, file: copy))
            } catch { try? fm.removeItem(at: copy) }
        }
        return drafts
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
