import Foundation

@main struct ReviewChecks {
    @MainActor static func main() throws {
        let model = AppModel(loadDefaults: false)
        func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
            guard value() else { throw NSError(domain: "ReviewChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
            print("PASS: \(message)")
        }
        func group(_ name: String) -> DuplicateGroup {
            let files = (1...3).map { number in
                MediaFile(url: URL(fileURLWithPath: "/test/\(name)/\(number).jpg"), sourceID: UUID(), relativePath: "\(number).jpg", kind: .image, bytes: Int64(number * 100), modified: .now, created: Date(timeIntervalSince1970: Double(number)), width: number * 100, height: number * 100)
            }
            return DuplicateGroup(files: files, exact: true, keeperID: files[2].id, selected: Set(files.prefix(2).map(\.id)))
        }
        let a = group("A"), b = group("B"), c = group("C")
        model.groups = [a, b, c]; model.selectGroup(a.id)
        try require(model.filter == "Ungeprüft" && model.visibleGroups.count == 3, "Standardansicht ist die offene Warteschlange")
        model.chooseVersion(2)
        try require(model.groups[0].keeperID == a.files[1].id && model.groups[0].selected == Set([a.files[0].id, a.files[2].id]), "Ziffer wählt Behalten und schlägt übrige Versionen zur Ablage vor")
        model.approveCurrent()
        try require(model.groups[0].reviewed && model.selectedGroup == b.id && model.visibleGroups.count == 2, "Freigeben entfernt die Gruppe aus der Warteschlange und springt weiter")
        model.undoReview()
        try require(!model.groups[0].reviewed && model.selectedGroup == a.id && model.groups[0].keeperID == a.files[1].id, "Rückgängig stellt Freigabe und vorherige Gruppe wieder her")
        model.undoReview()
        try require(model.groups[0].keeperID == a.keeperID && model.groups[0].selected == a.selected, "Mehrstufiges Rückgängig stellt die Dateiauswahl wieder her")
        model.deferCurrent()
        try require(model.deferredCount == 1 && model.selectedGroup == b.id && model.visibleGroups.count == 2 && model.selectedFiles.isEmpty, "Zurückstellen entfernt nur aus der offenen Warteschlange, ohne Freigabe")
        model.approveCurrent(keepAll: true)
        try require(model.groups[1].reviewed && model.groups[1].selected.isEmpty && model.selectedFiles.isEmpty && model.selectedGroup == c.id, "Alle behalten erledigt die Gruppe ohne Dateien zur Ablage")
        model.approveCurrent()
        try require(model.selectedGroup == nil && model.reviewedCount == 2 && model.deferredCount == 1, "Letzte offene Gruppe endet ohne erneute Auswahl erledigter Gruppen")
        model.undoReview()
        try require(model.selectedGroup == c.id && model.visibleGroups.count == 1, "Rückgängig funktioniert auch bei leerer Warteschlange")
        model.filter = "Zurückgestellt"; model.reconcileSelection()
        try require(model.selectedGroup == a.id, "Zurückgestellte Gruppen lassen sich gezielt fortsetzen")
        model.approveCurrent()
        try require(!model.groups[0].deferred && model.groups[0].reviewed, "Zurückgestellte Gruppe kann freigegeben werden")
        model.undoReview()
        try require(model.filter == "Zurückgestellt" && model.groups[0].deferred && model.selectedGroup == a.id, "Rückgängig stellt Zurückstellung und Filter wieder her")
        model.groups = [a, b, c]; model.resetReview(); model.filter = "Ungeprüft"; model.selectGroup(c.id)
        model.approveCurrent()
        try require(model.selectedGroup == a.id, "Automatisches Weitergehen findet auch frühere offene Gruppen")
        model.navigate(1)
        try require(model.selectedGroup == b.id, "Pfeilnavigation folgt der gefilterten Warteschlange")
        model.search = "/A/"; model.reconcileSelection(); model.approveCurrent()
        try require(model.selectedGroup == nil && !model.groups[1].reviewed, "Automatisches Weitergehen respektiert die Suchauswahl")
        model.undoReview(); model.search = ""; model.selectGroup(b.id)
        model.focusFile(-1)
        try require(model.focusedFile?.id == b.files[1].id, "Dateifokus lässt sich unabhängig von der Auswahl bewegen")
        model.applyRule(.oldest)
        try require(model.groups.allSatisfy { !$0.reviewed && !$0.deferred && $0.keeperID == $0.files[0].id }, "Regelwechsel setzt vorherige Freigaben zurück")
        model.undoReview()
        try require(model.rule == .quality && model.groups[2].reviewed, "Rückgängig stellt Regel und Freigaben zusammen wieder her")
        let before = model.reviewHistory.count
        model.busy = true; model.approveCurrent(); model.deferCurrent(); model.chooseVersion(1); model.undoReview()
        try require(model.reviewHistory.count == before, "Während Dateioperationen sind Prüfentscheidungen gesperrt")
        model.busy = false
        model.resetReview()
        try require(!model.canUndoReview && model.selectedGroup == nil, "Neuer Scan oder geänderte Quellen verwerfen alte Entscheidungshistorie")
        print("Alle Warteschlangenprüfungen erfolgreich.")
    }
}
