import Foundation
import Darwin

struct SourceFolder: Identifiable, Codable, Hashable {
    var id = UUID()
    var url: URL
    var bookmark: Data?
    init(url: URL) {
        self.url = url
        bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }
    mutating func resolve() {
        guard let bookmark else { return }
        var stale = false
        if let resolved = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) {
            url = resolved
            if stale { self.bookmark = try? resolved.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) }
        }
    }
}

enum MediaKind: String, Codable { case image = "Bild", video = "Video" }
enum KeepRule: CaseIterable, Identifiable {
    case quality, oldest, largest
    var id: Self { self }
    var title: String {
        switch self {
        case .quality: String(localized: "Resolution & quality")
        case .oldest: String(localized: "Oldest file")
        case .largest: String(localized: "Largest file")
        }
    }
}
struct MediaFile: Identifiable, Codable, Hashable {
    var id: String { url.path }
    let url: URL
    let sourceID: UUID
    let relativePath: String
    let kind: MediaKind
    let bytes: Int64
    let modified: Date
    let created: Date
    var width = 0
    var height = 0
    var duration: Double = 0
    var digest = ""
    var thumbnail: Data?
    var pixels: Int64 { Int64(width) * Int64(height) }
    var dimensions: String { width > 0 ? "\(width) × \(height)" : String(localized: "Unknown resolution") }
}
struct DuplicateGroup: Identifiable {
    var id = UUID()
    var files: [MediaFile]
    var exact: Bool
    var keeperID: String
    var selected: Set<String>
    var reviewed = false
    var deferred = false
    var savings: Int64 { files.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.bytes } }
    static func preferred(_ files: [MediaFile], rule: KeepRule) -> MediaFile {
        files.sorted { a, b in
            switch rule {
            case .quality:
                if a.pixels != b.pixels { return a.pixels > b.pixels }
                if a.bytes != b.bytes { return a.bytes > b.bytes }
            case .oldest:
                if a.created != b.created { return a.created < b.created }
            case .largest:
                if a.bytes != b.bytes { return a.bytes > b.bytes }
            }
            return a.url.path < b.url.path
        }.first!
    }
}
struct ScanProgress: Sendable { var phase: String; var completed: Int; var total: Int; var path: String }
struct ScanResult { var groups: [DuplicateGroup]; var count: Int; var issues: [String] }
struct MoveRecord: Codable, Identifiable {
    var id = UUID()
    let original: URL
    let destination: URL
    let digest: String
    var state: String
}
struct MoveJournal: Codable {
    var version = 1
    var date = Date()
    var records: [MoveRecord] = []
}
func byteLabel(_ size: Int64) -> String { size == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
func isInside(_ child: URL, _ parent: URL) -> Bool {
    let c = canonicalPath(child)
    let p = canonicalPath(parent)
    return c == p || c.hasPrefix(p == "/" ? "/" : p + "/")
}

// Resolve the nearest existing ancestor, including for not-yet-created archive paths.
// Foundation may otherwise normalize /private/tmp differently for existing and absent URLs.
func canonicalPath(_ url: URL) -> String {
    var current = url.standardizedFileURL
    var suffix: [String] = []
    while true {
        if let pointer = realpath(current.path, nil) {
            defer { free(pointer) }
            var resolved = URL(fileURLWithPath: String(cString: pointer))
            for component in suffix.reversed() { resolved.appendPathComponent(component) }
            return resolved.path
        }
        if current.path == "/" { return url.standardizedFileURL.path }
        suffix.append(current.lastPathComponent)
        current.deleteLastPathComponent()
    }
}
