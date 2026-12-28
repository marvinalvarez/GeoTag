import AppKit
import GeoTagCore
import ImageIO
import MapKit
import SwiftUI
import UniformTypeIdentifiers

/// Chats about where photos were taken, one for each photo. MapModel keeps what was said.
@MainActor final class Chat: ObservableObject {
    struct Run { let task: Task<Void, Never>, asked: Date, who: Assistant }
    /// In tests nothing is remembered, because the options of a test are not the user's choice.
    private let keep = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["store"] == nil
    /// Open at first, so that it is found; then as the user left it.
    @Published var open = false { didSet { if keep { UserDefaults.standard.set(open, forKey: "chatOpen") } } }
    @Published var who: Assistant { didSet { if keep { UserDefaults.standard.set(who.rawValue, forKey: "assistant") } } }
    /// Off until the user turns it on: photos leave the Mac then.
    @Published var sends: Bool { didSet { if keep { UserDefaults.standard.set(sends, forKey: "assistantSeesPhotos") } } }
    @Published var text = ""
    /// Pictures waiting to go with the next question, by folder and photo.
    @Published var added: [String: [Data]] = [:]
    /// The questions being answered, by folder and photo.
    @Published private(set) var running: [String: Run] = [:]
    var busy: Bool { !running.isEmpty }
    let tools: [Assistant: URL]

    init() {
        let t = Dictionary(uniqueKeysWithValues: Assistant.allCases.compactMap { a in a.find().map { (a, $0) } }); tools = t
        _who = Published(initialValue: UserDefaults.standard.string(forKey: "assistant").flatMap(Assistant.init) ?? (t[.claude] == nil && t[.codex] != nil ? .codex : .claude)); _sends = Published(initialValue: UserDefaults.standard.bool(forKey: "assistantSeesPhotos")); if keep { _open = Published(initialValue: UserDefaults.standard.object(forKey: "chatOpen") as? Bool ?? true) }
    }
    /// Folders of questions that were cut off because GeoTag was forced to quit. They can hold photos.
    static func sweep() { let t = FileManager.default.temporaryDirectory; for n in (try? FileManager.default.contentsOfDirectory(atPath: t.path)) ?? [] where n.hasPrefix("geotag-ask-") { try? FileManager.default.removeItem(at: t.appendingPathComponent(n)) } }
    static func key(_ folder: String, _ photo: String) -> String { folder + "\n" + photo }
    func stop() { running.values.forEach { $0.task.cancel() } }
    func stop(_ key: String) { running[key]?.task.cancel() }

    /// The question and its answer go into the chat of the photo, or of each photo of its group.
    func send(_ map: MapModel) {
        let photos = map.chatPhotos, folder = map.folder, key = Self.key(folder, photos[0]), new = added[key] ?? []
        var q = text.trimmingCharacters(in: .whitespacesAndNewlines); if q.isEmpty, !new.isEmpty { q = "Look at the picture I added." }
        guard !q.isEmpty, running[key] == nil, let tool = tools[who] else { return }
        // Pictures added earlier in this chat go again, so that a question about them can be followed up.
        let earlier = map.chats.current(folder, photos[0]).flatMap { $0.pictures ?? [] }.suffix(max(0, 4 - new.count)).compactMap { map.picture($0).flatMap { try? Data(contentsOf: $0) } }
        let told = map.chats.current(folder, photos[0]).filter { !$0.failed }.map { l in Ask.Line(mine: l.mine, text: ([l.text] + l.spots.map { "[suggested \($0.place.name ?? "") at \($0.place.coordinates), \($0.certainty)]" }).joined(separator: " ")) } + [Ask.Line(mine: true, text: q)]
        let b = map.brief(told, photos: sends, of: photos, pinned: true, added: earlier.count + new.count), who = who; text = ""; added[key] = nil
        let note = !b.shown.isEmpty ? "with \(b.shown.count) photo\(b.shown.count == 1 ? "" : "s")" : photos[0].isEmpty ? "" : "photo not sent"
        map.say(ChatLine(mine: true, text: q, note: note, pictures: new.isEmpty ? nil : new.compactMap { map.keepPicture($0) }), folder, photos)
        let task = Task {
            var answer: ChatLine
            do {
                let pics = await Task.detached { b.shown.compactMap { Self.small(folder + "/" + $0.file) } }.value; try Task.checkCancellation()
                if pics.count < b.shown.count { throw Failed(text: "A selected photo could not be read, so nothing was sent.") }
                let a = try await who.ask(tool, b.text, images: pics + earlier + new); var spots: [ChatLine.Spot] = []
                for s in a.places { try Task.checkCancellation(); let p = await Self.onMap(s.place); spots.append(ChatLine.Spot(place: p ?? s.place, certainty: s.certainty, why: s.why, onMap: p != nil)) }
                try Task.checkCancellation(); answer = ChatLine(text: a.reply, spots: spots, note: who.rawValue)
            } catch is CancellationError { answer = ChatLine(failed: true, text: "Stopped.") } catch { answer = ChatLine(failed: true, text: (error as? Failed)?.text ?? "\(error)") }
            map.say(answer, folder, photos); running[key] = nil
        }
        running[key] = Run(task: task, asked: Date(), who: who)
    }
    private struct Failed: Error { let text: String }

