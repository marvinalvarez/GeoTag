import AppKit
import GeoTagCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Capture One's greys and orange, the same as FaceTag.
enum Look {
    static func grey(_ v: Int) -> Color { Color(.sRGB, white: Double(v) / 255) }
    static let back = grey(0x2d), panel = grey(0x23), text = grey(0xc3), dim = grey(0x91), raised = grey(0x41)
    static let orange = Color(.sRGB, red: 1, green: 0x8a / 255, blue: 0x16 / 255), warn = Color(.sRGB, red: 0.93, green: 0.78, blue: 0.32), good = Color(.sRGB, red: 0.45, green: 0.78, blue: 0.47)
    static func color(_ s: GPSState) -> Color { switch s { case .camera, .sidecar, .same: good; case .missing: dim; default: warn } }
}

enum Filter: Hashable { case all, state(GPSState), old, zone
    var title: String { switch self { case .all: "All photos"; case .state(let s): s.title; case .old: "Old or wrong GPS time"; case .zone: "Odd or no time zone" } }
    func has(_ p: Photo) -> Bool { switch self {
        case .all: true; case .state(let s): p.state == s; case .old: abs(p.fixAge ?? 0) > Scanner.old
        case .zone: p.notes.contains { $0.hasPrefix("time zone") || $0.hasPrefix("no time zone") } } }
}

/// Lets the scan see that it should stop.
final class Stop: @unchecked Sendable { private let l = NSLock(); private var on = false
    func set() { l.lock(); on = true; l.unlock() }
    var isSet: Bool { l.lock(); defer { l.unlock() }; return on } }

@MainActor final class Model: ObservableObject {
    @Published var scan: Scan?
    @Published var busy = false
    @Published var done = 0
    @Published var total = 0
    @Published var error: String?
    @Published var picked: String?
    @Published var filter: Filter? = .all { didSet { update() } }
    @Published private(set) var rows: [Photo] = []
    @Published private(set) var counts: [Filter: Int] = [:]
    var stop = Stop()
    @Published var step: Step?
    /// Whether place names already in sidecars are replaced. Asked anew for every write.
    @Published var replaceNames = false
    /// What would be written now, for the Review XMPs page.
    @Published var changes: [Change]?
    @Published var planning = false
    /// Where the user has been, for Back: a page, and on To Confirm the card that was open.
    struct Spot: Equatable { var page: Page, row: String?; var picked: Set<String> = []
        func same(_ o: Spot) -> Bool { page == o.page && row == o.row } }
    @Published var trail: [Spot] = []
    /// The place Back is on its way to, so that going there is not remembered as a move.
    var returning: Spot?
    /// The photos last selected on the Photos page and in an open card.
    var mapHeld: Set<String> = [], rowHeld: Set<String> = []
    var here: Spot { Spot(page: page, row: page == .confirm ? map.opened?.id : nil) }
    func moved(_ old: Spot, _ new: Spot) {
        if let r = returning { returning = nil; if r.same(new) { return } }
        // The next card opened by itself.
        if old.row != nil, new.row != nil { return }
        // A card was closed, with Esc or because it is done: that was going back.
        if old.row != nil, new.page == .confirm, trail.last?.same(new) == true { trail.removeLast(); return }
        var o = old; o.picked = old.page == .map ? mapHeld : old.row != nil ? rowHeld : []
        trail.append(o); if trail.count > 50 { trail.removeFirst() }
    }
    func goBack() {
        if map.large != nil { map.shrink(); return }
        while let s = trail.popLast() {
            // A card that has been confirmed is gone; its page is shown instead.
            let row = s.row.flatMap { id in map.review.first { $0.id == id } }, to = Spot(page: s.page, row: row?.id)
            if to.same(here) { continue }
            returning = to
            if map.opened != nil { map.back() }
            page = s.page
            if let row { map.open(row); let keep = s.picked.intersection(row.files); if !keep.isEmpty { map.picked = keep } }
            else if s.page == .map { map.picked = s.picked; map.scrollTo = map.visible.first { s.picked.contains($0.file) }?.file }
            return
        }
    }
    /// A plan that is finished after another was asked for is thrown away.
    var turn = 0
    @Published var runs: [Run] = []
    @Published var undoable: [String: Int] = [:]
    /// Reports and backups. Beside the test store in tests.
    var runsAt = Writer.standard
    let map = MapModel()
    let chat = Chat()
    let search = Searcher()
    @Published var page = Page.confirm
    /// Tests ask for a page; otherwise a new folder opens on what can be confirmed.
    var asked: Page?
    /// The folder from last time, while asking whether to open it again.
    @Published var resume: String?
    /// False with a test store, so that tests do not change what is remembered.
    var remembers = true

