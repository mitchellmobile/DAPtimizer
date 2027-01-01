import SwiftUI
import AppKit

/// Finds music in different places on the Mac and copies it into one folder. The originals are only read.
@MainActor @Observable
final class GatherStore {
    struct Place: Identifiable, Hashable { let name, path: String; var on: Bool; var id: String { path } }
    struct Piece: Identifiable, Hashable {
        let by, album: String; let tagged: Bool; let bytes: Int64; let from: [String]
        let songs: [(file: String, title: String)]
        var id: String { "\(by)\u{1}\(album)\u{1}\(tagged)" }
        static func == (a: Piece, b: Piece) -> Bool { a.id == b.id }
        func hash(into h: inout Hasher) { h.combine(id) }
    }
    struct Results { let albums: [Piece]; let have, twice: Int; let skipped: [String: Int]; let free: Int64 }
    struct Done { let new: Int; let problems: [String]; let stopped: Bool }

    var places: [Place] = []
    var target = UserDefaults.standard.string(forKey: "gatherFolder") ?? "" { didSet { UserDefaults.standard.set(target, forKey: "gatherFolder") } }
    var found: Results?
    var wanted: Set<String> = []
    var busy: String?
    var progress: Double?
    var stopping = false
    var copying = false
    var done: Done?
    var undoFiles = 0
    var undoDate = ""
    var error: String?
    var note: String?
    var onFinish: (() -> Void)?
    @ObservationIgnored private var stdin: FileHandle?

    var picked: [Piece] { found?.albums.filter { wanted.contains($0.id) } ?? [] }

    func open(_ library: String?) async {
        guard busy == nil else { return }
        let key = "gatherLibrary", last = UserDefaults.standard.string(forKey: key)
        if let library {
            if target == last, library != last { target = library; found = nil }  // copies kept going into the library, so they follow it to its new folder
            UserDefaults.standard.set(library, forKey: key)
        }
        if target.isEmpty { target = library ?? FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0].appendingPathComponent("My Music").path }
        await run("places", quiet: true) { e in
            guard e["type"] as? String == "places" else { return }
            let now = (e["places"] as? [[String: Any]] ?? []).map { Place(name: $0["name"] as? String ?? "", path: $0["path"] as? String ?? "", on: $0["on"] as? Bool ?? false) }
            let old = self.places
            self.places = now.map { p in var p = p; if let o = old.first(where: { $0.path == p.path }) { p.on = o.on }; return p } + old.filter { o in !now.contains { $0.path == o.path } }
            let u = e["undo"] as? [String: Any]
            self.undoFiles = u?["files"] as? Int ?? 0; self.undoDate = u?["date"] as? String ?? ""
        }
    }

    func add() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true; p.prompt = "Add"; p.message = "Choose folders to look for music in."
        guard p.runModal() == .OK else { return }
        for u in p.urls {
            if let i = places.firstIndex(where: { $0.path == u.path }) { places[i].on = true } else { places.append(Place(name: u.lastPathComponent, path: u.path, on: true)) }
        }
    }

    func chooseTarget(_ library: String?) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = "Choose"; p.message = "Choose the folder all your music should go into. It can be a new one."
        p.directoryURL = URL(fileURLWithPath: target).deletingLastPathComponent()
        guard p.runModal() == .OK, let u = p.url else { return }
        target = u.path; found = nil
        Task { await open(library) }
    }

    func look() async {
        await run("look", ["places": places.filter(\.on).map(\.path)]) { e in
            guard e["type"] as? String == "looked" else { return }
            let albums = (e["albums"] as? [[String: Any]] ?? []).map { a in
                Piece(by: a["by"] as? String ?? "", album: a["album"] as? String ?? "", tagged: a["tagged"] as? Bool ?? true, bytes: (a["bytes"] as? NSNumber)?.int64Value ?? 0,
                      from: a["from"] as? [String] ?? [], songs: (a["songs"] as? [[Any]] ?? []).map { ($0.first as? String ?? "", $0.dropFirst().first as? String ?? "") })
            }
            self.found = Results(albums: albums, have: e["have"] as? Int ?? 0, twice: e["twice"] as? Int ?? 0, skipped: e["skipped"] as? [String: Int] ?? [:], free: (e["free"] as? NSNumber)?.int64Value ?? 0)
            self.wanted = Set(albums.filter(\.tagged).map(\.id))  // songs without tags may not be music, so they start unticked
        }
    }

    func gather() async {
        let songs = picked.flatMap { a in a.songs.map { [$0.file, a.by, a.album] } }
        guard !songs.isEmpty else { return }
        copying = true
        await run("gather", ["songs": songs]) { e in
            guard e["type"] as? String == "gathered" else { return }
            self.done = Done(new: e["new"] as? Int ?? 0, problems: e["problems"] as? [String] ?? [], stopped: e["stopped"] as? Bool ?? false)
        }
        copying = false
        if done != nil { found = nil }
        if let onFinish { onFinish() }
    }

    func undo() async {
        copying = true
        await run("undo") { e in
            guard e["type"] as? String == "ungathered" else { return }
            let kept = e["kept"] as? Int ?? 0
            self.note = "\(plural(e["gone"] as? Int ?? 0, "copy", "copies")) removed." + (kept > 0 ? " \(plural(kept, "file")) stayed, because \(kept == 1 ? "it changed" : "they changed") since or the original is gone." : "") + " Your original files weren't touched."
        }
        copying = false
        if let onFinish { onFinish() }
    }

    func stop() { stopping = true; try? stdin?.write(contentsOf: Data("stop\n".utf8)) }

    private func run(_ what: String, _ req: [String: Any]? = nil, quiet: Bool = false, handle: @escaping ([String: Any]) -> Void) async {
        guard busy == nil, !target.isEmpty else { return }
        if !quiet { busy = what == "undo" ? "Removing the copies" : "Getting started" }
        progress = nil; stopping = false
        var args = [what], file: URL?
        if let req, let d = try? JSONSerialization.data(withJSONObject: req) {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("daptimizer-\(UUID().uuidString).json")
            do { try d.write(to: u) } catch { self.error = error.localizedDescription; busy = nil; return }
            file = u; args += ["--list", u.path]
        }
        let failure = await launch("organize.py", target, args, started: { self.stdin = $0 }) { e, _ in
            if e["type"] as? String == "progress" {
                guard !quiet else { return }
                self.busy = e["text"] as? String ?? ""
                let n = e["n"] as? Double ?? 0, total = e["total"] as? Double ?? 0
                self.progress = total > 0 ? n / total : nil
            } else { handle(e) }
        }
        if let file { try? FileManager.default.removeItem(at: file) }
        stdin = nil
        if let failure, failure != "Stopped.", !quiet { error = failure }
        if !quiet { busy = nil }
    }
}