    /// A small copy without any metadata, so no names or positions go along unseen.
    nonisolated static func small(_ path: String) -> Data? { CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil).flatMap(small) }
    nonisolated static func small(data: Data) -> Data? { CGImageSourceCreateWithData(data as CFData, nil).flatMap(small) }
    private nonisolated static func small(_ s: CGImageSource) -> Data? {
        func make(_ how: CFString) -> CGImage? { CGImageSourceCreateThumbnailAtIndex(s, 0, [how: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary) }
        // Phone photos carry only a tiny picture inside, too small to read a sign in.
        let inside = make(kCGImageSourceCreateThumbnailFromImageIfAbsent)
        guard let i = inside.map({ max($0.width, $0.height) >= 1200 }) == true ? inside : make(kCGImageSourceCreateThumbnailFromImageAlways) ?? inside else { return nil }
        let d = NSMutableData(); guard let o = CGImageDestinationCreateWithData(d, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(o, i, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary); return CGImageDestinationFinalize(o) ? d as Data : nil
    }
    /// Adds pictures to the next question of this chat, at most four.
    func add(_ pictures: [Data], _ key: String) { added[key] = Array(((added[key] ?? []) + pictures).prefix(4)) }
    /// Pictures on the clipboard: copied files, or an image such as a screenshot. Text is left to be pasted as text.
    static func copied() -> [Data] {
        let board = NSPasteboard.general
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL], !files.isEmpty { return files.prefix(4).compactMap { small($0.path) } }
        guard board.string(forType: .string) == nil else { return [] }
        return [.png, .init(UTType.jpeg.identifier), .init(UTType.heic.identifier), .tiff].lazy.compactMap { board.data(forType: $0) }.first.flatMap { small(data: $0) }.map { [$0] } ?? []
    }
    func choose(_ key: String) {
        let p = NSOpenPanel(); p.allowedContentTypes = [.image]; p.allowsMultipleSelection = true; p.prompt = "Add"; p.message = "Choose pictures to send with your next question."
        if p.runModal() == .OK { add(p.urls.compactMap { Self.small($0.path) }, key) }
    }
    func drop(_ items: [NSItemProvider], _ key: String) {
        for i in items {
            if i.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) { _ = i.loadObject(ofClass: URL.self) { u, _ in if let u, let d = Self.small(u.path) { Task { @MainActor in self.add([d], key) } } } }
            else { _ = i.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { x, _ in if let x, let d = Self.small(data: x) { Task { @MainActor in self.add([d], key) } } } }
        }
    }
    /// The same place in Apple's map, if it is there under this name within 5 km. Its position is more exact than an assistant's.
    static func onMap(_ p: Place) async -> Place? {
        guard let n = p.name else { return nil }; let r = MKLocalSearch.Request(); r.naturalLanguageQuery = n; r.region = MKCoordinateRegion(center: p.point, latitudinalMeters: 4000, longitudinalMeters: 4000)
        let s = MKLocalSearch(request: r), limit = Task { try? await Task.sleep(for: .seconds(6)); if !Task.isCancelled { s.cancel() } }; defer { limit.cancel() }
        let all = ((try? await s.start())?.mapItems ?? []).compactMap { i in Place(i.placemark.coordinate.latitude, i.placemark.coordinate.longitude, name: i.name) }
        return all.filter { Answer.same($0.name ?? "", n) && $0.distance(p) < 5000 }.min { $0.distance(p) < $1.distance(p) }.flatMap { Place($0.latitude, $0.longitude, name: n) }
    }
}

/// View menu: Option-Command-B, as in VS Code.
struct ChatCommands: View { @ObservedObject var chat: Chat
    var body: some View { Button(chat.open ? "Hide AI Chat" : "Show AI Chat") { chat.open.toggle() }.keyboardShortcut("b", modifiers: [.command, .option]) } }

