import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum ReviewFilter: CaseIterable, Identifiable {
    case unreviewed, deferred, all, exact, similar, reviewed
    var id: Self { self }
    var title: String {
        switch self {
        case .unreviewed: String(localized: "Unreviewed")
        case .deferred: String(localized: "Postponed")
        case .all: String(localized: "All groups")
        case .exact: String(localized: "Exact duplicates")
        case .similar: String(localized: "Similar media")
        case .reviewed: String(localized: "Reviewed")
        }
    }
}

@MainActor @Observable final class AppModel {
    var sources: [SourceFolder] = []
    var archive: SourceFolder?
    var groups: [DuplicateGroup] = []
    var selectedGroup: UUID?
    var focusedFileID: String?
    var filter = ReviewFilter.unreviewed
    var search = ""
    struct ReviewUndo {
        var groups: [DuplicateGroup]
        var selection: UUID?
        var focus: String?
        var filter: ReviewFilter
        var search: String
        var rule: KeepRule
    }
    var reviewHistory: [ReviewUndo] = []
    var canUndoReview: Bool { !busy && !reviewHistory.isEmpty }
    var reviewedCount: Int { groups.filter(\.reviewed).count }
    var deferredCount: Int { groups.filter { $0.deferred && !$0.reviewed }.count }
    var visibleGroups: [DuplicateGroup] {
        groups.filter { group in
            let matches: Bool
            switch filter {
            case .unreviewed: matches = !group.reviewed && !group.deferred
            case .deferred: matches = group.deferred && !group.reviewed
            case .reviewed: matches = group.reviewed
            case .exact: matches = group.exact
            case .similar: matches = !group.exact
            case .all: matches = true
            }
            return matches && (search.isEmpty || group.files.contains { $0.url.path.localizedCaseInsensitiveContains(search) })
        }
    }
    var currentGroup: DuplicateGroup? { groups.first { $0.id == selectedGroup } }
    var focusedFile: MediaFile? {
        guard let group = currentGroup else { return nil }
        return group.files.first { $0.id == focusedFileID } ?? group.files.first { $0.id == group.keeperID }
    }
    var similar = true
    var threshold: Double = 0.4
    var rule: KeepRule = .quality
    var busy = false
    var phase = String(localized: "Ready")
    var path = ""
    var completed = 0
    var total = 0
    var scanned = 0
    var issues: [String] = []
    var message: String?
    var journalURL: URL?
    var task: Task<Void, Never>?
    private let scanner = MediaScanner()
    private let archiver = ArchiveService()
    var selectedFiles: [MediaFile] { groups.filter(\.reviewed).flatMap { g in g.files.filter { g.selected.contains($0.id) } } }
    var selectedBytes: Int64 { selectedFiles.reduce(0) { $0 + $1.bytes } }
    init(loadDefaults: Bool = true) {
        guard loadDefaults else { return }
        if let data = UserDefaults.standard.data(forKey: "sources"), let saved = try? JSONDecoder().decode([SourceFolder].self, from: data) {
            sources = saved.map { var s = $0; s.resolve(); return s }
        }
        if let data = UserDefaults.standard.data(forKey: "archive"), var saved = try? JSONDecoder().decode(SourceFolder.self, from: data) { saved.resolve(); archive = saved }
    }
    func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(sources), forKey: "sources")
        UserDefaults.standard.set(try? JSONEncoder().encode(archive), forKey: "archive")
    }
    func addSources() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = true; panel.message = String(localized: "Choose local folders or network shares mounted in the Finder.")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if sources.contains(where: { isInside(url, $0.url) || isInside($0.url, url) }) { message = String(localized: "Overlapping sources are not added: \(url.path)"); continue }
            if let archive, isInside(url, archive.url) || isInside(archive.url, url) { message = String(localized: "Source and archive must not overlap."); continue }
            sources.append(SourceFolder(url: url))
        }
        groups = []; resetReview(); persist()
    }
    func chooseArchive() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.message = String(localized: "Choose a separate archive folder outside the sources.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard !sources.contains(where: { isInside(url, $0.url) || isInside($0.url, url) }) else { message = String(localized: "The archive must be outside all sources."); return }
        archive = SourceFolder(url: url); persist()
    }
    func scopes() -> [URL] {
        (sources.map(\.url) + [archive?.url].compactMap { $0 }).filter { $0.startAccessingSecurityScopedResource() }
    }
    func scan() {
        guard !busy, !sources.isEmpty else { return }
        resetReview(); filter = .unreviewed; search = ""
        busy = true; groups = []; selectedGroup = nil; issues = []; scanned = 0; completed = 0; total = 0; phase = String(localized: "Searching folders")
        let access = scopes(); let inputs = sources; let archiveURL = archive?.url
        let similar = similar; let threshold = Float(threshold); let rule = rule
        task = Task {
            defer { access.forEach { $0.stopAccessingSecurityScopedResource() }; busy = false; path = "" }
            do {
                let result = try await scanner.scan(sources: inputs, archive: archiveURL, similar: similar, threshold: threshold, rule: rule) { p in
                    await self.update(p)
                }
                groups = result.groups; issues = result.issues; scanned = result.count; selectedGroup = groups.first?.id
                phase = String(localized: "Scan finished")
            } catch is CancellationError { phase = String(localized: "Scan cancelled") }
            catch { phase = String(localized: "Scan failed"); message = error.localizedDescription }
        }
    }
    func update(_ p: ScanProgress) { phase = p.phase; completed = p.completed; total = p.total; path = p.path }
    func remember(_ changed: [DuplicateGroup]) {
        reviewHistory.append(.init(groups: changed, selection: selectedGroup, focus: focusedFileID, filter: filter, search: search, rule: rule))
    }
    func resetReview() {
        reviewHistory = []; focusedFileID = nil; selectedGroup = nil
    }
    func selectGroup(_ id: UUID?) {
        selectedGroup = id
        focusedFileID = currentGroup?.keeperID
    }
    func reconcileSelection() {
        if !visibleGroups.contains(where: { $0.id == selectedGroup }) { selectGroup(visibleGroups.first?.id) }
    }
    func navigate(_ offset: Int) {
        guard !busy else { return }
        let queue = visibleGroups
        guard !queue.isEmpty else { selectGroup(nil); return }
        guard let index = queue.firstIndex(where: { $0.id == selectedGroup }) else { selectGroup(queue.first?.id); return }
        let next = min(max(index + offset, 0), queue.count - 1)
        selectGroup(queue[next].id)
    }
    func focusFile(_ offset: Int) {
        guard !busy, let group = currentGroup, !group.files.isEmpty else { return }
        let index = group.files.firstIndex { $0.id == focusedFile?.id } ?? 0
        focusedFileID = group.files[min(max(index + offset, 0), group.files.count - 1)].id
    }
    func advance(after id: UUID) {
        // Continue in scan order, wrapping to earlier unfinished groups when needed.
        guard let index = groups.firstIndex(where: { $0.id == id }) else { reconcileSelection(); return }
        let candidates = Set(visibleGroups.filter { !$0.reviewed && (!$0.deferred || filter == .deferred) && $0.id != id }.map(\.id))
        let order = Array(groups.dropFirst(index + 1)) + Array(groups.prefix(index))
        selectGroup(order.first { candidates.contains($0.id) }?.id)
    }
    func approveCurrent(keepAll: Bool = false) {
        guard !busy, let i = groups.firstIndex(where: { $0.id == selectedGroup }) else { return }
        let id = groups[i].id
        remember([groups[i]])
        if keepAll { groups[i].selected = [] }
        groups[i].reviewed = true; groups[i].deferred = false
        advance(after: id)
    }
    func deferCurrent() {
        guard !busy, let i = groups.firstIndex(where: { $0.id == selectedGroup }) else { return }
        let id = groups[i].id
        remember([groups[i]])
        groups[i].reviewed = false; groups[i].deferred = true
        advance(after: id)
    }
    func undoReview() {
        guard !busy, let entry = reviewHistory.popLast() else { return }
        for previous in entry.groups {
            if let i = groups.firstIndex(where: { $0.id == previous.id }) { groups[i] = previous }
        }
        filter = entry.filter; search = entry.search; rule = entry.rule
        selectGroup(entry.selection); focusedFileID = entry.focus
    }
    func applyRule(_ newRule: KeepRule) {
        guard !busy else { return }
        if !groups.isEmpty { remember(groups) }
        rule = newRule
        for i in groups.indices {
            let best = DuplicateGroup.preferred(groups[i].files, rule: rule)
            groups[i].keeperID = best.id
            groups[i].selected = Set(groups[i].files.filter { $0.id != best.id }.map(\.id))
            groups[i].reviewed = false; groups[i].deferred = false
        }
        reconcileSelection()
    }
    func keep(_ file: MediaFile, groupID: UUID) {
        guard !busy, let i = groups.firstIndex(where: { $0.id == groupID }), groups[i].files.contains(where: { $0.id == file.id }) else { return }
        remember([groups[i]])
        groups[i].keeperID = file.id
        groups[i].selected = Set(groups[i].files.filter { $0.id != file.id }.map(\.id))
        groups[i].reviewed = false; groups[i].deferred = false
        focusedFileID = file.id
    }
    func chooseVersion(_ number: Int) {
        guard let group = currentGroup, group.files.indices.contains(number - 1) else { return }
        keep(group.files[number - 1], groupID: group.id)
    }
    func toggle(_ file: MediaFile, groupID: UUID) {
        guard !busy, let i = groups.firstIndex(where: { $0.id == groupID }), groups[i].keeperID != file.id else { return }
        remember([groups[i]])
        if groups[i].selected.contains(file.id) { groups[i].selected.remove(file.id) } else { groups[i].selected.insert(file.id) }
        groups[i].reviewed = false; groups[i].deferred = false
    }
    func move() {
        guard !busy, let archive, !selectedFiles.isEmpty else { return }
        let pending = groups.filter(\.reviewed); let inputs = sources; let access = scopes()
        reviewHistory = []
        busy = true; phase = String(localized: "Archiving files safely"); total = 0
        task = Task {
            defer { access.forEach { $0.stopAccessingSecurityScopedResource() }; busy = false; path = "" }
            do {
                let result = try await archiver.move(groups: pending, sources: inputs, archive: archive.url) { p in await self.setPath(p) }
                journalURL = result.journal; issues += result.issues
                for i in groups.indices {
                    groups[i].files.removeAll { result.moved.contains($0.id) }
                    let attempted = groups[i].reviewed && !groups[i].selected.isEmpty
                    groups[i].selected.subtract(result.moved)
                    if attempted { groups[i].reviewed = false }
                }
                groups.removeAll { $0.files.count < 2 }; reconcileSelection()
                phase = String(localized: "\(result.moved.count) files archived")
                message = [String(localized: "\(result.moved.count) files moved. The log is in the archive."), result.issues.isEmpty ? nil : String(localized: "Please check the notes.")].compactMap { $0 }.joined(separator: " ")
            } catch { message = error.localizedDescription; phase = String(localized: "Archiving stopped") }
        }
    }
    func setPath(_ p: String) { path = p }
    func restore() {
        guard !busy else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.message = String(localized: "Choose the Dubbie session folder that contains Dubbie-Protokoll.json. The original folders must be added as sources.")
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let access = scopes(); let extra = folder.startAccessingSecurityScopedResource(); let roots = sources.map(\.url)
        reviewHistory = []
        busy = true; phase = String(localized: "Restoring originals"); total = 0
        task = Task {
            defer { access.forEach { $0.stopAccessingSecurityScopedResource() }; if extra { folder.stopAccessingSecurityScopedResource() }; busy = false; path = "" }
            do {
                let warnings = try await archiver.restore(journalURL: folder.appendingPathComponent("Dubbie-Protokoll.json"), authorizedSources: roots) { p in await self.setPath(p) }
                issues += warnings; groups = []; phase = String(localized: "Restore finished")
                message = warnings.isEmpty ? String(localized: "Originals restored. The archive copies are kept.") : String(localized: "Restore finished. Please check the notes.")
            } catch { message = error.localizedDescription; phase = String(localized: "Restore failed") }
        }
    }
}
