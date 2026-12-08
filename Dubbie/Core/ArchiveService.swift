import Foundation

actor ArchiveService {
    enum Failure: LocalizedError {
        case unsafe(String)
        var errorDescription: String? { if case let .unsafe(message) = self { return message }; return nil }
    }
    struct Outcome { var moved: Set<String>; var issues: [String]; var journal: URL }
    static func validate(_ file: MediaFile) throws {
        let values = try file.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true, Int64(values.fileSize ?? -1) == file.bytes, values.contentModificationDate == file.modified else {
            throw Failure.unsafe(String(localized: "File changed since the scan: \(file.url.path)"))
        }
    }
    private func save(_ journal: MoveJournal, to url: URL) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(journal).write(to: url, options: .atomic)
    }
    func move(groups: [DuplicateGroup], sources: [SourceFolder], archive: URL,
              progress: @escaping @Sendable (String) async -> Void) async throws -> Outcome {
        guard !sources.contains(where: { isInside(archive, $0.url) || isInside($0.url, archive) }) else {
            throw Failure.unsafe(String(localized: "Archive and source folders must not contain each other."))
        }
        let fm = FileManager.default
        let session = archive.appendingPathComponent("Dubbie-\(ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-"))-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: session, withIntermediateDirectories: false)
        let journalURL = session.appendingPathComponent("Dubbie-Protokoll.json")
        var journal = MoveJournal()
        try save(journal, to: journalURL)
        var moved = Set<String>(); var issues: [String] = []
        // The state values written to the log are part of its format and are not translated.
        for group in groups where group.reviewed && !group.selected.isEmpty {
            if Task.isCancelled { break }
            guard let keeper = group.files.first(where: { $0.id == group.keeperID }), !group.selected.contains(keeper.id) else {
                issues.append(String(localized: "Invalid selection: one version has to be kept.")); continue
            }
            for file in group.files where group.selected.contains(file.id) {
                if Task.isCancelled { break }
                await progress(file.url.path)
                do {
                    try Self.validate(keeper)
                    try Self.validate(file)
                    guard let source = sources.first(where: { $0.id == file.sourceID }), isInside(file.url, source.url) else {
                        throw Failure.unsafe(String(localized: "The source file is outside the approved folder."))
                    }
                    let sourceName = source.url.lastPathComponent + "-" + source.id.uuidString.prefix(8)
                    let target = session.appendingPathComponent(sourceName).appendingPathComponent(file.relativePath)
                    guard isInside(target, session), !fm.fileExists(atPath: target.path) else { throw Failure.unsafe(String(localized: "The destination already exists or is invalid: \(target.path)")) }
                    let digest = try MediaScanner.digest(file.url)
                    // Validate the retained version by reading it before removing another copy.
                    let keeperDigest = try MediaScanner.digest(keeper.url)
                    if group.exact && keeperDigest != digest { throw Failure.unsafe(String(localized: "Original and duplicate no longer match.")) }
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    journal.records.append(.init(original: file.url, destination: target, digest: digest, state: "geplant"))
                    let index = journal.records.count - 1
                    try save(journal, to: journalURL)
                    try fm.copyItem(at: file.url, to: target)
                    guard try MediaScanner.digest(target) == digest else { throw Failure.unsafe(String(localized: "Checksum of the archive copy does not match: \(target.path)")) }
                    journal.records[index].state = "Kopie verifiziert"
                    try save(journal, to: journalURL)
                    try Self.validate(file); try Self.validate(keeper)
                    guard try MediaScanner.digest(file.url) == digest else { throw Failure.unsafe(String(localized: "The source file changed while it was being copied.")) }
                    try Task.checkCancellation()
                    try fm.removeItem(at: file.url)
                    moved.insert(file.id)
                    journal.records[index].state = "verschoben"
                    try save(journal, to: journalURL)
                } catch is CancellationError { break }
                catch { issues.append("\(file.url.path): \(error.localizedDescription)") }
            }
        }
        return Outcome(moved: moved, issues: issues, journal: journalURL)
    }
    func restore(journalURL: URL, authorizedSources: [URL], progress: @escaping @Sendable (String) async -> Void) async throws -> [String] {
        var journal = try JSONDecoder().decode(MoveJournal.self, from: Data(contentsOf: journalURL))
        guard journal.version == 1 else { throw Failure.unsafe(String(localized: "Unknown log version.")) }
        let session = journalURL.deletingLastPathComponent()
        var issues: [String] = []
        for index in journal.records.indices {
            if Task.isCancelled { break }
            let record = journal.records[index]
            guard record.state != "wiederhergestellt" else { continue }
            await progress(record.original.path)
            do {
                guard authorizedSources.contains(where: { isInside(record.original, $0) }), isInside(record.destination, session), !isInside(record.original, session) else {
                    throw Failure.unsafe(String(localized: "Original location not approved or archive path invalid."))
                }
                guard !FileManager.default.fileExists(atPath: record.original.path) else {
                    throw Failure.unsafe(String(localized: "The original path is occupied; it will not be overwritten."))
                }
                guard try MediaScanner.digest(record.destination) == record.digest else { throw Failure.unsafe(String(localized: "The archive copy was changed.")) }
                try FileManager.default.createDirectory(at: record.original.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: record.destination, to: record.original)
                guard try MediaScanner.digest(record.original) == record.digest else { throw Failure.unsafe(String(localized: "The restored copy could not be verified.")) }
                journal.records[index].state = "wiederhergestellt"
                try save(journal, to: journalURL)
                // The verified archive copy intentionally remains available.
            } catch { issues.append("\(record.original.path): \(error.localizedDescription)") }
        }
        return issues
    }
}