struct ChatView: View {
    @ObservedObject var chat: Chat
    @EnvironmentObject var map: MapModel
    @FocusState private var typing: Bool
    @State private var pasting: Any?
    @State private var over = false
    var body: some View {
        let photos = map.chatPhotos, key = Chat.key(map.folder, photos[0]), lines = map.chats.lines(map.folder, photos[0]), run = chat.running[key]
        VStack(spacing: 0) {
            HStack {
                Picker("Ask", selection: $chat.who) { ForEach(Assistant.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(); Button("New Chat") { map.startOver(photos) }.disabled(run != nil || map.chats.current(map.folder, photos[0]).isEmpty).help("The next question starts afresh. What was said stays here.")
            }.padding(8)
            Text(title(photos)).font(.callout).foregroundStyle(Look.dim).lineLimit(1).truncationMode(.middle).padding(.horizontal, 10).padding(.bottom, 6).frame(maxWidth: .infinity, alignment: .leading).help(photos.count > 1 ? "The photos of a group have one chat." : "The chat of the photo you clicked. Group photos (Command-G) to give them one chat.")
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if lines.isEmpty { Text("Describe what you remember or ask where this was taken. Click a suggested place to see it on the map. Each photo keeps its own chat.").foregroundStyle(Look.dim).fixedSize(horizontal: false, vertical: true) }
                        ForEach(lines) { line($0).id($0.id) }
                        if let run { HStack { ProgressView().controlSize(.small); TimelineView(.periodic(from: run.asked, by: 1)) { t in Text("\(run.who.rawValue) is looking\u{2026} \(max(0, Int(t.date.timeIntervalSince(run.asked)))) s").monospacedDigit().foregroundStyle(Look.dim) } }.id("busy") }
                    }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: lines.count) { _, _ in withAnimation { show(reader) } }
                .onChange(of: key, initial: true) { _, _ in Task { try? await Task.sleep(for: .milliseconds(50)); show(reader) } }
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle(photos.count > 1 ? "Send the group\u{2019}s photos" : "Send this photo", isOn: $chat.sends).toggleStyle(.checkbox).help("Sends a small copy, up to 5 for a group, without metadata")
                if !chat.sends, !photos[0].isEmpty { Text("The AI cannot see \(photos.count > 1 ? "these photos" : "this photo") until this is ticked.").font(.callout).foregroundStyle(Look.warn) }
                Text(sent).font(.caption).foregroundStyle(Look.dim).fixedSize(horizontal: false, vertical: true)
                if chat.tools[chat.who] == nil { Text("\(chat.who.rawValue) is not installed on this Mac.").font(.callout).foregroundStyle(Look.warn) }
                if let waiting = chat.added[key], !waiting.isEmpty {
                    HStack { ForEach(Array(waiting.enumerated()), id: \.offset) { n, d in
                        if let i = NSImage(data: d) { Image(nsImage: i).resizable().scaledToFill().frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay(alignment: .topTrailing) { Button { chat.added[key]?.remove(at: n) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black.opacity(0.7)) }.buttonStyle(.plain).padding(2).accessibilityLabel("Remove picture").help("Do not send this picture") } }
                    } }
                }
                HStack(alignment: .bottom) {
                    Menu { Button("Choose Pictures\u{2026}") { chat.choose(key) }; Button("Paste Picture") { chat.add(Chat.copied(), key) } } label: { Image(systemName: "paperclip") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Add a picture").help("Add pictures to your question. You can also paste (Command-V) or drag them here.")
                    TextField("Ask where this is", text: $chat.text, axis: .vertical).lineLimit(1...5).textFieldStyle(.roundedBorder).focused($typing).onSubmit { chat.send(map) }
                    if run != nil { Button("Stop") { chat.stop(key) } } else { Button("Send") { chat.send(map) }.buttonStyle(Prominent()).disabled(chat.tools[chat.who] == nil || chat.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (chat.added[key] ?? []).isEmpty) }
                }
            }.padding(10)
        }
        // In the side panel, long wrapping lines must not ask for a taller window.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top).background(Look.panel)
        .overlay { if over { RoundedRectangle(cornerRadius: 6).strokeBorder(Look.orange, lineWidth: 2) } }
        .onDrop(of: [.fileURL, .image], isTargeted: $over) { chat.drop($0, Chat.key(map.folder, map.chatPhotos[0])); return true }
        .onAppear { typing = true; listen() }.onDisappear { if let pasting { NSEvent.removeMonitor(pasting) }; pasting = nil }
    }
    /// Command-V with a picture on the clipboard adds it here, unless the cursor is in some other text field.
    private func listen() {
        guard pasting == nil else { return }
        pasting = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            nonisolated(unsafe) let k = e        // these always come on the main thread
            return MainActor.assumeIsolated { paste(k) } ? nil : e
        }
    }
    private func paste(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command, e.charactersIgnoringModifiers == "v",
              let w = e.window, w.attachedSheet == nil, !w.isSheet, typing || !(w.firstResponder is NSTextView) else { return false }
        let p = Chat.copied(); guard !p.isEmpty else { return false }
        chat.add(p, Chat.key(map.folder, map.chatPhotos[0])); return true
    }
    /// The end of the chat that is shown now.
    private func show(_ reader: ScrollViewProxy) {
        let p = map.chatPhotos[0]
        if chat.running[Chat.key(map.folder, p)] != nil { reader.scrollTo("busy", anchor: .bottom) } else if let l = map.chats.lines(map.folder, p).last { reader.scrollTo(l.id, anchor: l.mine ? .bottom : .top) }
    }
    private func title(_ photos: [String]) -> String {
        if photos[0].isEmpty { return "No photo selected" }
        let name = map.groupNumber[photos[0]].map { "Group \($0), \(photos.count) photos" } ?? (photos[0] as NSString).lastPathComponent
        return map.picked.count > photos.count ? "\(name) (\(map.picked.count) selected)" : name
    }
    private var sent: String {
        let p = map.chatPhotos, n = p[0].isEmpty ? 0 : p.count, to = chat.who == .claude ? "Anthropic" : "OpenAI"
        return "\(to) gets the chat, the pin" + (n == 0 ? "" : ", names and times of \(n == 1 ? "this photo" : "these \(n) photos")\(chat.sends ? n == 1 ? ", the photo itself" : ", up to 5 of the photos themselves" : ""), nearby positions, Where you were and any pictures you add") + "."
    }
    @ViewBuilder private func line(_ l: ChatLine) -> some View {
        if l.restart {
            HStack { VStack { Divider() }; Text("New chat").font(.caption).foregroundStyle(Look.dim); VStack { Divider() } }
        } else if l.mine {
            VStack(alignment: .trailing, spacing: 2) { if let p = l.pictures { HStack { ForEach(p, id: \.self) { n in if let u = map.picture(n), let i = NSImage(contentsOf: u) { Image(nsImage: i).resizable().scaledToFill().frame(width: 90, height: 90).clipShape(RoundedRectangle(cornerRadius: 6)).onTapGesture { NSWorkspace.shared.open(u) }.help("Click to open") } } } }; Text(l.text).textSelection(.enabled).padding(8).background(Look.raised, in: RoundedRectangle(cornerRadius: 8)); Text([l.date.formatted(.dateTime.day().month(.abbreviated).hour().minute()), l.note].filter { !$0.isEmpty }.joined(separator: ", ")).font(.caption).foregroundStyle(Look.dim) }.frame(maxWidth: .infinity, alignment: .trailing).padding(.leading, 30)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if !l.note.isEmpty { Text(l.note).font(.caption).foregroundStyle(Look.dim) }
                Text(l.text).foregroundStyle(l.failed ? Look.warn : Look.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                ForEach(l.spots) { s in spot(s) }
            }
        }
    }
    private func spot(_ s: ChatLine.Spot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            pinning(s)
            let n = map.picked.count, busy = map.naming && map.pin == s.place
            Button("Details") { map.showOnMap(s.place) }.controlSize(.small).padding(.leading, 30).padding(.bottom, 6).help("Shows the place on the map with what is listed about it")
            Button(n == 0 ? "Select Photos to Set This" : busy ? "Finding the town\u{2026}" : "Set Location for \(n) Photo\(n == 1 ? "" : "s")") { map.assign(at: s.place) }
                .controlSize(.small).disabled(n == 0 || busy || !map.ready).padding([.leading, .bottom], 8).padding(.leading, 22).help("Gives this place to the photos selected now. Command-Z takes it back.")
        }.background(map.pin == s.place ? Look.raised : Look.back, in: RoundedRectangle(cornerRadius: 5))
    }
    private func pinning(_ s: ChatLine.Spot) -> some View {
        Button { map.showOnMap(s.place) } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "mappin.circle.fill").foregroundStyle(Look.orange).padding(.top, 2)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.place.name ?? "").fontWeight(.medium).multilineTextAlignment(.leading)
                    Text((s.certainty == "sure" ? "Sure" : s.certainty == "likely" ? "Likely" : "Only a guess") + (s.onMap ? ", position from Apple Maps" : ", position from the AI, check it")).font(.caption).foregroundStyle(s.onMap && s.certainty != "guess" ? Look.dim : Look.warn).multilineTextAlignment(.leading)
                    if !s.why.isEmpty { Text(s.why).font(.caption).foregroundStyle(Look.dim).multilineTextAlignment(.leading).lineLimit(3) }
                }; Spacer(minLength: 0)
            }.padding(8).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Shows it on the map\n\(s.why)\n\(s.place.coordinates)").accessibilityElement(children: .combine)
    }
}