    /// Asks about last time’s folder, if it is there now. If not, it stays remembered for a later start.
    func askResume() {
        var dir: ObjCBool = false
        if scan == nil, !busy, let f = UserDefaults.standard.string(forKey: "lastFolder"), FileManager.default.fileExists(atPath: f, isDirectory: &dir), dir.boolValue { resume = f }
    }
    func startBlank() { if remembers { UserDefaults.standard.removeObject(forKey: "lastFolder") } }

    func choose() {
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true; p.prompt = "Scan"; p.message = "Choose one folder of photos. Scanning only reads it."
        if p.runModal() == .OK, let u = p.url { start(u.path) }
    }
    func start(_ path: String) {
        guard !busy else { return }
        busy = true; done = 0; total = 0; error = nil; picked = nil; let s = Stop(); stop = s
        Task.detached(priority: .userInitiated) {
            let r = Result { try Scanner.run(path, cancelled: { s.isSet }) { d, t in Task { @MainActor in self.done = max(self.done, d); self.total = t } } }
            await MainActor.run {
                self.busy = false
                switch r { case .success(let x): if self.remembers { UserDefaults.standard.set(x.folder, forKey: "lastFolder") }; if self.scan?.folder != x.folder { self.page = self.asked ?? .confirm; self.trail = []; self.returning = Spot(page: self.page, row: nil) }; self.scan = x; self.filter = .all; self.map.show(x); self.search.opened(self.map, self.chat); case .failure(let e): self.error = "\(e)" }
            }
        }
    }
    func cancel() { stop.set() }
    /// Takes the folder off the window and does not offer it at the next start. Everything saved for it is kept.
    func removeFolder() {
        guard !busy, step == nil else { return }
        search.cancel(); chat.stop(); if remembers { UserDefaults.standard.removeObject(forKey: "lastFolder") }
        page = .confirm; trail = []; returning = Spot(page: page, row: nil); scan = nil; changes = nil; picked = nil; filter = .all; map.close()
    }
    private func update() {
        let all = scan?.photos ?? []; rows = all.filter { (filter ?? .all).has($0) }
        counts = Dictionary(uniqueKeysWithValues: ([.all, .old, .zone] + GPSState.allCases.map { .state($0) }).map { f in (f, all.lazy.filter { f.has($0) }.count) })
    }
    func export() {
        guard let scan else { return }
        let p = NSSavePanel(); p.allowedContentTypes = [.commaSeparatedText]; p.nameFieldStringValue = "GeoTag \((scan.folder as NSString).lastPathComponent).csv"; p.message = "Choose a new file outside the photo folder."
        if p.runModal() == .OK, let u = p.url { do { try scan.export(to: u.path) } catch { self.error = "Not saved: \(error)" } }
    }
}

enum Page: String, CaseIterable { case confirm = "To Confirm", map = "Photos", list = "List", write = "Review XMPs", reports = "Reports" }