func plural(_ n: Int, _ one: String, _ many: String) -> String { "\(n.formatted()) \(n == 1 ? one : many)" }

struct GatherPage: View {
    @Bindable var store: Store
    @Bindable var g: GatherStore
    @State private var confirmUndo = false

    var body: some View {
        VStack(spacing: 0) {
            Group { if let f = g.found { results(f) } else { setup } }.frame(maxWidth: .infinity, maxHeight: .infinity)
            bar
        }
        .task(id: store.library) { await g.open(store.library) }
        .alert(g.done?.stopped == true ? "Stopped" : "Your music is together", isPresented: Binding(get: { g.done != nil }, set: { if !$0 { g.done = nil } })) {
            if (g.done?.new ?? 0) > 0 {
                Button(g.target == store.library ? "Show What Needs Work" : "Use as My Library") { use() }
            }
            Button("OK", role: .cancel) { if g.target == store.library { Task { await store.scan() } }; Task { await g.open(store.library) } }
        } message: {
            Text("\(plural(g.done?.new ?? 0, "song")) copied to \(name(g.target)). Your original files are still where they were."
                 + ((g.done?.problems.isEmpty ?? true) ? "" : "\n\n" + g.done!.problems.prefix(6).joined(separator: "\n") + (g.done!.problems.count > 6 ? "\nand \(g.done!.problems.count - 6) more" : "")))
        }
        .alert("Remove the copies from the last run?", isPresented: $confirmUndo) {
            Button("Remove Copies", role: .destructive) { Task { await g.undo(); if g.target == store.library { await store.scan() }; await g.open(store.library) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This deletes the \(plural(g.undoFiles, "file")) copied to \(name(g.target)) last time. Copies you've changed since are kept, and so is any copy whose original is gone.") }
        .alert("Done", isPresented: Binding(get: { g.note != nil }, set: { if !$0 { g.note = nil } })) { Button("OK") {} } message: { Text(g.note ?? "") }
        .alert("Something went wrong", isPresented: Binding(get: { g.error != nil }, set: { if !$0 { g.error = nil } })) { Button("OK") {} } message: { Text(g.error ?? "") }
    }

    func name(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }
    func short(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    func use() {
        store.filter = .needs
        if g.target == store.library { Task { await store.scan() } }
        else { store.open(g.target) }
    }

    // MARK: Where to look

    var setup: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Library location").font(.ui(size: 22))
                    Text("The folder that holds your music. DAPtimizer checks it, optimizes it and syncs it to your player.").foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                    folder(store.library == nil ? "None yet" : store.libraryName, store.library.map(short) ?? "Choose the folder that holds your music") {
                        Button(store.library == nil ? "Choose" : "Change") { store.chooseLibrary() }.accessibilityLabel("Change library location")
                    }.disabled(store.phase == .working).spot("folder").onDisappear { Tour.shared.spots["folder"] = nil }
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Bring your music together").font(.ui(size: 22))
                    Text("If your music is spread over several folders and drives, DAPtimizer can find it and copy it into one, sorted by artist and album. It skips songs you already have. The originals stay where they are.")
                        .foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Look in").font(.ui(size: 15))
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach($g.places) { $p in
                            Toggle(isOn: $p.on) {
                                HStack { Text(p.name).font(.ui(size: 15)); Spacer(); Text(short(p.path)).font(.ui(size: 13.5)).foregroundStyle(.quiet).lineLimit(1).truncationMode(.middle) }.contentShape(Rectangle())
                            }.toggleStyle(Tick()).padding(.horizontal, 14).padding(.vertical, 9)
                            if p.id != g.places.last?.id { Divider().padding(.leading, 14) }
                        }
                    }.background(Color.veil(0.05), in: Box(10))
                    Button("Add a Folder") { g.add() }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Copy what it finds to").font(.ui(size: 15))
                    folder(name(g.target), short(g.target) + (g.target == store.library ? ", your library" : "")) {
                        Button("Change") { g.chooseTarget(store.library) }.accessibilityLabel("Change where music is copied to")
                    }
                    Text("New albums go in Artist, Album, 01 Title.").font(.ui(size: 13.5)).foregroundStyle(.quiet)
                }
            }.frame(maxWidth: 620).padding(30).frame(maxWidth: .infinity)
        }.disabled(g.busy != nil)
    }

    /// A folder's name and place, with a button to pick another.
    func folder(_ name: String, _ place: String, @ViewBuilder button: () -> some View) -> some View {
        HStack {
            Image(systemName: "folder.fill").foregroundStyle(Color.amber)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.ui(size: 15))
                Text(place).font(.ui(size: 13.5)).foregroundStyle(.quiet)
            }.lineLimit(1).truncationMode(.middle)
            Spacer()
            button()
        }.padding(14).background(Color.veil(0.05), in: Box(10))
    }

    // MARK: What was found

    func results(_ f: GatherStore.Results) -> some View {
        let tagged = f.albums.filter(\.tagged), loose = f.albums.filter { !$0.tagged }, q = store.search.trimmingCharacters(in: .whitespaces)
        let shown = { (l: [GatherStore.Piece]) in q.isEmpty ? l : l.filter { $0.album.localizedStandardContains(q) || $0.by.localizedStandardContains(q) } }
        return VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.albums.isEmpty ? "Nothing new found" : "\(plural(tagged.count, "album")) found").font(.ui(size: 16))
                    Text(left(f)).font(.ui(size: 13.5)).foregroundStyle(.quiet)
                }
                Spacer()
                Button("Check All") { g.wanted.formUnion(shown(f.albums).map(\.id)) }.disabled(f.albums.isEmpty)
                Button("Uncheck All") { g.wanted.subtract(shown(f.albums).map(\.id)) }.disabled(g.wanted.isEmpty)
            }.controlSize(.small).padding(.horizontal, 20).padding(.vertical, 11).disabled(g.busy != nil)
            Divider()
            if f.albums.isEmpty { ContentUnavailableView("Nothing new found", systemImage: "checkmark.seal", description: Text(f.have > 0 ? "Everything in those places is already in \(name(g.target))." : "There's no music in those places that this app can read. Go back and add other folders.")) }
            else {
                List {
                    if !shown(tagged).isEmpty { Section("Albums") { ForEach(shown(tagged)) { row($0) } } }
                    if !shown(loose).isEmpty { Section("Songs without tags, sorted by folder") { ForEach(shown(loose)) { row($0) } } }
                }.scrollContentBackground(.hidden).font(.ui(size: 14)).disabled(g.busy != nil)
            }
        }
    }

    func left(_ f: GatherStore.Results) -> String {
        let s = f.skipped
        let parts = [f.have > 0 ? "\(plural(f.have, "song")) already there" : nil, f.twice > 0 ? "\(plural(f.twice, "extra copy", "extra copies")) left out" : nil,
                     s["unfinished"].map { "\(plural($0, "song")) in unfinished downloads" }, s["cloud"].map { "\($0) only in iCloud" }, s["unreadable"].map { "\($0) couldn't be read" }].compactMap { $0 }
        return parts.isEmpty ? "Untick anything you don't want" : parts.joined(separator: ", ")
    }

    func row(_ a: GatherStore.Piece) -> some View {
        DisclosureGroup {
            ForEach(Array(a.songs.enumerated()), id: \.offset) { x in
                Text(x.element.title).foregroundStyle(.quiet).help(x.element.file)
                    .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: x.element.file)]) } }
            }
        } label: {
            Toggle(isOn: Binding(get: { g.wanted.contains(a.id) }, set: { if $0 { g.wanted.insert(a.id) } else { g.wanted.remove(a.id) } })) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.album.isEmpty ? "Unknown Album" : a.album)
                        Text(a.by + (a.from.count > 1 ? ", from \(a.from.count) folders" : a.from.first.map { ", from \(short($0))" } ?? "")).font(.ui(size: 13.5)).foregroundStyle(.quiet).truncationMode(.middle)
                    }.lineLimit(1)
                    Spacer(); Text("\(plural(a.songs.count, "song")), \(size(a.bytes))").foregroundStyle(.quiet).monospacedDigit()
                }
            }.toggleStyle(Tick())
        }
    }

    var bar: some View {
        let l = g.picked, n = l.reduce(0) { $0 + $1.songs.count }, bytes = l.reduce(Int64(0)) { $0 + $1.bytes }
        return HStack(spacing: 16) {
            if let b = g.busy {
                VStack(alignment: .leading, spacing: 7) {
                    Text(g.stopping ? "Stopping" : b).font(.ui(size: 15)).lineLimit(1).monospacedDigit()
                    Meter(value: g.progress ?? 0.02)
                }
                Button("Stop") { g.stop() }.disabled(g.stopping).controlSize(.large)
            } else if let f = g.found {
                VStack(alignment: .leading, spacing: 2) {
                    Text(n > 0 ? "\(plural(n, "song")) to copy, \(size(bytes))" : f.albums.isEmpty ? "Nothing to copy" : "Tick the albums you want").font(.ui(size: 16))
                    Text("Into \(name(g.target)), with \(size(f.free)) free").font(.ui(size: 14)).foregroundStyle(.quiet)
                }
                Spacer()
                Button("Back") { g.found = nil }.controlSize(.large)
                Button("Copy Into One Folder") { Task { await g.gather() } }.buttonStyle(WarmButton()).disabled(n == 0 || store.phase == .working)
            } else {
                let on = g.places.filter(\.on).count
                VStack(alignment: .leading, spacing: 2) {
                    Text(on == 0 ? "Tick at least one place" : "\(plural(on, "place")) to look in").font(.ui(size: 16))
                    Text("You'll see what it finds before anything is copied").font(.ui(size: 14)).foregroundStyle(.quiet)
                }
                Spacer()
                if g.undoFiles > 0 { Button("Undo Last Copy") { confirmUndo = true }.controlSize(.large).disabled(store.phase == .working) }
                Button("Look for Music") { Task { await g.look() } }.buttonStyle(WarmButton()).disabled(on == 0)
            }
        }
        .padding(.horizontal, 24).frame(height: 66).background(BarBack()).overlay(alignment: .top) { Divider() }
    }
}
