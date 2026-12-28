import GeoTagCore
import SwiftUI

/// What the user remembers about a folder's trip, and whether to search its photos.
struct Trip: Codable, Equatable {
    var country = "", city = "", more = "", search = true
    /// The same without the country and city, for photos whose GPS position says where they are.
    var also: String { Trip(more: more).line }
    /// One line for the assistant.
    var line: String {
        [("Country", country), ("City or town", city), ("Also", more)].compactMap { name, v in
            let v = v.trimmingCharacters(in: .whitespacesAndNewlines); return v.isEmpty ? nil : "\(name): \(v)."
        }.joined(separator: " ")
    }
}

/// Looks for the place of each photo in the background, from the photo itself and the web. It only suggests:
/// each result goes into the chat of the photo or group as soon as it is there.
@MainActor final class Searcher: ObservableObject {
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var running = false
    @Published private(set) var problem: String?
    /// The questions before the first search of a folder.
    @Published var asking = false
    @Published var trip = Trip()
    /// False with a test store: nothing is remembered, and nothing is searched unless the test says so.
    var remembers = true
    var test: String?
    private var soon: Task<Void, Never>?
    private var tasks: [Task<Void, Never>] = [], tried: Set<String> = [], failures = 0, active = 0, run = 0, later: Set<String> = []
    private static let key = "trips"

    private var saved: [String: Data] { UserDefaults.standard.dictionary(forKey: Self.key) as? [String: Data] ?? [:] }
    private func save(_ t: Trip, _ folder: String) {
        guard remembers, let d = try? JSONEncoder().encode(t) else { return }
        var all = saved; all[folder] = d; UserDefaults.standard.set(all, forKey: Self.key)
    }

    /// After a scan: goes on where it was, or asks first.
    func opened(_ map: MapModel, _ chat: Chat) {
        cancel(); problem = nil
        let old = remembers ? saved[map.folder].flatMap { try? JSONDecoder().decode(Trip.self, from: $0) } : nil
        trip = old ?? Trip(more: (map.folder as NSString).lastPathComponent); map.trip = old?.line ?? ""; map.tripAlso = old?.also ?? ""
        if !remembers && test == nil { return }
        if let old { if old.search { start(map, chat) } }
        else if !later.contains(map.folder), !waiting(map).isEmpty {
            if let t = test, t.contains("|") { let p = t.components(separatedBy: "|"); trip = Trip(country: p[0], city: p[1], more: p.count > 2 ? p[2] : ""); begin(map, chat) } else { asking = true }
        }
    }
    /// The questions were answered.
    func begin(_ map: MapModel, _ chat: Chat) { asking = false; trip.search = true; map.trip = trip.line; map.tripAlso = trip.also; save(trip, map.folder); problem = nil; start(map, chat) }
    func notNow(_ map: MapModel) { asking = false; later.insert(map.folder) }
    /// Stop means stop, also after the next start of GeoTag.
    func stop(_ map: MapModel) { cancel(); trip.search = false; save(trip, map.folder) }
    func cancel() { soon?.cancel(); run += 1; tasks.forEach { $0.cancel() }; tasks = []; tried = []; failures = 0; active = 0; done = 0; total = 0; running = false }

