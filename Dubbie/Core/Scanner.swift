import Foundation
import CryptoKit
import ImageIO
import AVFoundation
import Vision
import UniformTypeIdentifiers
import AppKit

actor MediaScanner {
    struct Fingerprint {
        var file: MediaFile
        var prints: [VNFeaturePrintObservation]
    }
    // A metric tree avoids comparing every pair in a large collection.
    private final class SimilarityIndex {
        let index: Int
        let print: VNFeaturePrintObservation
        var radius: Float = 0
        var inner: SimilarityIndex?
        var outer: SimilarityIndex?
        init(_ items: [(Int, VNFeaturePrintObservation)]) throws {
            try Task.checkCancellation()
            index = items[0].0; print = items[0].1
            var distances: [(Float, Int, VNFeaturePrintObservation)] = []
            for item in items.dropFirst() {
                try Task.checkCancellation()
                var distance: Float = 0
                try print.computeDistance(&distance, to: item.1)
                distances.append((distance, item.0, item.1))
            }
            distances.sort { $0.0 < $1.0 }
            if !distances.isEmpty {
                let midpoint = distances.count / 2
                radius = distances[midpoint].0
                let left = distances[..<midpoint].map { ($0.1, $0.2) }
                let right = distances[midpoint...].map { ($0.1, $0.2) }
                if !left.isEmpty { inner = try SimilarityIndex(left) }
                if !right.isEmpty { outer = try SimilarityIndex(right) }
            }
        }
        func search(_ query: VNFeaturePrintObservation, tolerance: Float, result: inout [Int]) throws {
            try Task.checkCancellation()
            var distance: Float = 0
            try print.computeDistance(&distance, to: query)
            if distance <= tolerance { result.append(index) }
            if distance - tolerance <= radius { try inner?.search(query, tolerance: tolerance, result: &result) }
            if distance + tolerance >= radius { try outer?.search(query, tolerance: tolerance, result: &result) }
        }
    }
    static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while true {
            try Task.checkCancellation()
            guard let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty else { break }
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    func scan(sources: [SourceFolder], archive: URL?, similar: Bool, threshold: Float, rule: KeepRule,
              progress: @escaping @Sendable (ScanProgress) async -> Void) async throws -> ScanResult {
        var issues: [String] = []
        var files: [MediaFile] = []
        var seen = Set<String>()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey, .isPackageKey]
        for source in sources {
            try Task.checkCancellation()
            guard FileManager.default.fileExists(atPath: source.url.path) else {
                issues.append(String(localized: "Source not reachable: \(source.url.path)")); continue
            }
            var enumerationErrors: [String] = []
            guard let enumerator = FileManager.default.enumerator(at: source.url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { url, error in
                enumerationErrors.append("\(url.path): \(error.localizedDescription)"); return true
            }) else { issues.append(String(localized: "Source not readable: \(source.url.path)")); continue }
            while let url = enumerator.nextObject() as? URL {
                try Task.checkCancellation()
                if let archive, isInside(url, archive) { enumerator.skipDescendants(); continue }
                do {
                    let values = try url.resourceValues(forKeys: Set(keys))
                    if values.isSymbolicLink == true { continue }
                    guard values.isRegularFile == true, seen.insert(url.standardizedFileURL.path).inserted,
                          let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) || type.conforms(to: .movie) else { continue }
                    let rootPath = canonicalPath(source.url)
                    let filePath = canonicalPath(url)
                    let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
                    guard filePath.hasPrefix(prefix) else {
                        issues.append(String(localized: "Path cannot be assigned to a source: \(url.path)")); continue
                    }
                    let path = String(filePath.dropFirst(prefix.count))
                    files.append(MediaFile(url: url, sourceID: source.id, relativePath: path, kind: type.conforms(to: .image) ? .image : .video,
                                           bytes: Int64(values.fileSize ?? 0), modified: values.contentModificationDate ?? .distantPast, created: values.creationDate ?? .distantPast))
                    if files.count % 100 == 0 { await progress(.init(phase: String(localized: "Searching folders"), completed: files.count, total: 0, path: url.path)) }
                } catch { issues.append("\(url.path): \(error.localizedDescription)") }
            }
            issues += enumerationErrors
        }
        var fingerprints: [Fingerprint] = []
        var decoded: [String: Fingerprint] = [:]
        // Exact matching requires hashing only files whose size occurs more than once.
        let sizes = Dictionary(grouping: files, by: \.bytes)
        for (index, var file) in files.enumerated() {
            try Task.checkCancellation()
            await progress(.init(phase: String(localized: "Analyzing media"), completed: index, total: files.count, path: file.url.path))
            do {
                if (sizes[file.bytes]?.count ?? 0) > 1 { file.digest = try Self.digest(file.url) }
                var prints: [VNFeaturePrintObservation] = []
                do {
                    if let cached = decoded[file.digest], !file.digest.isEmpty {
                        file.width = cached.file.width; file.height = cached.file.height
                        file.duration = cached.file.duration; file.thumbnail = cached.file.thumbnail
                        prints = cached.prints
                    } else {
                        (file, prints) = try await inspect(file, similar: similar)
                        if !file.digest.isEmpty { decoded[file.digest] = Fingerprint(file: file, prints: prints) }
                    }
                }
                catch { issues.append(String(localized: "Preview/similarity not available: \(file.url.path): \(error.localizedDescription)")) }
                let current = try file.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                guard Int64(current.fileSize ?? -1) == file.bytes, current.contentModificationDate == file.modified else {
                    issues.append(String(localized: "Changed during the scan, skipped: \(file.url.path)")); continue
                }
                fingerprints.append(.init(file: file, prints: prints))
            } catch is CancellationError { throw CancellationError() }
            catch { issues.append("\(file.url.path): \(error.localizedDescription)") }
        }
        var groups: [DuplicateGroup] = []
        var consumed = Set<Int>()
        let exactBuckets = Dictionary(grouping: fingerprints.indices.filter { !fingerprints[$0].file.digest.isEmpty }, by: { fingerprints[$0].file.digest })
        // Each exact bucket becomes one representative for visual comparison.
        var clusters: [[Int]] = []
        for bucket in exactBuckets.values {
            clusters.append(bucket.sorted()); consumed.formUnion(bucket)
        }
        for i in fingerprints.indices where !consumed.contains(i) { clusters.append([i]) }
        clusters.sort { fingerprints[$0[0]].file.url.path < fingerprints[$1[0]].file.url.path }
        var indexes: [MediaKind: SimilarityIndex] = [:]
        if similar {
            await progress(.init(phase: String(localized: "Building comparison index"), completed: 0, total: 0, path: ""))
            for kind in [MediaKind.image, .video] {
                let items = clusters.indices.compactMap { i -> (Int, VNFeaturePrintObservation)? in
                    let entry = fingerprints[clusters[i][0]]
                    guard entry.file.kind == kind, let first = entry.prints.first else { return nil }
                    return (i, first)
                }
                if !items.isEmpty { indexes[kind] = try SimilarityIndex(items) }
            }
        }
        var assigned = Set<Int>()
        for i in clusters.indices where !assigned.contains(i) {
            try Task.checkCancellation()
            await progress(.init(phase: String(localized: "Comparing versions"), completed: i, total: clusters.count, path: fingerprints[clusters[i][0]].file.url.lastPathComponent))
            var members = clusters[i]
            let anchor = fingerprints[clusters[i][0]]
            if similar, !anchor.prints.isEmpty {
                var candidates: [Int] = []
                try indexes[anchor.file.kind]?.search(anchor.prints[0], tolerance: threshold, result: &candidates)
                for j in candidates.sorted() where j > i && !assigned.contains(j) {
                    try Task.checkCancellation()
                    let other = fingerprints[clusters[j][0]]
                    guard anchor.file.kind == other.file.kind, anchor.prints.count == other.prints.count, !other.prints.isEmpty else { continue }
                    if anchor.file.kind == .video && abs(anchor.file.duration - other.file.duration) > max(0.5, anchor.file.duration * 0.01) { continue }
                    let a = Double(anchor.file.width) / Double(max(1, anchor.file.height))
                    let b = Double(other.file.width) / Double(max(1, other.file.height))
                    guard abs(a - b) < 0.06 else { continue }
                    var matches = true
                    for (left, right) in zip(anchor.prints, other.prints) {
                        var distance: Float = 100
                        do { try left.computeDistance(&distance, to: right) } catch { matches = false; break }
                        if distance > threshold { matches = false; break }
                    }
                    if matches { members += clusters[j]; assigned.insert(j) }
                }
            }
            guard members.count > 1 else { continue }
            let media = members.map { fingerprints[$0].file }
            let keeper = DuplicateGroup.preferred(media, rule: rule)
            let exact = !media[0].digest.isEmpty && media.allSatisfy { $0.digest == media[0].digest }
            groups.append(.init(files: media, exact: exact, keeperID: keeper.id, selected: Set(media.filter { $0.id != keeper.id }.map(\.id))))
        }
        groups.sort { if $0.exact != $1.exact { return $0.exact }; return $0.savings > $1.savings }
        return ScanResult(groups: groups, count: files.count, issues: issues)
    }
    private func inspect(_ original: MediaFile, similar: Bool) async throws -> (MediaFile, [VNFeaturePrintObservation]) {
        var file = original
        var images: [CGImage] = []
        if file.kind == .image {
            guard let source = CGImageSourceCreateWithURL(file.url as CFURL, nil) else { throw CocoaError(.fileReadCorruptFile) }
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            file.width = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
            file.height = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
            let orientation = props?[kCGImagePropertyOrientation] as? Int ?? 1
            if [5,6,7,8].contains(orientation) { swap(&file.width, &file.height) }
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 512, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
            images = [image]
        } else {
            let asset = AVURLAsset(url: file.url)
            file.duration = try await asset.load(.duration).seconds
            guard file.duration.isFinite, file.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
            if let track = try await asset.loadTracks(withMediaType: .video).first {
                let size = try await track.load(.naturalSize)
                let transform = try await track.load(.preferredTransform)
                let rect = CGRect(origin: .zero, size: size).applying(transform)
                file.width = Int(abs(rect.width)); file.height = Int(abs(rect.height))
            }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            generator.maximumSize = CGSize(width: 512, height: 512)
            for fraction in (similar ? [0.1, 0.5, 0.9] : [0.1]) {
                try Task.checkCancellation()
                images.append(try await generator.image(at: CMTime(seconds: file.duration * fraction, preferredTimescale: 600)).image)
            }
        }
        if let image = images.first {
            file.thumbnail = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.75])
        }
        var prints: [VNFeaturePrintObservation] = []
        if similar {
            for image in images {
                let request = VNGenerateImageFeaturePrintRequest()
                request.revision = VNGenerateImageFeaturePrintRequestRevision2
                try VNImageRequestHandler(cgImage: image).perform([request])
                if let result = request.results?.first { prints.append(result) }
            }
        }
        return (file, prints)
    }
}
