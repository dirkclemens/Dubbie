import SwiftUI
import AppKit

struct ContentView: View {
    @State private var model = AppModel()
    @State private var confirmMove = false
    @State private var showIssues = false
    @State private var previewFile: MediaFile?
    private var visibleGroups: [DuplicateGroup] { model.visibleGroups }
    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 235, ideal: 270, max: 330)
        } detail: {
            VStack(spacing: 0) {
                summary
                Divider()
                if model.busy { progress.padding(20) }
                if model.groups.isEmpty {
                    emptyState
                } else {
                    HSplitView {
                        groupList.frame(minWidth: 240, idealWidth: 290, maxWidth: 360)
                        if let id = model.selectedGroup, let index = model.groups.firstIndex(where: { $0.id == id }) {
                            detail(model.groups[index]).frame(minWidth: 480)
                        } else {
                            queueEmptyState
                        }
                    }
                }
                Divider()
                footer
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 1060, minHeight: 700)
        .navigationTitle("Dubbie")
        .background(ReviewKeyboard(handle: handleReviewKey).frame(width: 0, height: 0))
        .onChange(of: model.filter) { model.reconcileSelection() }
        .onChange(of: model.search) { model.reconcileSelection() }
        .toolbar {
            ToolbarItem {
                Button { model.undoReview() } label: { Label("Entscheidung rückgängig", systemImage: "arrow.uturn.backward.circle") }
                    .disabled(!model.canUndoReview)
                    .help("Letzte Prüfentscheidung rückgängig (⌘Z)")
            }
            ToolbarItem {
                Button { model.restore() } label: { Label("Wiederherstellen", systemImage: "arrow.uturn.backward") }
                    .disabled(model.busy || model.sources.isEmpty)
            }
            ToolbarItem {
                Button { showIssues = true } label: { Label("\(model.issues.count) Hinweise", systemImage: "exclamationmark.bubble") }
                    .disabled(model.issues.isEmpty)
            }
        }
        .alert("Hinweis", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: { Text(model.message ?? "") }
        .sheet(item: $previewFile) { file in
            VStack(spacing: 0) {
                HStack {
                    Text(file.url.lastPathComponent).font(.headline)
                    Spacer()
                    Button("Schließen") { previewFile = nil }.keyboardShortcut(.cancelAction)
                }.padding(16)
                MediaQuickLook(url: file.url, sources: model.sources).frame(minWidth: 700, minHeight: 500)
            }
        }
        .sheet(isPresented: $confirmMove) { moveConfirmation }
        .sheet(isPresented: $showIssues) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Hinweise zum Durchlauf").font(.title2.bold())
                Text("Nicht lesbare oder veränderte Dateien werden übersprungen.").foregroundStyle(.secondary)
                ScrollView { Text(model.issues.joined(separator: "\n\n")).font(.system(.body, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                HStack { Spacer(); Button("Schließen") { showIssues = false }.keyboardShortcut(.defaultAction) }
            }.padding(24).frame(width: 720, height: 480)
        }
    }
    private func handleReviewKey(_ event: NSEvent) -> Bool {
        guard !model.busy, !confirmMove, !showIssues, previewFile == nil, model.message == nil else { return false }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let text = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if modifiers == .command && text == "z" {
            guard model.canUndoReview else { return false }
            model.undoReview(); return true
        }
        guard modifiers.isEmpty, !event.isARepeat, model.currentGroup != nil else { return false }
        switch event.keyCode {
        case 36, 76: model.approveCurrent()
        case 123: model.navigate(-1)
        case 124: model.navigate(1)
        case 125: model.focusFile(1)
        case 126: model.focusFile(-1)
        case 49: previewFile = model.focusedFile
        default:
            if text == "s" { model.deferCurrent() }
            else if text == "k" { model.approveCurrent(keepAll: true) }
            else if let number = Int(text), (1...9).contains(number) { model.chooseVersion(number) }
            else { return false }
        }
        return true
    }
    private var queueEmptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle").font(.system(size: 48, weight: .light)).foregroundStyle(.teal)
            Text(model.filter == "Ungeprüft" && model.search.isEmpty ? "Prüfwarteschlange erledigt" : "Keine weitere Gruppe in dieser Ansicht").font(.title2.bold())
            Text("\(model.reviewedCount) von \(model.groups.count) geprüft · \(model.deferredCount) zurückgestellt").foregroundStyle(.secondary)
            if model.deferredCount > 0 {
                Button("Zurückgestellte Gruppen prüfen") { model.search = ""; model.filter = "Zurückgestellt"; model.reconcileSelection() }
            }
            Button("Letzte Entscheidung rückgängig (⌘Z)") { model.undoReview() }.disabled(!model.canUndoReview)
            Text("Freigegebene Dateien werden erst mit „Auswahl ablegen“ verschoben.").font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(24)
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: "square.stack.3d.up.fill").font(.system(size: 30)).foregroundStyle(.teal)
                VStack(alignment: .leading) { Text("Dubbie").font(.title.bold()); Text("Mehr Überblick. Weniger doppelt.").font(.caption).foregroundStyle(.secondary) }
            }.padding(.top, 8)
            VStack(alignment: .leading, spacing: 10) {
                sectionLabel("QUELLORDNER", symbol: "folder")
                if model.sources.isEmpty { Text("Füge deine Fotosammlungen und Videomediatheken hinzu.").font(.callout).foregroundStyle(.secondary) }
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.sources) { source in
                            HStack(alignment: .top) {
                                Image(systemName: source.url.path.hasPrefix("/Volumes/") ? "externaldrive.connected.to.line.below" : "folder.fill").foregroundStyle(.teal)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(source.url.lastPathComponent).font(.callout.weight(.medium))
                                    Text(source.url.path).font(.caption2).foregroundStyle(.secondary).lineLimit(2).help(source.url.path)
                                }
                                Spacer(minLength: 0)
                                Button {
                                    model.sources.removeAll { $0.id == source.id }; model.groups = []; model.resetReview(); model.persist()
                                } label: { Image(systemName: "xmark").font(.caption) }.buttonStyle(.plain).disabled(model.busy)
                            }.padding(10).background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
                        }
                    }
                }.frame(maxHeight: 190)
                Button { model.addSources() } label: { Label("Ordner hinzufügen", systemImage: "plus") }.disabled(model.busy)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                sectionLabel("VERGLEICH", symbol: "slider.horizontal.3")
                Toggle("Ähnliche Medien erkennen", isOn: $model.similar)
                if model.similar {
                    Text("Bilder sowie drei Vergleichsbilder pro Video. Ähnlichkeit ist ein Vorschlag.").font(.caption).foregroundStyle(.secondary)
                    HStack { Text("Streng"); Slider(value: $model.threshold, in: 0.15...0.5); Text("Tolerant") }.font(.caption)
                }
                Picker("Bevorzugen", selection: Binding(get: { model.rule }, set: { model.applyRule($0) })) { ForEach(KeepRule.allCases) { Text($0.rawValue).tag($0) } }

                Text("Qualität wird anhand von Auflösung und Dateigröße geschätzt.").font(.caption).foregroundStyle(.secondary)
            }.disabled(model.busy)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                sectionLabel("ABLAGE", symbol: "archivebox")
                if let archive = model.archive {
                    Text(archive.url.path).font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
                } else { Text("Separaten Ordner zum Aufbewahren der aussortierten Dateien wählen.").font(.caption).foregroundStyle(.secondary) }
                Button(model.archive == nil ? "Ablageordner wählen …" : "Ablageordner ändern …") { model.chooseArchive() }.disabled(model.busy)
            }
            Spacer(minLength: 0)
            Text("Alles bleibt auf deinen Laufwerken.\nKeine Uploads. Kein endgültiges Löschen.").font(.caption2).foregroundStyle(.secondary)
            Button { model.scan() } label: {
                Label(model.groups.isEmpty ? "Sammlung scannen" : "Erneut scannen", systemImage: "magnifyingglass").frame(maxWidth: .infinity).padding(.vertical, 6)
            }.buttonStyle(.borderedProminent).tint(.teal).disabled(model.sources.isEmpty || model.busy).keyboardShortcut("r", modifiers: .command)
        }.padding(20)
    }
    private func sectionLabel(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
    }
    private var summary: some View {
        HStack(spacing: 28) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Platz für die besten Erinnerungen.").font(.system(size: 23, weight: .semibold))
                Text(model.groups.isEmpty ? "Finde doppelte Dateien und ähnliche Versionen in deiner Sammlung." : "Prüfe die Vorschläge. Du entscheidest, welche Dateien bleiben.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            stat("\(model.scanned)", "Medien")
            stat("\(model.groups.count)", "Gruppen")
            stat(byteLabel(model.selectedBytes), "zur Ablage", color: .teal)
        }.padding(24)
    }
    private func stat(_ value: String, _ label: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(value).font(.title2.monospacedDigit().weight(.semibold)).foregroundStyle(color); Text(label).font(.caption).foregroundStyle(.secondary) }
    }
    private var progress: some View {
        HStack(spacing: 16) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 5) {
                HStack { Text(model.phase).font(.callout.bold()); Spacer(); if model.total > 0 { Text("\(model.completed) / \(model.total)").font(.caption.monospacedDigit()) } }
                if model.total > 0 { ProgressView(value: Double(model.completed), total: Double(max(1, model.total))).tint(.teal) }
                Text(model.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Button("Abbrechen") { model.task?.cancel() }
        }.padding(14).background(.teal.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
    private var emptyState: some View {
        VStack(spacing: 22) {
            Image(systemName: model.scanned > 0 ? "checkmark.seal" : "photo.stack").font(.system(size: 64, weight: .ultraLight)).foregroundStyle(.teal)
            Text(model.scanned > 0 ? "Keine Vergleichsgruppen vorhanden" : "Deine Sammlung. Ein klarer Überblick.").font(.title2.weight(.semibold))
            Text(model.scanned > 0 ? "Für diese Einstellungen wurden keine weiteren Duplikate gefunden. Hinweise können übersprungene Dateien enthalten." : "1. Quellordner hinzufügen\n2. Bilder und Videos vergleichen\n3. Auswahl prüfen und nachvollziehbar ablegen")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(8).frame(maxWidth: 480)
            Text("Netzwerkfreigaben zuerst im Finder verbinden.\nVersteckte Dateien, Pakete und symbolische Links werden übersprungen.").font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(30)
    }
    private var groupList: some View {
        VStack(spacing: 0) {
            Picker("Anzeigen", selection: $model.filter) {
                ForEach(["Ungeprüft", "Zurückgestellt", "Alle Gruppen", "Exakte Duplikate", "Ähnliche Medien", "Geprüft"], id: \.self) { Text($0) }
            }.labelsHidden().padding(12)
            TextField("Name oder Pfad suchen", text: $model.search).textFieldStyle(.roundedBorder).padding(.horizontal, 12).padding(.bottom, 10)
            List(visibleGroups, selection: Binding(get: { model.selectedGroup }, set: { model.selectGroup($0) })) { group in
                HStack(spacing: 12) {
                    thumbnail(group.files.first, size: 52)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(group.files.first?.url.lastPathComponent ?? "Gruppe").font(.callout.weight(.medium)).lineLimit(1)
                        Text("\(group.files.count) Versionen · \(byteLabel(group.savings))").font(.caption).foregroundStyle(.secondary)
                        Label(group.reviewed ? "Geprüft" : group.deferred ? "Zurückgestellt" : group.exact ? "Identischer Inhalt" : "Visuell ähnlich", systemImage: group.reviewed ? "checkmark.circle.fill" : group.deferred ? "clock" : group.exact ? "equal.circle" : "sparkles")
                            .font(.caption2).foregroundStyle(group.reviewed ? .teal : .secondary)
                    }
                }.padding(.vertical, 5).tag(group.id)
            }.listStyle(.sidebar)
        }.disabled(model.busy)
    }
    private func detail(_ group: DuplicateGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(group.exact ? "Identische Dateien" : "Ähnliche Versionen").font(.title2.bold())
                    Spacer()
                    Text("\(group.files.count) Dateien").foregroundStyle(.secondary)
                }
                Text(group.exact ? "SHA-256 stimmt überein. Wähle die Datei, die an ihrem jetzigen Ort bleiben soll." : "Optischer Vergleich liefert mögliche Versionen. Prüfe Motiv, Schnitt, Ton und Metadaten selbst; diese können sich unterscheiden.")
                    .font(.callout).foregroundStyle(.secondary)
            }.padding(22)
            Divider()
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(Array(group.files.enumerated()), id: \.element.id) { number, file in
                        fileCard(file, group: group, number: number + 1)
                    }
                }.padding(20)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button { model.navigate(-1) } label: { Image(systemName: "chevron.left") }.help("Vorherige Gruppe (←)")
                    Button { model.navigate(1) } label: { Image(systemName: "chevron.right") }.help("Nächste Gruppe (→)")
                    Button("Später · S") { model.deferCurrent() }
                    Button("Alle behalten · K") { model.approveCurrent(keepAll: true) }
                    Spacer(minLength: 0)
                }.controlSize(.small)
                HStack {
                    Text("\(group.selected.count) zur Ablage").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Freigeben & weiter ↵") { model.approveCurrent() }.buttonStyle(.borderedProminent).tint(.teal)
                }
                Text("1–9 Behalten · ↑↓ Datei · Leertaste Vorschau · ⌘Z Rückgängig").font(.caption2).foregroundStyle(.secondary)
            }.padding(16)
        }.disabled(model.busy)
    }
    private func fileCard(_ file: MediaFile, group: DuplicateGroup, number: Int) -> some View {
        let keeper = group.keeperID == file.id
        let selected = group.selected.contains(file.id)
        return HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 6) {
                Text(number <= 9 ? "\(number)" : "–").font(.caption.monospaced().bold()).foregroundStyle(.secondary)
                Button { model.focusedFileID = file.id; previewFile = file } label: { thumbnail(file, size: 118) }.buttonStyle(.plain).help("Große Vorschau (Leertaste)")
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(file.url.lastPathComponent).font(.headline).lineLimit(2).textSelection(.enabled)
                    Spacer()
                    if keeper { Label("Behalten", systemImage: "checkmark.seal.fill").font(.caption.bold()).foregroundStyle(.teal) }
                }
                Text(file.url.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(3)
                HStack(spacing: 12) {
                    Text(file.dimensions)
                    Text(byteLabel(file.bytes))
                    if file.kind == .video { Text(Duration.seconds(file.duration).formatted(.time(pattern: .hourMinuteSecond))) }
                }.font(.caption.monospacedDigit())
                Text("Erstellt \(file.created.formatted(date: .abbreviated, time: .omitted)) · Geändert \(file.modified.formatted(date: .abbreviated, time: .omitted))").font(.caption2).foregroundStyle(.secondary)
                HStack {
                    if !keeper {
                        Button("Diese behalten") { model.keep(file, groupID: group.id) }
                        Toggle("Ablegen", isOn: Binding(get: { selected }, set: { _ in model.toggle(file, groupID: group.id) })).toggleStyle(.checkbox)
                    }
                    Spacer()
                    Button { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } label: { Image(systemName: "folder") }.help("Im Finder zeigen")
                    Button { open(file) } label: { Image(systemName: file.kind == .video ? "play.circle" : "arrow.up.right.square") }.help("Öffnen")
                }.controlSize(.small)
            }
        }.padding(16).background(keeper ? Color.teal.opacity(0.07) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.focusedFile?.id == file.id ? Color.teal : keeper ? Color.teal.opacity(0.5) : Color.primary.opacity(0.08), lineWidth: model.focusedFile?.id == file.id ? 2 : 1))
            .simultaneousGesture(TapGesture().onEnded { model.focusedFileID = file.id })
    }
    private func open(_ file: MediaFile) {
        let access = model.scopes()
        NSWorkspace.shared.open(file.url)
        access.forEach { $0.stopAccessingSecurityScopedResource() }
    }
    private func thumbnail(_ file: MediaFile?, size: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.04))
            if let data = file?.thumbnail, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit()
            } else { Image(systemName: file?.kind == .video ? "film" : "photo").font(.title).foregroundStyle(.tertiary) }
        }.frame(width: size, height: size * 0.8).clipShape(RoundedRectangle(cornerRadius: 8))
    }
    private var footer: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Label(model.phase, systemImage: "externaldrive.badge.checkmark").font(.caption).foregroundStyle(.secondary)
                if !model.groups.isEmpty {
                    Text("\(model.reviewedCount) von \(model.groups.count) geprüft · \(model.deferredCount) zurückgestellt").font(.caption.monospacedDigit())
                }
            }
            Spacer()
            Text("\(model.selectedFiles.count) freigegeben · \(byteLabel(model.selectedBytes))").font(.callout.monospacedDigit())
            Button { confirmMove = true } label: { Label("Auswahl ablegen …", systemImage: "archivebox") }
                .buttonStyle(.borderedProminent).tint(.teal).disabled(model.busy || model.archive == nil || model.selectedFiles.isEmpty)
        }.padding(16)
    }
    private var moveConfirmation: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Auswahl in die Ablage verschieben", systemImage: "archivebox").font(.title2.bold())
            Text("\(model.selectedFiles.count) Dateien · \(byteLabel(model.selectedBytes))").font(.headline)
            Text("Nur freigegebene Gruppen werden verarbeitet. Nach einer verifizierten Kopie wird die jeweilige Quelldatei entfernt. Die als Behalten markierte Version bleibt am ursprünglichen Ort.")
            Text(model.archive?.url.path ?? "").font(.caption.monospaced()).textSelection(.enabled)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.selectedFiles) { file in Text(file.url.path).font(.caption).textSelection(.enabled) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 220)
            Text("Die Ablage erhält pro Quelle eine eindeutige Ordnerkennung und die ursprünglichen Unterordner. Ein JSON-Protokoll ermöglicht die Wiederherstellung.").font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Abbrechen") { confirmMove = false }.keyboardShortcut(.cancelAction); Button("Jetzt verschieben") { confirmMove = false; model.move() }.buttonStyle(.borderedProminent).tint(.teal) }
        }.padding(28).frame(width: 650)
    }
}