    /// Groups count once.
    func waiting(_ map: MapModel) -> [[String]] {
        let searched = Set(map.photos.map(\.file).filter { f in map.chats.lines(map.folder, f).contains { $0.note.hasPrefix(PhotoSearch.mark) } })
        // A photo taken within moments of one with a known position needs no search.
        let units = PhotoSearch.units(map.photos, map.groups, needs: { $0.state != .unreadable && (!map.located($0) || map.doubtful($0)) && !map.settled($0.file) }, searched: searched.contains)
        let lost = PhotoSearch.thin(units, time: map.time, done: searched.compactMap(map.time)) + leftovers(map), taken = Set(lost.joined())
        return lost + venues(map, searched.contains).filter { taken.isDisjoint(with: $0) }
    }
    /// Photos to confirm where the camera has them, with no name for the place yet: one search for each visit.
    private func venues(_ map: MapModel, _ searched: (String) -> Bool) -> [[String]] {
        guard map.wantsNames else { return [] }
        let units = PhotoSearch.units(map.photos, map.groups, needs: { $0.state != .unreadable && map.cameraPlaced($0) && !map.named($0) }, searched: searched)
        return PhotoSearch.visits(units, at: { map.photo($0).flatMap(map.ownPosition) }, time: map.time)
    }
    /// Photos whose search found nothing, when there is more to tell the assistant than there was.
    private func leftovers(_ map: MapModel) -> [[String]] {
        let all = PhotoSearch.units(map.photos, map.groups, needs: { $0.state != .unreadable && !map.located($0) && !map.settled($0.file) }, searched: { _ in false })
        let some = all.filter { u in
            var seen: Set<UUID> = []
            let searches = map.around(u).flatMap { map.chats.lines(map.folder, $0) }.filter { $0.note.hasPrefix(PhotoSearch.mark) && seen.insert($0.id).inserted }.sorted { $0.date < $1.date }
            if searches.isEmpty || u.contains(where: { f in map.chats.lines(map.folder, f).contains { !$0.spots.isEmpty } }) { return false }
            let own = u.contains { f in map.chats.lines(map.folder, f).contains { $0.note.hasPrefix(PhotoSearch.mark) } }
            // Never searched itself and it has an idea from elsewhere: leave it.
            if !own, !map.suggestions(u).isEmpty { return false }
            return PhotoSearch.again(searches, known: map.knownNear(u))
        }
        return PhotoSearch.thin(some, time: map.time, done: [])
    }
    /// A location was confirmed: a while after the last one, goes over what is left, if searching is on for this folder.
    func more(_ map: MapModel, _ chat: Chat) {
        soon?.cancel()
        guard remembers, !running, problem == nil, trip.search, saved[map.folder] != nil else { return }
        soon = Task { try? await Task.sleep(for: .seconds(60)); if !Task.isCancelled, !running, trip.search { start(map, chat) } }
    }
    private func start(_ map: MapModel, _ chat: Chat) {
        cancel(); total = waiting(map).count; guard total > 0 else { return }
        running = true; active = 2; let now = run
        tasks = (0..<2).map { _ in Task { await work(map, chat, now); if now == run { active -= 1; if active == 0 { running = false } } } }
    }
    /// The selected photo goes first.
    private func next(_ map: MapModel) -> [String]? {
        let left = waiting(map).filter { !tried.contains($0[0]) }
        guard let u = left.first(where: { !map.picked.isDisjoint(with: $0) }) ?? left.first else { return nil }
        tried.insert(u[0]); return u
    }
    private func work(_ map: MapModel, _ chat: Chat, _ now: Int) async {
        while !Task.isCancelled, now == run, let unit = next(map) {
            let folder = map.folder, who = chat.who, known = map.knownNear(unit)
            guard let tool = chat.tools[who] else { problem = "\(who.rawValue) is not installed on this Mac."; return }
            do {
                let camera = unit.compactMap(map.photo), here = camera.allSatisfy(map.cameraPlaced) ? camera.lazy.compactMap(map.ownPosition).first : nil
                let b = map.brief([Ask.Line(mine: true, text: here.map(PhotoSearch.venueQuestion) ?? PhotoSearch.question)], photos: true, of: unit)
                let pics = await Task.detached { b.shown.compactMap { Chat.small(folder + "/" + $0.file) } }.value; try Task.checkCancellation()
                if !pics.isEmpty {
                    let a = try await who.ask(tool, b.text, images: pics); var spots: [ChatLine.Spot] = []
                    for s in a.places { try Task.checkCancellation(); let p = await Chat.onMap(s.place); spots.append(ChatLine.Spot(place: p ?? s.place, certainty: s.certainty, why: s.why, onMap: p != nil)) }
                    try Task.checkCancellation(); guard now == run, map.folder == folder else { return }
                    map.say(ChatLine(text: a.reply, spots: spots, note: "\(PhotoSearch.mark) by \(who.rawValue)", known: known), folder, unit)
                }
                guard now == run else { return }
                done += 1; failures = 0; total = done + max(0, active - 1) + waiting(map).filter { !tried.contains($0[0]) }.count
            } catch is CancellationError { return } catch {
                guard now == run else { return }
                failures += 1
                // A limit of the plan or a lost connection would fail every photo after this one.
                if failures >= 3 { let why = "\(error)"; cancel(); problem = why; return }
            }
        }
    }
}

/// At the bottom of the window.
struct SearchStatus: View {
    @ObservedObject var search: Searcher
    @EnvironmentObject var map: MapModel
    @EnvironmentObject var chat: Chat
    var body: some View {
        HStack(spacing: 8) {
            if search.running {
                ProgressView().controlSize(.mini); Text("Searching photos: \(search.done) of \(search.total) done").monospacedDigit()
                Button("Stop") { search.stop(map) }.controlSize(.small)
            } else {
                if let p = search.problem { Text("Photo search stopped: \(p)").foregroundStyle(Look.warn).lineLimit(1).help(p) }
                Button("Find Places\u{2026}") { search.asking = true }.controlSize(.small).help("Searches the photos without a location or a venue name, from what they show")
            }
        }
        .sheet(isPresented: $search.asking) { TripSheet(search: search, chat: chat, map: map) }
    }
}

private struct TripSheet: View {
    @ObservedObject var search: Searcher
    @ObservedObject var chat: Chat
    let map: MapModel
    /// Counted once: typing redraws this sheet for every letter.
    @State private var n: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Where were these photos taken?").font(.title3.weight(.semibold))
            Text("What you know narrows the search. Leave empty what you do not remember. It is only a hint: where the pin or a photo has a GPS position, that counts instead.").foregroundStyle(Look.dim)
            Grid(alignment: .leadingFirstTextBaseline, verticalSpacing: 8) {
                GridRow { Text("Country"); TextField("e.g. Japan", text: $search.trip.country) }
                GridRow { Text("City or town"); TextField("e.g. Kyoto", text: $search.trip.city) }
                GridRow { Text("Anything else"); TextField("Hotel, places visited, the occasion", text: $search.trip.more, axis: .vertical).lineLimit(2...5) }
                GridRow { Text("Search with"); Picker("", selection: $chat.who) { ForEach(Assistant.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize() }
            }.textFieldStyle(.roundedBorder)
            Text(n == 0 ? "No photos are left to search." : "GeoTag then does \(n ?? 0) search\(n == 1 ? "" : "es") in the background: one for each group, for photos without a location taken within two minutes of each other, and for each visit to a spot the camera already has, to name the place. A small copy of up to five photos of each goes to \(chat.who == .claude ? "Anthropic" : "OpenAI") and counts towards your plan. It can take hours; group photos from one place first to have fewer searches. Nothing is set without you.")
                .font(.callout).foregroundStyle(Look.dim).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer(); Button("Not Now") { search.notNow(map) }.keyboardShortcut(.cancelAction)
                Button("Start Searching") { search.begin(map, chat) }.buttonStyle(Prominent()).keyboardShortcut(.defaultAction).disabled((n ?? 0) == 0 || chat.tools[chat.who] == nil)
            }
        }.padding(20).frame(width: 480).onAppear { n = search.waiting(map).count }
    }
}
