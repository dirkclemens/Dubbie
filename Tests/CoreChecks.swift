import Foundation
import AppKit
import AVFoundation
import ImageIO
import Vision
import UniformTypeIdentifiers

@main struct CoreChecks {
    static func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw NSError(domain: "DubbieChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        print("PASS: \(message)"); fflush(stdout)
    }
    static func image(_ url: URL, width: Int, height: Int, type: CFString) throws {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.1, green: 0.3, blue: 0.7, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.95, green: 0.7, blue: 0.15, alpha: 1)); context.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        try require(CGImageDestinationFinalize(destination), "Testbild erzeugt")
    }
    static func video(_ url: URL, width: Int, height: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for frame in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var pixel: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32ARGB, nil, &pixel)
            let buffer = pixel!; CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
            context.setFillColor(CGColor(red: 0.1, green: 0.6, blue: 0.2, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1)); context.fill(CGRect(x: frame * width / 60, y: height / 4, width: width / 3, height: height / 2))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 10)) else { throw writer.error! }
        }
        input.markAsFinished(); await writer.finishWriting()
        try require(writer.status == .completed, "Testvideo erzeugt")
    }
    static func main() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: "/private/tmp").appendingPathComponent("Dubbie-Checks-" + UUID().uuidString)
        let source = root.appendingPathComponent("Quelle")
        let nested = source.appendingPathComponent("Jahr/Urlaub")
        let archive = root.appendingPathComponent("Ablage")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try fm.createDirectory(at: archive, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let original = source.appendingPathComponent("Original.png")
        let copy = nested.appendingPathComponent("Kopie.png")
        try image(original, width: 640, height: 480, type: UTType.png.identifier as CFString)
        try fm.copyItem(at: original, to: copy)
        try fm.createSymbolicLink(at: source.appendingPathComponent("Link.png"), withDestinationURL: original)
        let sources = [SourceFolder(url: source)]
        let scanner = MediaScanner()
        let exact = try await scanner.scan(sources: sources, archive: archive, similar: false, threshold: 0.4, rule: .quality) { _ in }
        try require(exact.count == 2, "Rekursiver Scan ignoriert symbolische Links")
        try require(exact.groups.count == 1 && exact.groups[0].exact, "SHA-256 erkennt exakte Duplikate")
        var group = exact.groups[0]
        group.keeperID = group.files.first { $0.url.lastPathComponent == "Original.png" }!.id
        group.selected = Set(group.files.filter { $0.id != group.keeperID }.map(\.id)); group.reviewed = true
        let archiver = ArchiveService()
        var notReviewed = group; notReviewed.reviewed = false
        let skipped = try await archiver.move(groups: [notReviewed], sources: sources, archive: archive) { _ in }
        try require(skipped.moved.isEmpty && fm.fileExists(atPath: copy.path), "Ungeprüfte Gruppen werden nicht verschoben")
        let outcome = try await archiver.move(groups: [group], sources: sources, archive: archive) { _ in }
        try require(outcome.issues.isEmpty && outcome.moved.count == 1, "Geprüfte Auswahl wird erfolgreich abgelegt")
        try require(fm.fileExists(atPath: original.path) && !fm.fileExists(atPath: copy.path), "Behaltene Version bleibt, ausgewählte Quelle wird entfernt")
        let journal = try JSONDecoder().decode(MoveJournal.self, from: Data(contentsOf: outcome.journal))
        try require(journal.records[0].destination.path.hasSuffix("Jahr/Urlaub/Kopie.png"), "Unterordnerstruktur bleibt nachvollziehbar erhalten")
        let restored = try await archiver.restore(journalURL: outcome.journal, authorizedSources: [source]) { _ in }
        try require(restored.isEmpty && fm.fileExists(atPath: copy.path), "Protokoll stellt Originalpfad wieder her")
        let digestA = try MediaScanner.digest(original); let digestB = try MediaScanner.digest(copy)
        try require(digestA == digestB, "Wiederherstellung ist bitgenau")
        let snapshot = try Data(contentsOf: copy)
        try Data("geändert".utf8).write(to: copy)
        let changed = try await archiver.move(groups: [group], sources: sources, archive: archive) { _ in }
        try require(changed.moved.isEmpty && !changed.issues.isEmpty, "Geänderte Quelldatei wird geschützt")
        try snapshot.write(to: copy)
        do {
            _ = try await archiver.move(groups: [group], sources: sources, archive: nested) { _ in }
            throw NSError(domain: "checks", code: 2)
        } catch ArchiveService.Failure.unsafe { print("PASS: Überlappende Ablage wird abgewiesen") }
        let smaller = source.appendingPathComponent("Kleiner.jpg")
        try image(smaller, width: 320, height: 240, type: UTType.jpeg.identifier as CFString)
        let visual = try await scanner.scan(sources: sources, archive: archive, similar: true, threshold: 0.4, rule: .quality) { _ in }
        try require(visual.groups.contains { !$0.exact && $0.files.count == 3 }, "Visueller Vergleich erkennt verkleinertes JPEG neben PNG-Originalen")
        let visualGroup = visual.groups.first { !$0.exact }!
        try require(visualGroup.files.first { $0.id == visualGroup.keeperID }!.width == 640, "Empfehlung bevorzugt höchste Auflösung")
        let v1 = source.appendingPathComponent("Video.mov"); let v2 = nested.appendingPathComponent("Video-klein.mov")
        try await video(v1, width: 320, height: 240); try await video(v2, width: 160, height: 120)
        let videos = try await scanner.scan(sources: sources, archive: archive, similar: true, threshold: 0.4, rule: .quality) { _ in }
        try require(videos.groups.contains { !$0.exact && $0.files.allSatisfy { $0.kind == .video } && $0.files.count == 2 }, "Videovergleich erkennt zwei Auflösungen anhand dreier Frames")
        try require(!isInside(URL(fileURLWithPath: "/tmp/a-other/x"), URL(fileURLWithPath: "/tmp/a")), "Pfadprüfung berücksichtigt Ordnergrenzen")
        print("Alle Kernprüfungen erfolgreich.")
    }
}