@main struct GeoTagApp: App {
    @StateObject private var model = Model()
    init() { UserDefaults.standard.set(1, forKey: "AppleAccentColor"); NSApplication.shared.appearance = NSAppearance(named: .darkAqua) }
    var body: some Scene {
        Window("GeoTag", id: "main") {
            Main().environmentObject(model).environmentObject(model.map).environmentObject(model.chat).tint(Look.orange).foregroundStyle(Look.text)
                .onAppear {        // for testing: GeoTag -folder PATH -select PHOTO
                    let a = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
                    model.remembers = a["store"] == nil
                    model.search.remembers = a["store"] == nil; model.search.test = a["find"] as? String
                    model.map.open(a["store"] as? String); if let s = a["store"] as? String { model.runsAt = URL(fileURLWithPath: s).deletingLastPathComponent().appendingPathComponent("Runs") }
                    if model.map.ready { Chat.sweep(); model.recover() } else { model.loadRuns() }; model.asked = Page.allCases.first(where: { "\($0)" == a["page"] as? String }) ?? (["search", "ask", "clue", "peek", "chat", "select"].contains(where: { a[$0] != nil }) ? .map : nil); if let p = model.asked { model.page = p }
                    if a["back"] != nil { NSApp.windows.forEach { $0.level = NSWindow.Level(rawValue: -1); $0.orderBack(nil) } }
                    if a["float"] != nil { NSApp.windows.forEach { $0.level = .floating; $0.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; $0.orderFrontRegardless() } }
                    // -peek PART_OF_NAME: as if the pointer rested on this photo, only with a test store
                    if a["store"] != nil, let n = a["peek"] as? String { model.map.peeker.test = n; Task {
                        while model.scan == nil || model.busy { try? await Task.sleep(for: .milliseconds(100)) }
                        model.map.scrollTo = model.map.photos.first { $0.file.contains(n) }?.file
                    } }
                    if a["store"] != nil, a["chat"] != nil { model.chat.open = true }
                    // -large PART_OF_NAME: as if this photo had been double-clicked, only with a test store
                    if a["store"] != nil, let n = a["large"] as? String { Task {
                        while model.scan == nil || model.busy { try? await Task.sleep(for: .milliseconds(100)) }; try? await Task.sleep(for: .seconds(a["row"] == nil ? 3 : 7))
                        if let p = model.map.photos.first(where: { $0.file.contains(n) }) { model.map.enlarge(p.file) }
                    } }
                    // -row N: open the card at N, counted from 1, only with a test store
                    if a["store"] != nil, let n = (a["row"] as? String).flatMap({ Int($0) }) { Task {
                        while model.map.review.count < n { try? await Task.sleep(for: .milliseconds(200)) }; try? await Task.sleep(for: .seconds(3)); model.map.open(model.map.review[n - 1])
                        // -confirm one | all, as if the button had been pressed
                        if let c = a["confirm"] as? String { try? await Task.sleep(for: .seconds(1)); if c == "all" { model.map.back(); model.map.confirm(model.map.review.filter { $0.sure }) } else { model.map.confirm(model.map.review[n - 1], model.map.picked) } }
                    } }
                    // -ask TEXT [-ai codex] [-pics y] [-picture FILE] [-clue N or -pick PART_OF_NAME], only with a test store
                    if a["store"] != nil, let q = a["ask"] as? String { let c = model.chat; c.open = true; c.sends = a["pics"] != nil; if a["ai"] as? String == "codex" { c.who = .codex }; Task {
                        while model.scan == nil || model.busy { try? await Task.sleep(for: .milliseconds(100)) }
                        if a["clue"] != nil { try? await Task.sleep(for: .seconds(3)) }
                        if let n = a["pick"] as? String { model.map.picked = Set(model.map.photos.filter { $0.file.contains(n) }.map(\.file)) }
                        if let f = a["picture"] as? String, let d = Chat.small(f) { c.add([d], Chat.key(model.map.folder, model.map.chatPhotos[0])) }
                        c.text = q; c.send(model.map)
                        while c.busy { try? await Task.sleep(for: .milliseconds(100)) }; if let s = model.map.chats.lines(model.map.folder, model.map.chatPhotos[0]).last?.spots.first { model.map.put(s.place) }
                    } }
                    // -clue N: use the clue at N, counted from 1; "set" with -assign, only with a test store
                    if a["store"] != nil, let n = (a["clue"] as? String).flatMap({ Int($0) }) { Task {
                        while model.scan == nil || model.busy { try? await Task.sleep(for: .milliseconds(100)) }
                        guard n > 0, n <= model.map.clues.count else { return }; model.map.use(model.map.clues[n - 1]); try? await Task.sleep(for: .seconds(4))
                        while model.map.naming { try? await Task.sleep(for: .milliseconds(100)) }; if a["assign"] != nil { model.map.assign() }
                    } }
                    if a["store"] != nil, let q = a["search"] as? String { Task {
                        while model.scan == nil || model.busy { try? await Task.sleep(for: .milliseconds(100)) }
                        try? await Task.sleep(for: .seconds(2)); model.map.query = q; model.map.go(); try? await Task.sleep(for: .seconds(3)); if a["names"] != nil { model.map.only = .names; model.map.pickAll(); model.map.fill(); while model.map.filling { try? await Task.sleep(for: .milliseconds(100)) } } else if a["check"] != nil { model.map.only = .check; if let n = a["check"] as? String, let i = Int(n) { model.map.click(model.map.visible[min(i, model.map.visible.count) - 1].file, []) } else { model.map.pickAll() }; if a["right"] != nil { model.map.right() } } else if a["assign"] as? String == "all" { model.map.pickAll() } else { model.map.pickMissing() }
                        if a["assign"] != nil { if let f = model.map.found.first { model.map.take(f) }; try? await Task.sleep(for: .seconds(3)); while model.map.naming { try? await Task.sleep(for: .milliseconds(100)) }; model.map.assign() }
                        // -write preview | go | undo, only with a test store
                        guard let w = a["write"] as? String else { return }; if model.map.ask { model.map.ask = false; model.map.assign(all: true) }; try? await Task.sleep(for: .seconds(1)); model.preview(); if w == "preview" { return }
                        while true { if let c = model.changes, !model.planning { model.write(c); break }; try? await Task.sleep(for: .milliseconds(100)) }
                        guard w == "undo" else { return }; while true { if case .finished = model.step { break }; try? await Task.sleep(for: .milliseconds(100)) }
                        model.step = nil; while model.busy || model.runs.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }; model.undo(model.runs[0])
                    } }
                    if let f = a["folder"] as? String { model.start(f); model.picked = a["select"] as? String }
                    // With a test store, only when -lastFolder is given too.
                    else if model.map.ready, a["store"] == nil || a["lastFolder"] != nil { model.askResume() }
                }
        }
        .defaultSize(width: 1440, height: 900)
        .commands { CommandGroup(replacing: .undoRedo) { MapCommands(map: model.map) }; CommandGroup(after: .sidebar) { ChatCommands(chat: model.chat) }; CommandGroup(replacing: .newItem) {
            Button("Choose Folder…") { model.choose() }.keyboardShortcut("o").disabled(model.busy)
            Button("Scan Again") { if let f = model.scan?.folder { model.start(f) } }.keyboardShortcut("r").disabled(model.busy || model.scan == nil)
            Button("Review XMPs") { model.page = .write }.keyboardShortcut("s").disabled(model.scan == nil)
            Button("Export List…") { model.export() }.keyboardShortcut("e").disabled(model.busy || model.scan == nil)
        } }
    }
}

struct Main: View {
    @EnvironmentObject var model: Model
    @EnvironmentObject var map: MapModel
    @EnvironmentObject var chat: Chat
    @State private var columns = NavigationSplitViewVisibility.all
    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar().navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
        } detail: {
            ZStack {
                pages
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Look.back).toolbarBackground(Look.back, for: .windowToolbar)
            // Covered by the large view, so its shortcuts must not fire.
            .disabled(map.large != nil)
            .overlay { if let f = map.large { LargeView(file: f) } }
            // On the right, shown and hidden like the second side bar of VS Code.
            .inspector(isPresented: $chat.open) { ChatView(chat: chat).environmentObject(map).inspectorColumnWidth(min: 270, ideal: 320, max: 460) }
            .toolbar { bar }
        }
        .modifier(Moves(columns: $columns))
        .overlay { if map.large == nil, model.page == .map || model.page == .confirm { PeekView(peeker: map.peeker) } }
        .background(Look.back).frame(minWidth: chat.open && (model.page == .map || model.page == .write) ? 1310 : 1050, minHeight: 680)
        .dropDestination(for: URL.self) { u, _ in guard let f = u.first, u.count == 1, !model.busy else { return false }; model.start(f.path); return true }
        .modifier(Dialogs())
    }
    @ToolbarContentBuilder private var bar: some ToolbarContent {
        // The large view has its own Back.
        if map.large == nil { ToolbarItem(placement: .navigation) { Button { model.goBack() } label: { Label("Back", systemImage: "chevron.left") }.keyboardShortcut("[").disabled(model.trail.isEmpty).help("Back to the page you were on (Command-[)") } }
        ToolbarItem { Toggle(isOn: $chat.open) { Label("Ask AI", systemImage: "sidebar.right") }.toggleStyle(.button).keyboardShortcut("k").help("Show or hide the AI chat on the right (Command-K, or Option-Command-B)") }
    }
    @ViewBuilder private var pages: some View {
        if model.page == .reports { Reports() } else if model.scan == nil { empty } else if model.page == .write { WriteView() } else if model.page == .confirm { confirm } else if model.page == .map { MapScreen().navigationTitle("Photos") } else { content.navigationTitle("List") }
    }
    private var empty: some View {
        VStack(spacing: 12) { Image(systemName: "mappin.and.ellipse").font(.system(size: 44)).foregroundStyle(Look.dim); Text("Choose a folder of photos").font(.title2); Text("GeoTag shows which photos have GPS, which do not, and which disagree with their sidecar.").foregroundStyle(Look.dim) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    /// The cards, and over them the photos of the one that was opened. The cards stay where they were scrolled to.
    /// Not a NavigationStack: a page pushed there covers the chat panel.
    private var confirm: some View {
        ZStack {
            ConfirmView().background(Look.back).opacity(map.opened == nil ? 1 : 0).allowsHitTesting(map.opened == nil).accessibilityHidden(map.opened != nil)
            if let r = map.opened { OpenedRow(row: r) { map.showOnMap(r.place) }.id(r.id) }
        }
        .navigationTitle(map.opened.map(map.title) ?? "To Confirm")
    }
    private var content: some View {
        HSplitView {
            List(selection: $model.filter) {
                row(.all)
                Section("GPS") { ForEach(GPSState.allCases, id: \.self) { row(.state($0)) } }
                Section("Time") { row(.old); row(.zone) }
            }.scrollContentBackground(.hidden).background(Look.panel).frame(minWidth: 200, idealWidth: 215, maxWidth: 260)
            Table(model.rows, selection: $model.picked) {
                TableColumn("Photo") { p in Text(p.file).lineLimit(1).truncationMode(.middle).help(p.file) }.width(min: 160, ideal: 230)
                TableColumn("Taken") { p in Text(p.taken.map { $0 + " " + (p.zone ?? "") } ?? "").monospacedDigit() }.width(min: 120, ideal: 185)
                TableColumn("GPS") { p in Text(p.state.title).foregroundStyle(Look.color(p.state)) }.width(min: 80, ideal: 130)
                TableColumn("Notes") { p in Text(p.notes.joined(separator: "; ")).lineLimit(1).foregroundStyle(Look.dim).help(p.notes.joined(separator: "\n")) }
            }.scrollContentBackground(.hidden).frame(minWidth: 480, maxWidth: .infinity).layoutPriority(1)
                // Double-click
                .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { if let f = $0.first { map.enlarge(f) } }
                .overlay { if model.rows.isEmpty { Text("No photos here").foregroundStyle(Look.dim) } }
            Detail(photo: model.rows.first { $0.file == model.picked }, folder: model.scan?.folder ?? "").frame(minWidth: 230, idealWidth: 270, maxWidth: 400)
        }
    }
    private func row(_ f: Filter) -> some View { HStack { Text(f.title); Spacer(); Text("\(model.counts[f] ?? 0)").monospacedDigit().foregroundStyle(Look.dim) }.tag(f).accessibilityElement(children: .combine) }
}

/// What happens when the page, the open card or the selection changes.
private struct Moves: ViewModifier {
    @EnvironmentObject var model: Model
    @EnvironmentObject var map: MapModel
    @EnvironmentObject var chat: Chat
    @State private var shownColumns = NavigationSplitViewVisibility.all
    @Binding var columns: NavigationSplitViewVisibility
    func body(content: Content) -> some View {
        content.modifier(Trail())
        .onChange(of: model.page) { _, p in map.shrink(); map.peeker.close(); map.peeker.beside = p == .map; if p != .confirm, map.opened != nil { map.back() } }
        .onChange(of: map.large == nil) { _, closed in if closed { columns = shownColumns } else { shownColumns = columns; columns = .detailOnly } }
        // In the list the chat is about the row that is selected there.
        .onChange(of: model.picked) { _, f in if model.page == .list, let f, map.photo(f) != nil { map.picked = [f] } }
        .onAppear { map.mapPage = { model.page = .map }; map.reviewPage = { model.page = .write } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in if chat.busy || model.search.running { chat.stop(); model.search.cancel(); Chat.sweep() } }
    }
}

/// Keeps the trail that Back walks.
private struct Trail: ViewModifier {
    @EnvironmentObject var model: Model
    @EnvironmentObject var map: MapModel
    @EnvironmentObject var chat: Chat
    func body(content: Content) -> some View {
        content.onChange(of: model.here) { old, new in model.moved(old, new) }
            .onChange(of: map.drafts.count) { old, new in if new > old { model.search.more(map, chat) } }
            // The page is part of it: a page can be entered with the selection unchanged.
            .onChange(of: Held(page: model.page, picked: map.picked)) { _, h in hold(h.picked) }
    }
    private struct Held: Equatable { let page: Page, picked: Set<String> }
    private func hold(_ p: Set<String>) {
        guard map.large == nil else { return }
        if model.page == .map { model.mapHeld = p } else if model.page == .confirm, map.opened != nil { model.rowHeld = p }
    }
}

/// The window's alerts, the question about photos with GPS, and the window shown while writing.
private struct Dialogs: ViewModifier {
    @EnvironmentObject var model: Model
    @EnvironmentObject var map: MapModel
    func body(content: Content) -> some View {
        content.mapItemDetailSheet(item: $map.detail)
        .alert("GeoTag", isPresented: Binding(get: { map.message != nil }, set: { if !$0 { map.message = nil } })) { Button("OK") {} } message: { Text(map.message ?? "") }
        .confirmationDialog("\(map.chosenWithGPS) of the \(map.picked.count) selected photos already have GPS", isPresented: $map.ask) {
            if map.chosenWithGPS < map.picked.count { Button("Only Photos Without GPS") { map.assign(all: false) } }
            Button("Change All \(map.picked.count)") { map.assign(all: true) }; Button("Cancel", role: .cancel) {}
        } message: { Text("The GPS inside the photo files stays as it is. Capture One will show the new location once it has been written to the sidecars.") }
        .sheet(isPresented: Binding(get: { model.step != nil }, set: { if !$0 { model.step = nil } })) { WriteSheet().environmentObject(model) }
        .alert("Continue with \(((model.resume ?? "") as NSString).lastPathComponent)?", isPresented: Binding(get: { model.resume != nil }, set: { if !$0 { model.resume = nil } }), presenting: model.resume) { f in
            Button("Continue", role: .cancel) { model.start(f) }.keyboardShortcut(.defaultAction)
            Button("Start Blank") { model.startBlank() }
        } message: { _ in Text("GeoTag reads the folder again. Locations you set are kept, also if you start blank.") }
        .alert("GeoTag", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) { Button("OK") {} } message: { Text(model.error ?? "") }
    }
}

struct Detail: View {
    let photo: Photo?, folder: String
    @EnvironmentObject var map: MapModel
    @State private var image: CGImage?
    var body: some View {
        ScrollView {
            if let p = photo {
                VStack(alignment: .leading, spacing: 12) {
                    ZStack { Look.back; if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() } }.aspectRatio(1.5, contentMode: .fit)
                    Text((p.file as NSString).lastPathComponent).font(.headline).textSelection(.enabled)
                    part("Camera", p.camera); part(p.xmp == nil ? "Sidecar: none" : "Sidecar", p.sidecar)
                    if let n = p.names { VStack(alignment: .leading, spacing: 2) { Text("Place names in the sidecar").font(.callout).foregroundStyle(Look.dim); Text(n.line).fixedSize(horizontal: false, vertical: true) } }
                    if p.state == .conflict, let f = p.shown { part("Shown in Capture One", .ok(f)) }
                    ForEach(p.notes, id: \.self) { Text($0).foregroundStyle(Look.warn).fixedSize(horizontal: false, vertical: true) }
                    if let d = map.drafts[p.file] { VStack(alignment: .leading, spacing: 2) { Text("Set in GeoTag, not written yet").font(.callout).foregroundStyle(Look.dim); if let n = d.text?.line ?? d.place.name { Text(n).fixedSize(horizontal: false, vertical: true) }; if !d.namesOnly { Text(d.place.coordinates).monospacedDigit().textSelection(.enabled) } } }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            } else { Text("Select a photo").foregroundStyle(Look.dim).padding(30).frame(maxWidth: .infinity) }
        }.background(Look.panel)
        .task(id: photo.map { folder + "/" + $0.file }) {
            image = nil; guard let p = photo, p.state != .unreadable else { return }; let path = folder + "/" + p.file
            let i = await Task.detached { () -> CGImage? in
                guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 800] as CFDictionary)
            }.value
            if !Task.isCancelled { image = i }
        }
    }
    @ViewBuilder private func part(_ t: String, _ r: Reading) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(t).font(.callout).foregroundStyle(Look.dim)
            switch r {
            case .none: Text("No GPS")
            case .bad(let w): Text(w).foregroundStyle(Look.warn)
            case .ok(let f): Text(String(format: "%.6f, %.6f", f.latitude, f.longitude)).monospacedDigit().textSelection(.enabled); if let a = f.altitude { Text(String(format: "%.0f m altitude", a)) }
            }
        }
    }
}
