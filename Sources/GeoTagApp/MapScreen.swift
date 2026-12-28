import AppKit
import GeoTagCore
import ImageIO
import MapKit
import SwiftUI

/// Small pictures for the grid, read from the preview inside each photo and kept in memory only.
final class Thumbs: @unchecked Sendable {
    static let shared = Thumbs()
    private let cache = NSCache<NSString, CGImage>(), queue = OperationQueue()
    init() { cache.countLimit = 1500; queue.maxConcurrentOperationCount = 6; queue.qualityOfService = .userInitiated }
    func ready(_ key: String) -> CGImage? { cache.object(forKey: key as NSString) }
    func load(_ path: String, _ key: String) async -> CGImage? {
        if let i = ready(key) { return i }
        return await withCheckedContinuation { c in
            queue.addOperation {
                autoreleasepool {
                    let i = Picture.read(path, max: 400)
                    if let i { self.cache.setObject(i, forKey: key as NSString) }
                    c.resume(returning: i)
                }
            }
        }
    }
}

struct Found: Identifiable { let id = UUID(); let place: Place; let detail: String }
/// Which photos the grid shows.
enum Only: Hashable { case all, missing, check, names }
struct Dot: Identifiable { let id: String, place: Place, count: Int, draft: Bool, doubt: Bool }

@MainActor final class MapModel: ObservableObject {
    @Published private(set) var folder = ""
    /// All photos of the folder, oldest first.
    @Published private(set) var photos: [Photo] = []
    @Published private(set) var drafts: [String: Drafts.Draft] = [:]
    @Published private(set) var checked: Set<String> = []
    @Published private(set) var outdated: [String] = []
    @Published private(set) var recent: [Place] = []
    @Published private(set) var canUndo = false
    /// Where the user was, from GeoTag's own private file.
    @Published private(set) var clues: [Clue] = []
    private var clueFile: URL?
    /// What was asked about each photo, saved in GeoTag’s own folder.
    @Published private(set) var chats = Chats()
    /// Photos the user knows were taken at one place, the group with the oldest photo first.
    @Published private(set) var groups: [[String]] = []
    private(set) var groupNumber: [String: Int] = [:]
    /// What each photo looks like, filled in after the scan.
    @Published private(set) var looks = Looks()
    @Published private(set) var looked = (done: 0, total: 0)
    private var looking2: Task<Void, Never>?, anchors: [Suggest.Known] = [], anchorAt: [String: Suggest.Known] = [:], times: [String: Date] = [:]
    /// Where the located photos of each subfolder were taken.
    private var folderSpots: [String: [Suggest.Gathering]] = [:]
    /// Worked out once, because every redraw of the grid asks again. Emptied when something they come from changes.
    private var ideas: [[String]: [Suggestion]] = [:], byFile: [String: Photo] = [:], timeline: [(time: Date, file: String)] = []
    /// Clues for the photos of this folder, with what is still to do.
    private(set) var cluesHere: [(clue: Clue, left: Int)] = []
    /// Places ready to be confirmed, for the photos that still need one.
    @Published private(set) var review: [Suggest.Row] = []
    /// Town names for rows whose place has none of its own.
    @Published private var rowNames: [String: String] = [:]
    /// The row that is open: the grid shows only its photos. A copy, so that the page does not change under the user.
    @Published private(set) var opened: Suggest.Row?
    private var reviewer: Task<Void, Never>?, stale = false, confirmed: Suggest.Row?
    /// The photo that fills the window. It was opened with a double-click.
    @Published private(set) var large: String?
    private var around: [String] = [], before: (picked: Set<String>, anchor: String?, row: String?) = ([], nil, nil), tapped: (file: String, picked: Set<String>, anchor: String?)?
    /// What the user said about this folder's trip, told to the assistant: all of it, and without country and city.
    var trip = "", tripAlso = ""
    /// The best place an assistant has named for this photo.
    func suggestion(_ file: String) -> ChatLine.Spot? { let p = chats.places(folder, file); return [p.latest.first, p.searched.first].compactMap { $0 }.first { $0.certainty != "guess" } }
    /// A photo the grid should bring into view, once.
    @Published var scrollTo: String?
    @Published private(set) var dots: [Dot] = []
    @Published var picked: Set<String> = [] { didSet { if only == .check, picked != oldValue { frame() } } }
    @Published var only = Only.all { didSet {
        guard only != oldValue else { return }; if only != .all { picked = [] }
    } }
    @Published var pin: Place? { didSet { if pin != oldValue { look(); name() } } }
    @Published var camera = MapCameraPosition.automatic
    @Published var query = ""
    @Published private(set) var found: [Found] = []
    @Published private(set) var searching = false
    @Published var message: String?
    @Published var ask = false
    @Published private(set) var info: PlaceInfo?
    @Published private(set) var looking = false
    @Published private(set) var noInfo: String?
    @Published var sight: Sight? { didSet { suggestSight(); picture() } }
    /// The panel is about the pinned place itself, not about a sight or the town.
    @Published private(set) var own = false
    @Published private(set) var known: Known?
    @Published private(set) var pictures: [PlacePhoto] = []
    @Published private(set) var street: Street?
    @Published private(set) var picturing = false
    @Published private(set) var noPictures = false
    private var pictured = "", pictureTask: Task<Void, Never>?, streetTask: Task<Void, Never>?, albums: [String: [PlacePhoto]] = [:], knowns: [String: Known?] = [:], asking: [String: Task<Known?, Error>] = [:]
    @Published var wantsInfo = UserDefaults.standard.object(forKey: "placeInfo") as? Bool ?? true { didSet { UserDefaults.standard.set(wantsInfo, forKey: "placeInfo"); look() } }
    /// The names that will go into the sidecars, as shown and edited, and what GeoTag suggested.
    @Published var names = PlaceText()
    @Published private(set) var naming = false
    @Published private(set) var noNames: String?
    @Published var wantsNames = UserDefaults.standard.object(forKey: "placeNames") as? Bool ?? true { didSet { UserDefaults.standard.set(wantsNames, forKey: "placeNames"); name(); forget() } }
    /// These names were saved before, so nothing is suggested over them.
    private var fixed = false
    private var suggested = PlaceText(), namer: Task<Void, Never>?, towns: [String: PlaceText] = [:]
    private var lookup: Task<Void, Never>?, seen: [String: PlaceInfo] = [:]
    var region: MKCoordinateRegion?
    let peeker = Peeker()
    /// What Apple Maps lists for a place that was clicked. `item` is nil if it lists nothing under that name.
    struct Listing { var place: Place, item: MKMapItem? }
    @Published var listing: Listing?
    /// The listing shown with Apple's photos and opening hours.
    @Published var detail: MKMapItem?
    private var finding: Task<Void, Never>?
    private var store: Drafts?, anchor: String?, search: Task<Void, Never>?

    func open(_ path: String?) { guard store == nil else { return }; let u = path.map { URL(fileURLWithPath: $0) } ?? Drafts.standard; clueFile = Clue.file(beside: u); do { store = try Drafts(u); chats = try Chats(Chats.file(beside: u)) } catch { message = "\(error)" } }
    var ready: Bool { store != nil }

    /// Empties the window of its folder. Nothing saved is touched.
    func close() {
        looking2?.cancel(); finding?.cancel(); peeker.close(); looks = Looks(); looked = (0, 0); folder = ""; photos = []; byFile = [:]; times = [:]; timeline = []; clues = []
        picked = []; anchor = nil; large = nil; opened = nil; confirmed = nil; review = []; pin = nil; found = []; listing = nil; camera = .automatic; trip = ""; tripAlso = ""; refresh()
    }
    func show(_ s: Scan) {
        let same = s.folder == folder
        folder = s.folder; photos = GeoTagCore.Timeline.sorted(s.photos); if !same { pin = nil; found = []; camera = .automatic }
        do { clues = try clueFile.map(Clue.read) ?? [] } catch { clues = []; message = "\(error)" }
        picked = []; anchor = nil; large = nil; if !same { review = []; opened = nil; confirmed = nil }; times = GeoTagCore.Timeline.times(photos)
        byFile = Dictionary(photos.map { ($0.file, $0) }) { a, _ in a }
        timeline = photos.compactMap { p in times[p.file].map { ($0, p.file) } }.sorted { $0.0 < $1.0 }
        refresh(); look(at: photos)
        // A folder opens on the photos still to do. Scan Again keeps what was chosen.
        if !same { only = missingAll > 0 ? .missing : .all }
    }
    private func refresh() {
        drafts = store?.drafts(folder, photos) ?? [:]; checked = store?.checked(folder, photos) ?? [];
        let at = Dictionary(uniqueKeysWithValues: photos.enumerated().map { ($0.element.file, $0.offset) })
        let g = (store?.groups(folder) ?? []).map { $0.filter { at[$0] != nil } }.filter { $0.count > 1 }.sorted { ($0.compactMap { at[$0] }.min() ?? 0) < ($1.compactMap { at[$0] }.min() ?? 0) }
        groupNumber = Dictionary(g.enumerated().flatMap { n, m in m.map { ($0, n + 1) } }) { a, _ in a }; groups = g; outdated = store?.outdated(folder, photos) ?? []; recent = store?.recent ?? []; canUndo = store?.canUndo ?? false
        // One dot per place, however many photos were taken there.
        var n: [String: Dot] = [:]
        for p in photos {
            let d = drafts[p.file]?.namesOnly == false; guard let q = drafts[p.file]?.place ?? p.shown.flatMap({ Place($0.latitude, $0.longitude) }) else { continue }
            let w = !d && doubt(p) != nil, k = q.coordinates + (d ? "d" : w ? "w" : ""); n[k] = Dot(id: k, place: q, count: (n[k]?.count ?? 0) + 1, draft: d, doubt: w)
        }
        dots = n.values.sorted { $0.id < $1.id }
        anchors = photos.compactMap { p in guard let t = times[p.file], let q = position(p) else { return nil }; let d = drafts[p.file]; return Suggest.Known(file: p.file, time: t, place: q, name: d?.text?.line ?? d?.place.name ?? p.names.map(\.line)) }.sorted { $0.time < $1.time }
        anchorAt = Dictionary(anchors.map { ($0.file, $0) }) { a, _ in a }
        folderSpots = Dictionary(grouping: anchors) { Self.dir($0.file) }.mapValues(Suggest.gatherings)
        cluesHere = clues.filter { c in photos.contains(where: c.covers) }.map { ($0, waiting($0).count) }
        review = review.compactMap { r in var r = r; r.files.removeAll { byFile[$0].map { !pending($0) } ?? true }; return r.files.isEmpty ? nil : r }
        forget()
    }

    /// Where the photo was, if that can be trusted: set by the user, or a good position from the camera.
    func position(_ p: Photo) -> Place? {
        if let d = drafts[p.file] { return d.place }
        return doubt(p) != nil || p.state == .invalid ? nil : p.shown.flatMap { Place($0.latitude, $0.longitude, name: p.names?.sub.isEmpty == false ? p.names?.sub : nil) }
    }
    /// What each photo looks like, a few at a time, so that results show as they come.
    private func look(at all: [Photo]) {
        looking2?.cancel(); looks = Looks(); forget(); let folder = folder, files = all.filter { $0.state != .unreadable }.map(\.file); looked = (0, files.count)
        looking2 = Task {
            for start in stride(from: 0, to: files.count, by: 32) {
                let some = Array(files[start..<min(start + 32, files.count)]), new = await Looks.read(folder, some)
                if Task.isCancelled || folder != self.folder { return }
                forget(); looks.add(new); looked = (start + some.count, files.count)
            }
        }
    }
    private func forget() { ideas = [:]; reviewSoon() }
    /// A few photos at a time, so that the window keeps answering. While the images are still being read, not all the time.
    private func reviewSoon() {
        stale = true; guard reviewer == nil else { return }
        reviewer = Task {
            while stale {
                try? await Task.sleep(for: .milliseconds(review.isEmpty || looked.done >= looked.total ? 300 : 4000)); stale = false
                let at = folder, units = PhotoSearch.units(photos, groups, needs: { $0.state != .unreadable && pending($0) }, searched: { _ in false })
                @MainActor func only(_ test: (Photo) -> Bool) -> [[String]] { units.map { u in u.filter { byFile[$0].map(test) ?? false } }.filter { !$0.isEmpty } }
                // Without a location, or with a doubtful one, a place has to be suggested. The others only wait to be confirmed.
                for (i, u) in only(unplaced).enumerated() { _ = suggestions(u); if i % 8 == 7 { try? await Task.sleep(for: .milliseconds(1)); if at != folder { break } } }
                guard at == folder else { stale = true; continue }
                let asked = Suggest.review(only(unplaced)) { suggestions($0).first }
                let own = Suggest.spots(only { pending($0) && !unplaced($0) }, at: { byFile[$0].flatMap(ownPosition) }, venue: { byFile[$0].flatMap(venue) })
                review = asked.filter(\.sure) + own + asked.filter { !$0.sure }
            }
            reviewer = nil
        }
    }
    /// What a row is called: its place, or for a bare position, where that is near.
    func title(_ r: Suggest.Row) -> String { r.name.hasPrefix("Same as ") ? rowNames[r.id] ?? "Unnamed place" : r.name }
    func lookUp(_ r: Suggest.Row) async {
        guard r.name.hasPrefix("Same as "), rowNames[r.id] == nil, wantsNames, let p = r.place else { return }
        // Kept, so that confirming the card does not have to ask again.
        var known = towns[Self.spot(p)]; if known == nil { known = await Self.town(p); if let known { towns[Self.spot(p)] = known } }
        guard let t = known else { return }
        let near = t.sub.isEmpty ? t.city : t.sub; if !near.isEmpty { rowNames[r.id] = "Near " + near }
    }
    /// A photo of this folder by its name.
    func photo(_ file: String) -> Photo? { byFile[file] }
    /// Shows only this row’s photos, all selected, and its place on the map. Nothing is set.
    func open(_ r: Suggest.Row) { large = nil; opened = r; picked = Set(r.files); anchor = r.files.first; found = []; if let p = r.place { put(p) } else { pin = nil } }
    func back() { large = nil; opened = nil; confirmed = nil; picked = []; peeker.close() }
    /// Gives a row’s place to these photos of it, once the town is known. Not if the pin or the page changes meanwhile.
    func confirm(_ r: Suggest.Row, _ files: Set<String>) { guard confirming == 0 else { return }; confirming = 1; Task { await give(r, files); confirming = 0 } }
    /// Several places, one after the other, each to its own photos.
    func confirm(_ rows: [Suggest.Row]) {
        guard confirming == 0 else { return }; confirming = rows.count
        Task { for r in rows { guard await give(r, Set(r.files)) else { break }; confirming = max(1, confirming - 1) }; confirming = 0 }
    }
    /// Places still being confirmed. Looking up towns takes a while when there are many.
    @Published private(set) var confirming = 0
    @discardableResult private func give(_ r: Suggest.Row, _ files: Set<String>) async -> Bool {
        guard let place = r.place else { return false }
        let page = opened?.id, at = folder
        if r.own {
            var t = PlaceText()
            // The nearest sight is only a guess, so the place itself stays empty.
            if wantsNames { guard let found = await town(near: place) else { return unanswered() }; t = found; t.sub = r.name == Suggest.unnamed ? "" : r.name }
            guard folder == at else { return false }
            confirmed = opened?.id == r.id ? opened : nil; keep(files, t); return true
        }
        put(place)
        while naming { try? await Task.sleep(for: .milliseconds(50)) }
        guard pin == place, opened?.id == page else { return false }
        if wantsNames, names.city.isEmpty, names.country.isEmpty {
            guard var found = await town(near: place) else { return unanswered() }
            guard pin == place, opened?.id == page else { return false }
            found.sub = names.sub; names = found
        }
        confirmed = page == nil ? nil : opened
        set(pin, photos.filter { files.contains($0.file) && unplaced($0) })
        return true
    }
    private func unanswered() -> Bool {
        message = "Apple did not answer with the town, so this place and those after it are not confirmed. Try again in a minute. To confirm GPS only, untick Write place names on the Photos page."
        return false
    }
    private static func spot(_ p: Place) -> String { String(format: "%.3f, %.3f", locale: Locale(identifier: "en_US_POSIX"), p.latitude, p.longitude) }
    /// The town there. Apple limits how fast it answers, so this keeps what it was told, waits between questions and asks again.
    private func town(near p: Place) async -> PlaceText? {
        let k = Self.spot(p); if let t = towns[k] ?? towns[p.coordinates] { return t }
        for wait in [1100, 5000, 20_000, 40_000] {
            try? await Task.sleep(for: .milliseconds(wait))
            if let t = await Self.town(p) { towns[k] = t; return t }
        }
        return nil
    }
    /// Each photo keeps its own position, which goes into its sidecar with this town.
    private func keep(_ files: Set<String>, _ text: PlaceText) {
        // A RAW and its JPEG share one sidecar, so both are taken.
        let chosen = Set(files), pairs = Set(photos.filter { chosen.contains($0.file) }.map(\.pair))
        let who = photos.filter { pairs.contains($0.pair) && pending($0) && $0.shown != nil }
        guard let store, !who.isEmpty else { return }
        do { try store.keep(who.map { ($0, text) }, folder); let at = review.firstIndex { $0.id == opened?.id }; refresh(); follow(at) } catch { message = "\(error)" }
    }
    /// The camera was right about these doubtful photos, confirmed on the card.
    func confirmCamera(_ files: Set<String>) {
        confirm(Suggest.spots([files.sorted()], at: { byFile[$0].flatMap { p in doubtful(p) ? ownPosition(p) : nil } }, venue: { byFile[$0].flatMap(venue) }))
    }
    func ownPosition(_ p: Photo) -> Place? { (p.sidecar.fix ?? p.camera.fix).flatMap { Place($0.latitude, $0.longitude) } }
    private func venue(_ p: Photo) -> Suggest.Venue? {
        ownPosition(p).flatMap { at in let s = chats.places(folder, p.file); return Suggest.venue(clues, p, at, found: s.latest + s.searched) }
    }
    /// A receipt or the like already names the place, so there is nothing to search for.
    func named(_ p: Photo) -> Bool { ownPosition(p).flatMap { Suggest.venue(clues, p, $0) }.map { !$0.rough && $0.place.name != nil } ?? false }
    /// Waiting to be confirmed where the camera says it was.
    func cameraPlaced(_ p: Photo) -> Bool { pending(p) && !unplaced(p) }
    /// The open row loses the photos that now have a location. When none are left, the row after it opens.
    private func follow(_ at: Int?) {
        guard var r = opened else { return }
        r.files.removeAll { byFile[$0].map { !pending($0) } ?? true }
        if !r.files.isEmpty { opened = r; picked.formIntersection(r.files); return }
        if let at, !review.isEmpty { open(review[min(at, review.count - 1)]) } else { back() }
    }
    private static func dir(_ file: String) -> String { (file as NSString).deletingLastPathComponent }
    /// Places the user can confirm for these photos, best first.
    func suggestions(_ files: [String]) -> [Suggestion] {
        if let s = ideas[files] { return s }
        let s = work(out: files); ideas[files] = s; return s
    }
    private func work(out files: [String]) -> [Suggestion] {
        let set = Set(files), some = files.compactMap { times[$0] }.sorted()
        var out: [Suggestion] = []
        if let a = some.first, let b = some.last {
            out += Suggest.inTime(a, b, anchors.filter { !set.contains($0.file) })
            let mine = files.compactMap { byFile[$0] }
            out += clues.filter { c in mine.contains(where: c.covers) }.map(Suggest.fromClue)
        }
        for f in files.prefix(8) { out += Suggest.fromChat(chats.places(folder, f), nearby: false) }
        if out.allSatisfy({ $0.rank < 80 }), let first = some.first {
            var low = 0, high = timeline.count
            while low < high { let m = (low + high) / 2; if timeline[m].time < first - Suggest.close { low = m + 1 } else { high = m } }
            for (_, file) in timeline[low...].prefix(while: { $0.time <= first + Suggest.close }) where !set.contains(file) {
                out += Suggest.fromChat(chats.places(folder, file), nearby: true)
            }
        }
        let sample = files.prefix(3)
        let best = anchors.filter { !set.contains($0.file) }.compactMap { k in sample.compactMap { looks.distance($0, k.file) }.min().map { (k, $0) } }.filter { $0.1 <= Suggest.alike }.sorted { $0.1 < $1.1 }.prefix(3)
        out += best.compactMap { Suggest.looksLike($0.0, $0.1) }
        // Only when nothing better is known: most of the same folder was taken at one spot.
        let dirs = Set(files.map(Self.dir))
        if !out.contains(where: \.strong), dirs.count == 1, let d = dirs.first, let s = Suggest.fromFolder(folderSpots[d] ?? [], folder: d.isEmpty ? nil : (d as NSString).lastPathComponent) { out.append(s) }
        return Suggest.merge(out)
    }
    /// Unconfirmed places the assistant named, with when those photos were taken.
    var guesses: [(time: Date, place: Place, certainty: String)] {
        photos.compactMap { p in guard anchorAt[p.file] == nil, let t = times[p.file], let s = suggestion(p.file) else { return nil }; return (t, s.place, s.certainty) }
    }
    func time(_ file: String) -> Date? { times[file] }
    /// These photos and those taken within moments of them.
    func around(_ files: [String]) -> [String] {
        var out = Set(files)
        for t in files.compactMap({ times[$0] }) {
            var low = 0, high = timeline.count
            while low < high { let m = (low + high) / 2; if timeline[m].time < t - Suggest.close { low = m + 1 } else { high = m } }
            out.formUnion(timeline[low...].prefix(while: { $0.time <= t + Suggest.close }).map(\.file))
        }
        return out.sorted()
    }
    /// How many places are known within three hours of these photos.
    func knownNear(_ files: [String]) -> Int {
        let t = files.compactMap { times[$0] }.sorted(); guard let a = t.first, let b = t.last else { return 0 }
        return Set(anchors.filter { $0.time >= a - 10_800 && $0.time <= b + 10_800 }.map { String(format: "%.3f,%.3f", $0.place.latitude, $0.place.longitude) }).count
    }
    /// Taken within moments of a photo with a known position, so there is nothing to search for.
    func settled(_ file: String) -> Bool { times[file].map { Suggest.settled(file, $0, anchors) } ?? false }
    func located(_ p: Photo) -> Bool { drafts[p.file] != nil || p.shown != nil }
    /// The camera has a position, but probably not the right one, and the user has not set another.
    func doubtful(_ p: Photo) -> Bool { drafts[p.file].map(\.namesOnly) ?? true && doubt(p) != nil }
    /// No location yet, or one that cannot be trusted.
    func unplaced(_ p: Photo) -> Bool { !located(p) || doubtful(p) }
    /// Still to be confirmed by the user: unplaced, or placed by the camera but not yet said so in the sidecar.
    func pending(_ p: Photo) -> Bool { unplaced(p) || drafts[p.file] == nil && p.unwritten(names: wantsNames) }
    /// What is doubtful about the camera's position, unless the user found it right.
    func doubt(_ p: Photo) -> String? { checked.contains(p.file) ? nil : p.doubt }
    /// Has a good position of its own, but no names, neither in the sidecar nor waiting here.
    func nameless(_ p: Photo) -> Bool { drafts[p.file] == nil && p.names == nil && p.shown != nil && doubt(p) == nil && p.state != .invalid }
    var namelessAll: Int { photos.lazy.filter { self.nameless($0) }.count }
    var chosenNameless: Int { chosen.lazy.filter { self.nameless($0) }.count }
    var chosenDoubtful: Int { chosen.lazy.filter { self.doubtful($0) }.count }
    func right() { check(true, chosen.filter(doubtful)) }
    func check(_ on: Bool, _ who: [Photo]) { do { try store?.check(on, folder, who); refresh(); if only != .all { picked = [] } } catch { message = "\(error)" } }
    var doubtfulAll: Int { photos.lazy.filter { self.doubtful($0) }.count }
    private func fits(_ p: Photo) -> Bool { switch only { case .all: true; case .missing: !located(p); case .check: doubtful(p); case .names: nameless(p) } }
    var missingAll: Int { photos.lazy.filter { !self.located($0) }.count }
    var visible: [Photo] { GeoTagCore.Timeline.together(photos.filter { fits($0) || picked.contains($0.file) }, groups) }
    /// These photos and the rest of their groups.
    func whole(_ s: Set<String>) -> Set<String> { groups.filter { !s.isDisjoint(with: $0) }.reduce(into: s) { $0.formUnion($1) } }
    /// The number of the group, if the selection is all in one.
    var pickedGroup: Int? { let n = Set(picked.map { groupNumber[$0] ?? 0 }); return n.count == 1 && n.first! > 0 ? n.first : nil }
    var canGroup: Bool { ready && picked.count > 1 && !(pickedGroup.map { groups[$0 - 1].count == picked.count } ?? false) }
    var canUngroup: Bool { ready && picked.contains { groupNumber[$0] != nil } }
    /// Grouped photos get one chat, made of all of theirs.
    func group() { do { let f = chosen.map(\.file); try store?.group(true, folder, f); refresh(); try chats.merge(folder, f); forget() } catch { message = "\(error)" } }
    func ungroup(_ files: [String]? = nil) { do { try store?.group(false, folder, files ?? Array(picked)); refresh() } catch { message = "\(error)" } }
    /// Photos without a location from the time of a clue.
    func waiting(_ c: Clue) -> [Photo] { photos.filter { !located($0) && c.covers($0) } }
    /// Puts the pin at a clue and selects its photos. Nothing is set.
    func use(_ c: Clue) {
        let w = Set(waiting(c).map(\.file))
        picked = whole(w).filter { f in w.contains(f) || photos.contains { $0.file == f && !located($0) } }; found = []; put(c.place); scrollTo = (visible.first { w.contains($0.file) } ?? visible.first(where: c.covers))?.file
    }
    private static func townAndCountry(_ t: PlaceText?) -> String { [t?.city, t?.country].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ") }
    /// What an assistant is told besides the chat, and the photos that may be shown to it.
    func brief(_ lines: [Ask.Line], photos send: Bool, of files: [String]? = nil, pinned: Bool = false, added: Int = 0) -> (text: String, shown: [Photo]) {
        let set = files.map(Set.init) ?? picked, who = photos.filter { set.contains($0.file) }, numbers = Set(who.map { groupNumber[$0.file] ?? 0 }), shown = send ? Ask.sample(who.filter { $0.state != .unreadable }) : []
        return (Ask.text(lines, picked: who, all: photos, clues: clues, pin: files == nil || pinned ? pin : nil, shown: shown, together: who.count > 1 && numbers.count == 1 && numbers != [0], trip: trip, also: tripAlso, guesses: guesses, added: added, pinTown: Self.townAndCountry(names), town: { p in
            // A location set here replaces the sidecar's, so its old names no longer count.
            if let d = self.drafts[p.file] { return Self.townAndCountry(d.text ?? self.towns[d.place.coordinates]) }
            return Self.townAndCountry(p.names ?? p.shown.flatMap { Place($0.latitude, $0.longitude) }.flatMap { self.towns[$0.coordinates] }) }) { p in
            if let d = self.drafts[p.file] { return d.place }; return self.doubt(p) != nil || p.state == .invalid ? nil : p.shown.flatMap { Place($0.latitude, $0.longitude, name: p.names?.sub.isEmpty == false ? p.names?.sub : nil) }
        }, shown)
    }
    private var chosen: [Photo] { photos.filter { picked.contains($0.file) } }
    /// Selected photos that still have no location of their own.
    var chosenNeeding: Int { chosen.lazy.filter { !self.located($0) || self.doubtful($0) }.count }
    /// The selected photos and the rest of their groups, oldest first.
    var chosenWhole: [String] { let all = whole(picked); return photos.filter { all.contains($0.file) }.map(\.file) }
    /// Whose chat is shown: the photo clicked last, with its group, or "" with none selected. Other selected photos are not part of it.
    var chatPhotos: [String] {
        guard let f = anchor.flatMap({ picked.contains($0) ? $0 : nil }) ?? chosen.first?.file else { return [""] }
        guard let n = groupNumber[f] else { return [f] }
        let group = Set(groups[n - 1]); return photos.filter { group.contains($0.file) }.map(\.file)
    }
    func say(_ line: ChatLine, _ folder: String, _ files: [String]) { forget(); do { try chats.add(line, folder, files) } catch { message = "\(error)" } }
    func keepPicture(_ d: Data) -> String? { do { return try chats.keep(d) } catch { message = "\(error)"; return nil } }
    func picture(_ name: String) -> URL? { chats.picture(name) }
    func startOver(_ files: [String]) { forget(); do { try chats.restart(folder, files) } catch { message = "\(error)" } }
    var chosenWithGPS: Int { chosen.lazy.filter { $0.shown != nil }.count }

    func click(_ f: String, _ m: NSEvent.ModifierFlags) {
        if let r = opened {
            let some: Set<String> = m.contains(.option) ? [f] : whole([f]).intersection(r.files)
            if m.contains(.shift), let a = anchor.flatMap(r.files.firstIndex(of:)), let b = r.files.firstIndex(of: f) { picked.formUnion(r.files[min(a, b)...max(a, b)]); return }
            if picked.contains(f) { picked.subtract(some) } else { picked.formUnion(some) }
            anchor = f; return
        }
        let v = visible.map(\.file)
        if m.contains(.shift), let a = anchor.flatMap(v.firstIndex(of:)), let b = v.firstIndex(of: f) { let r = whole(Set(v[min(a, b)...max(a, b)])); picked = m.contains(.command) ? picked.union(r) : r; return }
        // A click takes the whole group; with Option only the one photo.
        let one = m.contains(.option) ? [f] : whole([f])
        if m.contains(.command) { if picked.contains(f) { picked.subtract(one) } else { picked.formUnion(one) } } else { picked = one }
        anchor = f
    }
    /// A click selects. The second click of a double-click opens the photo large and leaves the selection as it was.
    func tap(_ f: String, _ m: NSEvent.ModifierFlags) {
        if let e = NSApp.currentEvent, e.type == .leftMouseUp || e.type == .leftMouseDown, e.clickCount > 1, let t = tapped, t.file == f { picked = t.picked; anchor = t.anchor; enlarge(f) }
        else { tapped = (f, picked, anchor); click(f, m) }
    }
    /// The arrow keys then walk through what the page was showing.
    func enlarge(_ f: String, among: [String]? = nil) {
        guard byFile[f] != nil else { return }
        if large == nil {
            let row = opened.map { Set($0.files) }
            around = among ?? (row.map { r in GeoTagCore.Timeline.together(photos.filter { r.contains($0.file) }, groups) } ?? visible).map(\.file)
            before = (picked, anchor, opened?.id)
        }
        peeker.close(); view(f)
    }
    /// The photo shown large is the selection, with its group.
    private func view(_ f: String) { large = f; picked = opened.map { whole([f]).intersection($0.files) } ?? whole([f]); anchor = f }
    var largeAt: (index: Int, count: Int)? { large.flatMap(around.firstIndex(of:)).map { ($0, around.count) } }
    func walk(_ by: Int) { if let i = largeAt?.index, around.indices.contains(i + by) { view(around[i + by]) } }
    /// Back to the selection as it was, unless another place has been opened meanwhile.
    func shrink() {
        guard large != nil else { return }; scrollTo = large; large = nil
        guard opened?.id == before.row else { return }
        picked = opened.map { before.picked.intersection($0.files) } ?? before.picked; anchor = before.anchor
    }
    /// Takes the selected photos and a place to the Photos page, where the map is.
    var mapPage: () -> Void = {}
    var reviewPage: () -> Void = {}
    func showOnMap(_ p: Place?) {
        let files = picked; shrink(); let chosen = opened == nil ? picked : files
        if opened != nil { back() }
        mapPage(); picked = chosen; if let p { put(p); lookFor(p) } else { pin = nil }
    }
    func pickAll() { picked = Set(visible.map(\.file)) }
    func pickMissing() { picked = Set(visible.filter { !located($0) }.map(\.file)) }

    /// Puts the pin somewhere. Nothing is set until the user says so.
    /// A click on the map: the shop or sight under the pointer, if there is one.
    func lookAt(_ p: Place, within metres: Double) {
        finding = Task {
            let items = (try? await MKLocalSearch(request: MKLocalPointsOfInterestRequest(center: p.point, radius: metres)).start())?.mapItems ?? []
            let near = items.compactMap { i in Place(i.placemark.coordinate.latitude, i.placemark.coordinate.longitude, name: i.name).map { (i, $0) } }.min { $0.1.distance(p) < $1.1.distance(p) }
            if let near, !Task.isCancelled { listing = Listing(place: near.1, item: near.0) }
        }
    }
    /// A named place from the chat, a suggestion or Where you were.
    func lookFor(_ p: Place) {
        guard let name = p.name else { return }
        finding?.cancel(); finding = Task {
            let r = MKLocalSearch.Request(); r.naturalLanguageQuery = name; r.region = MKCoordinateRegion(center: p.point, latitudinalMeters: 1500, longitudinalMeters: 1500)
            let all = ((try? await MKLocalSearch(request: r).start())?.mapItems ?? []).compactMap { i in Place(i.placemark.coordinate.latitude, i.placemark.coordinate.longitude, name: i.name).map { (i, $0) } }
            let like = all.filter { Answer.same($0.1.name ?? "", name) && $0.1.distance(p) < 3000 }.min { $0.1.distance(p) < $1.1.distance(p) }
            if !Task.isCancelled { listing = Listing(place: p, item: like?.0) }
        }
    }
    func put(_ p: Place, move: Bool = true) { finding?.cancel(); listing = nil; pin = p; if move { camera = .region(MKCoordinateRegion(center: p.point, latitudinalMeters: 900, longitudinalMeters: 900)) } }
    /// Where the selected photos are now, each place once.
    var present: [Place] {
        var seen = Set<String>()
        return chosen.compactMap { drafts[$0.file]?.place ?? $0.shown.flatMap { Place($0.latitude, $0.longitude) } }.filter { seen.insert($0.coordinates).inserted }
    }
    /// Brings the present locations of the selected photos into view, if they are not.
    private func frame() {
        let p = present; guard !p.isEmpty else { return }
        if let r = region, p.allSatisfy({ abs($0.latitude - r.center.latitude) < r.span.latitudeDelta * 0.45 && abs($0.longitude - r.center.longitude) < r.span.longitudeDelta * 0.45 }) { return }
        let q = p + (pin.map { [$0] } ?? []), a = q.map(\.latitude), b = q.map(\.longitude)
        camera = .region(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (a.min()! + a.max()!) / 2, longitude: (b.min()! + b.max()!) / 2), span: MKCoordinateSpan(latitudeDelta: min(170, max(0.008, (a.max()! - a.min()!) * 1.4)), longitudeDelta: min(350, max(0.012, (b.max()! - b.min()!) * 1.4)))))
    }
    func go() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines); search?.cancel(); found = []; searching = false; if q.isEmpty { return }
        if let p = Place.parse(q) { put(p); return }
        if q.lowercased().hasPrefix("http") { message = "This link has no coordinates in it. Open it in a browser and copy the long address from there, or copy the coordinates."; return }
        searching = true; let r = MKLocalSearch.Request(); r.naturalLanguageQuery = q; if let region { r.region = region }
        search = Task {
            let out = try? await MKLocalSearch(request: r).start(); if Task.isCancelled { return }
            searching = false
            found = (out?.mapItems ?? []).prefix(8).compactMap { i in let c = i.placemark.coordinate; return Place(c.latitude, c.longitude, name: i.name).map { Found(place: $0, detail: [i.placemark.locality, i.placemark.administrativeArea, i.placemark.country].compactMap { $0 }.joined(separator: ", ")) } }
            if found.isEmpty { message = "Nothing found for \u{201c}\(q)\u{201d}. Search needs the internet; coordinates work without it." }
        }
    }
    /// Asks Wikipedia about the pin, a moment after it stopped moving.
    func look() {
        lookup?.cancel(); looking = false; noInfo = nil
        own = false; known = nil; stroll()
        guard wantsInfo, let p = pin else { info = nil; sight = nil; return }
        // The pin was put on a sight already in the list: keep the list, only show that one.
        if let s = info?.sights.first(where: { $0.place == p }) { sight = s; return }
        info = nil; own = p.name != nil; sight = nil; looking = true
        lookup = Task {
            try? await Task.sleep(for: .milliseconds(500)); if Task.isCancelled { return }
            do {
                async let about = self.about(p)
                let i: PlaceInfo; if let k = seen[p.coordinates] { i = k } else { i = try await Guide.look(p) }
                if Task.isCancelled { return }
                seen[p.coordinates] = i; info = i
                // Pinned by name: the panel stays about that place, unless the user has clicked something else in the list.
                if let n = p.name, !i.sights.contains(where: { $0.title == n }) { do { let k = try await about; if Task.isCancelled { return }; known = k } catch { if Task.isCancelled { return }; noInfo = "Wikipedia did not answer about this place. Try again in a minute." }; looking = false; if own || sight != nil { return } }
                own = false
                // Show a sight only if the pin is at it, or the search was for it. Otherwise the destination comes first.
                sight = i.sights.first { $0.title == p.name } ?? i.sights.first { $0.metres < 150 && ($0.listed || Guide.isVisited($0)) }
            } catch { if Task.isCancelled { return }; noInfo = "Place information needs the internet." }
            looking = false
        }
    }
    private func about(_ p: Place) async throws -> Known? {
        guard let n = p.name else { return nil }; let k = n + p.coordinates; if let x = knowns[k] { return x }
        // The text and the photos both need this answer: ask once.
        let t = asking[k] ?? Task { try await Guide.known(n, p) }; asking[k] = t; defer { asking[k] = nil }
        let x = try await t.value; knowns[k] = .some(x); return x
    }
    /// Shows the pinned place, a sight or the town in the panel.
    func tell(_ s: Sight?, own o: Bool = false) { own = o; sight = s }
    /// Photos of what the panel is about, from Wikimedia Commons.
    private func picture() {
        noPictures = false
        guard wantsInfo, let p = pin else { pictureTask?.cancel(); pictures = []; pictured = ""; picturing = false; return }
        guard let what: (name: String, at: Place, km: Double) = own ? p.name.map({ ($0, p, 0.5) }) : sight.map({ ($0.title, $0.place, 0.5) }) ?? info?.destination.map({ ($0.title, p, 10) }) else { pictureTask?.cancel(); pictures = []; pictured = ""; picturing = false; return }
        let k = what.name + what.at.coordinates; if k == pictured { return }; pictured = k; pictureTask?.cancel(); pictures = albums[k] ?? []; picturing = albums[k] == nil; if !picturing { return }
        pictureTask = Task {
            try? await Task.sleep(for: .milliseconds(500)); if Task.isCancelled { return }
            let mine = own, seeing = sight != nil
            let a = try? await { () async throws -> [PlacePhoto] in
                let album = mine ? try await about(p)?.album : seeing ? try await Guide.album(article: what.name) : nil
                return try await Guide.pictures(what.name, what.at, km: what.km, album: album ?? .init())
            }(); if Task.isCancelled { return }
            picturing = false; if let a { albums[k] = a; pictures = a } else { pictured = ""; noPictures = true }
        }
    }
    func retryPictures() { pictured = ""; picture() }
    struct Street { let scene: MKLookAroundScene, image: NSImage }
    /// Apple's street view at the pin, where there is one.
    private func stroll() {
        streetTask?.cancel(); street = nil; guard wantsInfo, let p = pin else { return }
        streetTask = Task {
            try? await Task.sleep(for: .milliseconds(500)); if Task.isCancelled { return }
            guard let s = try? await MKLookAroundSceneRequest(coordinate: p.point).scene, !Task.isCancelled else { return }
            let o = MKLookAroundSnapshotter.Options(); o.size = CGSize(width: 300, height: 200)
            guard let i = try? await MKLookAroundSnapshotter(scene: s, options: o).snapshot.image, !Task.isCancelled else { return }; street = Street(scene: s, image: i)
        }
    }
    /// Takes a suggestion, except where the user has typed something else.
    private func suggest(_ new: PlaceText) {
        func take(_ k: WritableKeyPath<PlaceText, String>) { if names[keyPath: k] == suggested[keyPath: k] { names[keyPath: k] = new[keyPath: k] } }
        take(\.sub); take(\.city); take(\.state); take(\.country); take(\.code); suggested = new
    }
    private func suggestSight() {
        guard wantsNames, !fixed, let p = pin, p.name == nil, let s = sight, s.place == p || s.metres < 150, suggested.sub != s.title else { return }
        var n = suggested; n.sub = s.title; suggest(n)
    }
    /// Asks Apple for the town and country at the pin, a moment after it stopped moving.
    func name() {
        namer?.cancel(); naming = false; noNames = nil; names = PlaceText(); suggested = PlaceText(); fixed = false
        guard wantsNames, let p = pin else { return }
        // Names saved with this place before, by hand or not, come first.
        if let t = drafts.values.first(where: { $0.place == p && $0.text != nil })?.text { names = t; fixed = true; return }
        suggest(PlaceText(sub: p.name ?? "")); suggestSight()
        if let t = towns[p.coordinates] { suggest(with(t)); return }
        naming = true
        namer = Task {
            try? await Task.sleep(for: .milliseconds(400)); if Task.isCancelled { return }
            let t = await Self.town(p); if Task.isCancelled { return }; naming = false
            guard let t else { noNames = "Town and country not found. You can type them."; return }
            towns[p.coordinates] = t; suggest(with(t))
        }
    }
    /// Town and country from Apple, or nil after 8 seconds.
    private static func town(_ p: Place) async -> PlaceText? {
        let g = CLGeocoder(), limit = Task { try? await Task.sleep(for: .seconds(8)); if !Task.isCancelled { g.cancelGeocode() } }
        let m = try? await g.reverseGeocodeLocation(CLLocation(latitude: p.latitude, longitude: p.longitude), preferredLocale: Locale(identifier: "en")).first; limit.cancel()
        guard let m, m.country != nil || m.locality != nil else { return nil }
        let city = m.locality ?? "", state = m.administrativeArea ?? ""
        return PlaceText(sub: m.areasOfInterest?.first ?? "", city: city, state: state == city ? "" : state, country: m.country ?? "", code: m.isoCountryCode ?? "")
    }

    @Published private(set) var filling = false
    @Published private(set) var filled = 0
    @Published private(set) var toFill = 0
    private var filler: Task<Void, Never>?
    /// Finds town and country for the selected photos, each at its own position. One question per 100 m, and slowly, because Apple limits them.
    func fill() {
        let who = chosen.filter(nameless), at = folder; guard !filling, !who.isEmpty else { return }
        let spots = Dictionary(grouping: who) { p in String(format: "%.3f, %.3f", locale: Locale(identifier: "en_US_POSIX"), p.shown!.latitude, p.shown!.longitude) }.sorted { $0.key < $1.key }
        filling = true; filled = 0; toFill = spots.count
        filler = Task {
            var out: [(photo: Photo, text: PlaceText)] = [], failed = 0, inRow = 0
            for (k, group) in spots {
                if Task.isCancelled || inRow >= 3 { break }
                guard let p = Place.parse(k) else { continue }
                var t = towns[k]
                if t == nil {
                    if filled > 0 { try? await Task.sleep(for: .milliseconds(1100)) }; if Task.isCancelled { break }
                    t = await Self.town(p); if t == nil, !Task.isCancelled { try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { t = await Self.town(p) } }
                }
                filled += 1
                // The nearest sight is only a guess, so the place itself stays empty.
                if var t { towns[k] = t; t.sub = ""; out += group.map { ($0, t) }; inRow = 0 } else if !Task.isCancelled { failed += 1; inRow += 1 }
            }
            let stopped = Task.isCancelled; filling = false
            do { try store?.name(out, at); refresh(); if folder == at, only != .all { picked = [] } } catch { message = "\(error)"; return }
            if failed > 0, !stopped { message = "Names were found for \(out.count) of \(who.count) photos. Apple did not answer for the others; try them again in a minute." }
        }
    }
    func stopFilling() { filler?.cancel() }
    /// Gives the selected photos the names in the fields, and leaves their positions alone.
    func useTyped() { do { try store?.name(chosen.filter { $0.shown != nil && drafts[$0.file].map(\.namesOnly) ?? true }.map { ($0, names) }, folder); refresh(); if only != .all { picked = [] } } catch { message = "\(error)" } }
    /// The searched name or the sight, if there is one, is better than Apple's area name.
    private func with(_ t: PlaceText) -> PlaceText { var t = t; if !suggested.sub.isEmpty { t.sub = suggested.sub }; return t }
    /// The location of the one selected photo, if it has one.
    var photoPlace: Place? { guard picked.count == 1, let p = photos.first(where: { picked.contains($0.file) }) else { return nil }; return drafts[p.file]?.place ?? p.shown.flatMap { Place($0.latitude, $0.longitude) } }
    func take(_ f: Found) { put(f.place); found = [] }

    /// While checking GPS the photos were chosen because theirs is doubtful, so there is nothing to ask.
    func assign() { if chosenWithGPS > 0, !(only == .check && chosen.allSatisfy(doubtful)) { ask = true } else { set(pin, chosen) } }
    /// Puts the pin at a suggested place and gives it to the selected photos, once the town is known. Not if the pin or the selection changes meanwhile.
    func assign(at p: Place) {
        put(p); let who = picked; guard !who.isEmpty else { return }
        Task { while naming { try? await Task.sleep(for: .milliseconds(50)) }; if pin == p, picked == who { assign() } }
    }
    func assign(all: Bool) { set(pin, all ? chosen : chosen.filter { $0.shown == nil }) }
    func clear() { set(nil, chosen.filter { drafts[$0.file] != nil }) }
    /// Forgets the locations set for these photos, from the review page. Command-Z brings them back.
    func discard(_ files: Set<String>) { set(nil, photos.filter { files.contains($0.file) && drafts[$0.file] != nil }) }
    private func set(_ p: Place?, _ who: [Photo]) { guard let store, !who.isEmpty else { return }; do { try store.set(p, folder, who, names: p != nil && wantsNames ? names : nil); let at = review.firstIndex { $0.id == opened?.id }; refresh(); if only != .all, opened == nil { picked = [] }; follow(at) } catch { message = "\(error)" } }
    /// Sidecars were written or undone. The scan that follows shows the rest.
    func written(_ f: String, _ files: [String]) { do { try store?.written(f, files); refresh() } catch { message = "\(error)" } }
    func restore(_ f: String, _ back: [String: Drafts.Draft]) { do { try store?.restore(f, back); refresh() } catch { message = "\(error)" } }
    func undo() {
        do {
            guard let u = try store?.undo() else { return }
            large = nil; refresh(); guard u.folder == folder, !u.files.isEmpty else { return }
            // What was just confirmed comes back on its page.
            if let c = confirmed, Set(u.files).isSubset(of: c.files) { var r = c; r.files.removeAll { byFile[$0].map { !pending($0) } ?? true }; opened = r } else { opened = nil }
            picked = Set(u.files)
        } catch { message = "\(error)" }
    }
}

/// The main action. The system's own style turns grey and unreadable when the window is not in front.
struct Prominent: ButtonStyle {
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.fontWeight(.medium).lineLimit(1).fixedSize().padding(.horizontal, 12).padding(.vertical, 5).foregroundStyle(on ? .black : Look.dim)
            .background(on ? Look.orange.opacity(c.isPressed ? 0.7 : 1) : Look.raised, in: RoundedRectangle(cornerRadius: 5))
    }
}

extension Place { var point: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) } }

struct MapCommands: View { @ObservedObject var map: MapModel
    var body: some View { Button("Undo Location") { if let t = textBeingTyped(), !t.string.isEmpty || t.undoManager?.canUndo == true { t.undoManager?.undo() } else { map.undo() } }.keyboardShortcut("z").disabled(!map.canUndo) } }

/// A button’s shortcut also fires while the user types; the key then belongs to the text.
@MainActor func textBeingTyped() -> NSTextView? {
    guard let e = NSApp.currentEvent, e.type == .keyDown else { return nil }
    return (e.window ?? NSApp.keyWindow)?.firstResponder as? NSTextView
}

struct MapScreen: View {
    @EnvironmentObject var map: MapModel
    var body: some View {
        HSplitView {
            Grid().frame(minWidth: 400, idealWidth: 460, maxWidth: .infinity)
            Finder().frame(minWidth: 440, idealWidth: 640, maxWidth: .infinity).layoutPriority(1)
        }
    }
}

private struct Grid: View {
    @EnvironmentObject var map: MapModel
    @AppStorage("thumbs") private var thumbs = 1.0          // the Size slider
    var body: some View {
        let shown = map.visible
        VStack(spacing: 0) {
            HStack {
                Button("Select All") { if let t = textBeingTyped(), !t.string.isEmpty { t.selectAll(nil) } else { map.pickAll() } }.keyboardShortcut("a"); if map.only == .all || map.only == .missing { Button("Select Missing") { map.pickMissing() }.keyboardShortcut("a", modifiers: [.command, .shift]).help("Selects the photos here that have no location") }
                Spacer(); Picker("Show", selection: $map.only) { Text("All Photos (\(map.photos.count))").tag(Only.all); Text("No Location (\(map.missingAll))").tag(Only.missing); Text("Check GPS (\(map.doubtfulAll))").tag(Only.check); Text("No Place Names (\(map.namelessAll))").tag(Only.names) }.labelsHidden().fixedSize().help("Check GPS shows photos whose camera position is probably old or wrong")
            }.lineLimit(1).padding(8)
            HStack {
                Button(map.picked.count > 1 ? "Group \(map.picked.count) Photos" : "Group") { map.group() }.keyboardShortcut("g").disabled(!map.canGroup).help("For photos you know were taken at the same place. Clicking one then selects them all.")
                Button("Ungroup") { map.ungroup() }.keyboardShortcut("g", modifiers: [.command, .shift]).disabled(!map.canUngroup).help("Takes the selected photos out of their group. Option-click selects one photo of a group.")
                Spacer()
            }.lineLimit(1).padding(.horizontal, 8).padding(.bottom, 8)
            if !map.outdated.isEmpty { Text("\(map.outdated.count) photos changed after you set their location, so it is not used").font(.callout).foregroundStyle(Look.warn).help(map.outdated.joined(separator: "\n")).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.bottom, 8) }
            ScrollViewReader { reader in ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130 * thumbs), spacing: 6)], spacing: 6) { ForEach(shown) { p in Cell(photo: p, picked: map.picked.contains(p.file), draft: map.drafts[p.file], asked: map.chats.has(map.folder, p.file), group: map.groupNumber[p.file], peeker: map.peeker) } }.padding(.horizontal, 8).padding(.bottom, 8)
            }.onChange(of: map.scrollTo) { _, f in guard let f else { return }; map.scrollTo = nil
                // After the grid has the photos that were only just selected.
                Task { try? await Task.sleep(for: .milliseconds(150)); reader.scrollTo(f, anchor: .top) } } }.overlay { if shown.isEmpty { Text(map.only == .check ? "No doubtful GPS here" : map.only == .names ? "All photos with GPS have names here" : map.only == .missing ? "All of these have a location" : "No photos here").foregroundStyle(Look.dim) } }
            if map.only != .names && !map.picked.isEmpty && map.chosenNeeding > 0 { Suggestions() }
            else if map.only == .all || map.only == .missing { Clues() }
            if map.only == .names {
                let n = map.chosenNameless
                VStack(alignment: .leading, spacing: 6) {
                    Text("Uses each photo\u{2019}s own GPS, which is not changed.").font(.callout).foregroundStyle(Look.dim).lineLimit(1).help("Sends each position, rounded to about 100 m, to Apple")
                    HStack {
                        if map.filling { ProgressView(value: Double(map.filled), total: Double(max(map.toFill, 1))); Text("\(map.filled) of \(map.toFill) places").monospacedDigit().fixedSize(); Button("Stop") { map.stopFilling() }.help("Keeps the names found so far") }
                        else {
                            Spacer(); Button("Use Names at Right") { map.useTyped() }.disabled(map.picked.isEmpty || !map.wantsNames || map.naming || map.names.clean.isEmpty || !map.ready).help("Gives the selected photos the names in the fields under the map")
                            Button(n > 0 ? "Look Up for \(n)" : "Look Up") { map.fill() }.disabled(n == 0 || !map.ready).help("Finds town, region and country for each selected photo")
                        }
                    }
                }.padding(10).background(Look.panel)
            }
            if map.only == .check {
                let n = map.chosenDoubtful
                HStack {
                    Text(n == 0 ? "Select photos, then compare them with the map" : "Ringed on the map: where the camera says").font(.callout).foregroundStyle(Look.dim).lineLimit(2); Spacer()
                    Button(n > 1 ? "Position Is Right for \(n)" : "Position Is Right") { map.right() }.fixedSize().disabled(n == 0 || !map.ready).help("Keeps the camera\u{2019}s position and takes the photos off this list. Nothing is written to a sidecar.")
                }.padding(10).background(Look.panel)
            }
        }.background(Look.back).onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxX } action: { map.peeker.edge = $0 }
    }
}

/// Places to choose from for the selected photos. Clicking a row only shows it; Confirm gives it to the photos.
private struct Suggestions: View {
    @EnvironmentObject var map: MapModel
    var body: some View {
        let all = map.suggestions(map.chosenWhole), n = map.picked.count
        VStack(alignment: .leading, spacing: 4) {
            Text(all.isEmpty ? "No suggestion yet for \(n == 1 ? "this photo" : "these \(n) photos")" : "Suggestions for \(n) photo\(n == 1 ? "" : "s")").font(.callout).foregroundStyle(Look.dim).padding(.horizontal, 6)
            if !all.isEmpty {
                ScrollView { VStack(spacing: 1) { ForEach(all) { s in
                    HStack(spacing: 8) {
                        Button { map.put(s.place); map.lookFor(s.place) } label: {
                            VStack(alignment: .leading, spacing: 0) { Text(s.name).lineLimit(1); Text(s.why).font(.caption).foregroundStyle(Look.dim).lineLimit(2).multilineTextAlignment(.leading) }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Shows it on the map\n\(s.why)\n\(s.place.coordinates)")
                        Button("Confirm") { map.assign(at: s.place) }.controlSize(.small).disabled(!map.ready).help("Gives this place to the selected photos. Command-Z takes it back.")
                    }.padding(.horizontal, 6).frame(height: 47).background(map.pin == s.place ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: 3))
                } } }.frame(height: min(CGFloat(all.count) * 48, 240))
            }
        }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Look.panel)
    }
}

/// Where the user was at the time of these photos. Clicking one puts the pin there and selects the photos.
private struct Clues: View {
    @EnvironmentObject var map: MapModel
    var body: some View {
        let all = map.cluesHere
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Where you were").font(.callout).foregroundStyle(Look.dim).padding(.horizontal, 6).help("From your receipts, calendar and the photos themselves. Click one to put the pin there and select its photos.")
                ScrollView { VStack(spacing: 1) { ForEach(all, id: \.clue) { c in row(c.clue, c.left) } } }.frame(height: min(CGFloat(all.count) * 40, 200))
            }.padding(8).background(Look.panel)
        }
    }
    private func row(_ c: Clue, _ left: Int) -> some View {
        Button { map.use(c); map.lookFor(c.place) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) { Text(c.place.name ?? ""); if c.rough { Text("approximate").font(.caption).foregroundStyle(Look.warn) } }.lineLimit(1)
                    Text(c.why).font(.caption).foregroundStyle(Look.dim).lineLimit(1)
                }
                Spacer(minLength: 4)
                if left == 0 { Image(systemName: "checkmark").foregroundStyle(Look.good) } else { Text("\(left)").monospacedDigit().foregroundStyle(Look.warn) }
            }.padding(.horizontal, 6).frame(height: 39).background(map.pin == c.place ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: 3)).contentShape(Rectangle())
        }.buttonStyle(.plain).help("\(c.why)\n\(left) photos from this time have no location").accessibilityElement(children: .combine)
    }
}

struct Cell: View {
    let photo: Photo, picked: Bool, draft: Drafts.Draft?, asked: Bool, group: Int?, peeker: Peeker
    @EnvironmentObject var map: MapModel
    @State private var image: CGImage?
    /// Free reverse image search: the photo is copied, without its metadata, for the user to paste into Google Lens.
    private func lens() {
        guard let d = Chat.small(map.folder + "/" + photo.file), let u = URL(string: "https://lens.google.com/") else { map.message = "This photo could not be read."; return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setData(d, forType: .init("public.jpeg"))
        if let i = NSImage(data: d), let t = i.tiffRepresentation { NSPasteboard.general.addTypes([.tiff], owner: nil); NSPasteboard.general.setData(t, forType: .tiff) }
        NSWorkspace.shared.open(u); map.message = "The photo is copied. Press Command-V on the Google Lens page to search with it."
    }
    private static let colors: [Color] = [.cyan, .pink, .yellow, .mint, .purple, .teal]
    var body: some View {
        VStack(spacing: 3) {
            Color.clear.aspectRatio(1.4, contentMode: .fit).overlay { if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() } }
                .overlay(alignment: .topLeading) { if let group { Text("Group \(group)").font(.caption2.weight(.semibold)).foregroundStyle(.black).padding(.horizontal, 5).padding(.vertical, 1).background(Self.colors[(group - 1) % Self.colors.count], in: Capsule()).padding(3) } }
                .overlay(alignment: .topTrailing) { if asked { Image(systemName: "bubble.left.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.black, Look.text).font(.system(size: 17)).padding(3).help("This photo has a chat") } }
                .overlay(alignment: .bottomLeading) { if photo.isVideo { Label(photo.seconds.map(Movie.length) ?? "Video", systemImage: "play.fill").font(.caption2.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.65), in: Capsule()).padding(3) } }
                .overlay(alignment: .bottomTrailing) {
                    if draft != nil || photo.shown != nil { Image(systemName: draft?.namesOnly == true ? "tag.circle.fill" : "mappin.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.black, draft != nil ? Look.orange : map.doubt(photo) != nil ? Look.warn : Look.good).font(.system(size: 17)).padding(3) }
                }
            Text((photo.file as NSString).lastPathComponent).font(.caption).lineLimit(1).truncationMode(.head).foregroundStyle(picked ? Look.text : Look.dim)
            if draft == nil, photo.shown == nil || map.doubt(photo) != nil, let s = map.suggestions([photo.file]).first { Text("\u{2248} \(s.name)").font(.caption).lineLimit(1).foregroundStyle(s.strong ? Look.good : Look.dim).help("Suggested, not set: \(s.why)") }
            if map.only == .check { Text(draft == nil ? map.doubt(photo) ?? " " : " ").font(.caption).foregroundStyle(Look.warn).lineLimit(1) }
        }
        .padding(5).background(picked ? Look.raised : Look.panel, in: RoundedRectangle(cornerRadius: 4)).overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(picked ? Look.orange : .clear, lineWidth: 2) }
        .contentShape(Rectangle()).onTapGesture { map.tap(photo.file, NSEvent.modifierFlags) }
        .contextMenu {
            Button("Search with Google Lens\u{2026}") { lens() }
            if group != nil { Button("Remove from Group") { map.ungroup([photo.file]) }; Divider() }
            if let q = draft?.place ?? photo.shown.flatMap({ Place($0.latitude, $0.longitude) }) { Button("Put Pin at This Photo's Location") { map.put(q) }; Button("Copy Coordinates") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(q.coordinates, forType: .string) }
                if map.checked.contains(photo.file) { Button("Check GPS Again") { map.check(false, [photo]) } } }
            else { Text("No location") }
        }
        .peeks(photo, map.folder, peeker)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(photo.file), \(draft != nil ? (draft!.namesOnly ? "names set" : "location set") : map.doubt(photo) ?? (photo.shown != nil ? "has GPS" : "no location"))").accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton).accessibilityAction { map.click(photo.file, []) }
        .task(id: photo.file + photo.stamp) { guard photo.state != .unreadable else { return }; let i = await Thumbs.shared.load(map.folder + "/" + photo.file, map.folder + photo.file + photo.stamp); if !Task.isCancelled { image = i } }
    }
}

private struct Finder: View {
    @EnvironmentObject var map: MapModel
    /// How far the selected photos would move.
    private func moves(_ p: Place) -> String? {
        let d = map.present.map { $0.distance(p) }; guard let a = d.min(), let b = d.max(), b >= 5 else { return nil }
        return away(a) == away(b) ? "Moves \(away(b))" : "Moves \(away(a)) to \(away(b))"
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search a place, or paste coordinates or a Google Maps link", text: $map.query).textFieldStyle(.roundedBorder).onSubmit { map.go() }
                if map.searching { ProgressView().controlSize(.small) }
                Menu("Recent") { ForEach(map.recent, id: \.self) { p in Button(p.name.map { "\($0)  (\(p.coordinates))" } ?? p.coordinates) { map.put(p) } } }.fixedSize().disabled(map.recent.isEmpty)
            }.padding(8)
            if !map.found.isEmpty {
                VStack(alignment: .leading, spacing: 0) { ForEach(map.found) { f in
                    Button { map.take(f) } label: { HStack { Text(f.place.name ?? f.place.coordinates); Text(f.detail).foregroundStyle(Look.dim); Spacer() }.lineLimit(1).padding(.horizontal, 10).padding(.vertical, 5).contentShape(Rectangle()) }.buttonStyle(.plain)
                } }.padding(.bottom, 6)
            }
            MapReader { proxy in
                Map(position: $map.camera) {
                    ForEach(map.dots) { d in
                        Annotation("", coordinate: d.place.point) { Circle().fill(d.draft ? Look.orange : d.doubt ? Look.warn : Look.good).stroke(.black.opacity(0.6), lineWidth: 1).frame(width: 11, height: 11).help("\(d.count) photos\(d.place.name.map { ", " + $0 } ?? "")").onTapGesture { map.put(d.place, move: false) } }
                    }
                    // From where the selected photos are now to the pin.
                    ForEach(map.present.prefix(60), id: \.self) { q in
                        if let p = map.pin, p.coordinates != q.coordinates { MapPolyline(coordinates: [q.point, p.point]).stroke(Look.orange, style: StrokeStyle(lineWidth: 2.5, dash: [6, 4])) }
                        Annotation("", coordinate: q.point) { Circle().strokeBorder(.white, lineWidth: 2.5).frame(width: 19, height: 19).shadow(radius: 2).allowsHitTesting(false).accessibilityHidden(true) }
                    }
                    if let p = map.pin { Marker(p.name ?? "", systemImage: "mappin", coordinate: p.point).tint(.red) }
                }
                .mapControls { MapCompass(); MapScaleView(); MapZoomStepper() }
                .onMapCameraChange { map.region = $0.region }
                .onTapGesture { at in
                    guard let c = proxy.convert(at, from: .local), let p = Place(c.latitude, c.longitude) else { return }
                    map.put(p, move: false)
                    // As far as a symbol on the map reaches from where it was clicked.
                    let edge = proxy.convert(CGPoint(x: at.x + 24, y: at.y), from: .local).flatMap { Place($0.latitude, $0.longitude) }
                    map.lookAt(p, within: max(10, min(edge.map { $0.distance(p) } ?? 30, 200)))
                }
                .overlay(alignment: .topLeading) { if let l = map.listing { ListingCard(listing: l).padding(10) } }
            }
            About()
            Names()
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    if let p = map.pin { Text(p.name ?? "Pin").truncationMode(.tail); Text(p.coordinates).font(.callout).monospacedDigit().foregroundStyle(Look.dim).textSelection(.enabled); if let m = moves(p) { Text(m).font(.callout).foregroundStyle(Look.dim) } }
                    else { Text("Click the map to place a pin").foregroundStyle(Look.dim) }
                }.lineLimit(1)
                Spacer(minLength: 0)
                Button("Remove") { map.clear() }.disabled(!map.picked.contains { map.drafts[$0] != nil }).help("Removes the location set in GeoTag from the selected photos")
                Button(map.picked.isEmpty ? "Select Photos First" : "Set Location for \(map.picked.count) Photo\(map.picked.count == 1 ? "" : "s")") { map.assign() }
                    .buttonStyle(Prominent()).keyboardShortcut(.return, modifiers: .command).disabled(map.picked.isEmpty || map.pin == nil || !map.ready || map.naming).layoutPriority(1)
            }.padding(10)
        }.background(Look.panel)
    }
}

/// The place names that are written with the position.
private struct Names: View {
    @EnvironmentObject var map: MapModel
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Toggle("Write place names", isOn: $map.wantsNames).toggleStyle(.checkbox).help("Sends the pin\u{2019}s position to Apple to find the town and country. Capture One shows these names and can search them.")
                if map.naming { ProgressView().controlSize(.small) }; if map.wantsNames, let n = map.noNames { Text(n).font(.callout).foregroundStyle(Look.warn) }
                Spacer()
            }
            if map.wantsNames {
                HStack(spacing: 6) { field("Place", \.sub).frame(minWidth: 150); field("Town", \.city); field("Region", \.state); field("Country", \.country); field("Code", \.code).frame(width: 48) }.disabled(map.pin == nil)
            }
        }.padding(.horizontal, 10).padding(.top, 8)
    }
    private func field(_ t: String, _ k: WritableKeyPath<PlaceText, String>) -> some View {
        TextField(t, text: Binding(get: { map.names[keyPath: k] }, set: { map.names[keyPath: k] = $0 })).textFieldStyle(.roundedBorder).help(map.names[keyPath: k].isEmpty ? "\(t): empty, not written" : "\(t): \(map.names[keyPath: k])").accessibilityLabel(t)
    }
}

func away(_ m: Double) -> String { m < 1000 ? "\(Int((m / 10).rounded()) * 10) m" : String(format: "%.1f km", m / 1000) }

/// What is at the pin: the sight or the destination, and what else is near.
/// What is known about the place that was clicked, over the map.
private struct ListingCard: View {
    @EnvironmentObject var map: MapModel
    let listing: MapModel.Listing
    private func open(_ base: String, _ q: String) {
        var c = URLComponents(string: base)!; c.queryItems = base.contains("maps") ? [.init(name: "api", value: "1"), .init(name: "query", value: q)] : [.init(name: "q", value: q)]
        if let u = c.url { NSWorkspace.shared.open(u) }
    }
    var body: some View {
        let i = listing.item, name = i?.name ?? listing.place.name ?? listing.place.coordinates
        let kind = i?.pointOfInterestCategory.map { $0.rawValue.replacingOccurrences(of: "MKPOICategory", with: "").replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression) }
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.headline).textSelection(.enabled).lineLimit(2); Spacer(minLength: 8)
                Button { map.listing = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(Look.dim).accessibilityLabel("Close").help("Close")
            }
            if let kind { Text(kind).font(.caption).foregroundStyle(Look.dim) }
            if let a = i?.placemark.title, !a.isEmpty { Text(a).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            if let t = i?.phoneNumber { Text(t).font(.callout).textSelection(.enabled) }
            if let u = i?.url { Link(u.host ?? u.absoluteString, destination: u).font(.callout).lineLimit(1) }
            if i == nil { Text("Apple Maps has no listing under this name.").font(.callout).foregroundStyle(Look.dim) }
            HStack {
                Button("Use This Place") { map.put(listing.place, move: false) }.help("Moves the pin to this place and takes its name. Nothing is set yet.")
                if let i { Button("Photos and Hours\u{2026}") { map.detail = i }.help("Apple Maps\u{2019} own card") }
            }.controlSize(.small)
            HStack {
                Button("Google Maps") { open("https://www.google.com/maps/search/", "\(name) \(listing.place.coordinates)") }.help("Opens your browser and sends Google this name and position")
                Button("Web Search") { open("https://www.google.com/search", "\(name) \(map.names.city)") }.help("Opens your browser and sends Google this name")
            }.controlSize(.small)
        }
        .padding(10).frame(width: 290, alignment: .leading).background(Look.panel, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Look.raised)).shadow(radius: 10, y: 3)
    }
}

private struct About: View {
    @EnvironmentObject var map: MapModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("About this place", isOn: $map.wantsInfo).toggleStyle(.checkbox).help("Sends the pin's position, rounded to about 100 m, to Wikipedia and Wikivoyage. Photos are never sent.")
                Spacer()
                if map.looking { ProgressView().controlSize(.small) }
                if let p = map.photoPlace, p.coordinates != map.pin?.coordinates { Button("Show Selected Photo's Place") { map.put(p) }.controlSize(.small) }
            }
            // Always the same height, so that the map does not move when the text arrives.
            if map.wantsInfo { VStack(alignment: .leading, spacing: 0) {
                if let i = map.info { if i.destination == nil && i.sights.isEmpty && !map.own { quiet("Nothing in Wikipedia near this pin.") } else { found(i) } }
                else if map.own { found(PlaceInfo(destination: nil, sights: [])) }
                else if let n = map.noInfo { HStack { quiet(n); Button("Try Again") { map.look() }.controlSize(.small) } }
                else if map.pin == nil { quiet("Place a pin to read about the place and the sights near it.") }
                else { quiet("Looking\u{2026}") }
            }.frame(maxWidth: .infinity, minHeight: 134, maxHeight: 134, alignment: .topLeading); Album() }
        }.padding(.horizontal, 10).padding(.top, 8)
    }
    private func quiet(_ s: String) -> some View { Text(s).font(.callout).foregroundStyle(Look.dim) }
    private func found(_ i: PlaceInfo) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if map.own, let p = map.pin { pinned(p) }
            else if let s = map.sight { card(s.title, s.about, s.listed ? "Tourist sight" : nil, s.text, s.page, "Wikipedia") }
            else if let d = i.destination { card(d.title, nil, "Travel destination", d.text, d.page, "Travel guide") }
            else { VStack(alignment: .leading) { quiet("No travel guide article here."); Spacer() }.frame(maxWidth: .infinity, alignment: .leading) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let n = map.pin?.name, !i.sights.contains(where: { $0.title == n }) { line(n, "Pinned", "mappin.circle.fill", map.own) { map.tell(nil, own: true) } }
                    if let d = i.destination { line(d.title, "Travel guide", "suitcase.fill", !map.own && map.sight == nil) { map.tell(nil) } }
                    ForEach(i.sights) { s in line(s.title, away(s.metres), s.listed ? "star.fill" : "mappin", map.sight == s) { map.tell(s) } }
                }
            }.frame(width: 165)
        }
    }
    private func line(_ t: String, _ side: String, _ icon: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 6) { Image(systemName: icon).font(.caption).foregroundStyle(icon == "mappin" ? Look.dim : Look.orange).frame(width: 14); Text(t).lineLimit(1); Spacer(minLength: 4); Text(side).font(.caption).foregroundStyle(Look.dim).lineLimit(1).fixedSize() }
                .padding(.horizontal, 6).padding(.vertical, 3).background(on ? Look.raised : .clear, in: RoundedRectangle(cornerRadius: 3)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(t).accessibilityElement(children: .combine)
    }
    /// The pinned place, also when nothing is written about it.
    private func pinned(_ p: Place) -> some View {
        let k = map.known, at = [map.names.city, map.names.country].filter { !$0.isEmpty }.joined(separator: ", ")
        return card(p.name ?? "", k?.about ?? (at.isEmpty ? nil : "In \(at)"), "Pinned place", map.looking && k == nil ? "Looking\u{2026}" : k?.text.isEmpty == false ? k!.text : map.noInfo ?? "No article about this place in Wikipedia.", k?.page, k?.language.map { "Wikipedia, in \($0)" } ?? "Wikipedia")
    }
    private func card(_ title: String, _ about: String?, _ badge: String?, _ text: String, _ page: URL?, _ source: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack { Text(title).font(.headline).lineLimit(1).help(title)
                if let badge { Text(badge).font(.caption).fontWeight(.medium).foregroundStyle(.black).padding(.horizontal, 6).padding(.vertical, 1).background(Look.orange, in: Capsule()).fixedSize() } }
                if let about { Text(about).font(.callout).foregroundStyle(Look.dim).lineLimit(1).help(about) }
                ScrollView { Text(text).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                HStack {
                    if let page { Link(source, destination: page).font(.callout).fixedSize() }
                    if let s = map.sight, s.place != map.pin { Button("Pin Here") { map.put(s.place) }.controlSize(.small).fixedSize().help("Moves the pin to \(s.title)") }
                    Spacer(minLength: 0); if page != nil { Text("CC BY-SA").font(.caption2).fixedSize().foregroundStyle(Look.dim).help("Text from Wikipedia and Wikivoyage, under the Creative Commons Attribution-ShareAlike licence") }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Street view and photos of the place, to compare with one's own. A click enlarges one.
private struct Album: View {
    @EnvironmentObject var map: MapModel
    @State private var big: PlacePhoto?
    @State private var walking = false
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                if let s = map.street {
                    Button { walking = true } label: { Image(nsImage: s.image).resizable().scaledToFill().frame(width: 129, height: 86).overlay(alignment: .bottomLeading) { tag("Street view") }.clipShape(RoundedRectangle(cornerRadius: 4)) }
                        .buttonStyle(.plain).help("Apple\u{2019}s street view at the pin. Click to look around.").accessibilityLabel("Street view at the pin")
                        .popover(isPresented: $walking) { LookAroundPreview(initialScene: s.scene).frame(width: 760, height: 500) }
                }
                ForEach(map.pictures) { p in
                    tile(p)
                }
                if map.picturing { ProgressView().controlSize(.small).frame(width: 40) }
                else if map.noPictures { Text("Wikimedia is not answering now. Wait a minute.").font(.callout).foregroundStyle(Look.dim); Button("Try Again") { map.retryPictures() }.controlSize(.small) }
                else if map.pictures.isEmpty, map.pin != nil { Text(map.street == nil ? "No photos found for this place." : "No other photos found.").font(.callout).foregroundStyle(Look.dim) }
            }
        }.frame(height: 88)
    }
    private func tile(_ p: PlacePhoto) -> some View {
        let on = Binding<Bool>(get: { big == p }, set: { if !$0, big == p { big = nil } })
        return Button { big = p } label: { AsyncImage(url: p.image) { $0.resizable().scaledToFill() } placeholder: { Look.back }.frame(width: 129, height: 86).clipShape(RoundedRectangle(cornerRadius: 4)) }
            .buttonStyle(.plain).help("\(p.title)\n\(p.credit)").accessibilityLabel("Photo: \(p.title)").popover(isPresented: on) { large(p) }
    }
    private func tag(_ s: String) -> some View { Text(s).font(.caption2).padding(.horizontal, 5).padding(.vertical, 1).background(.black.opacity(0.65), in: Capsule()).foregroundStyle(.white).padding(4) }
    private func large(_ p: PlacePhoto) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AsyncImage(url: p.large) { x in
                if let i = x.image { i.resizable().scaledToFit() } else if x.error != nil { AsyncImage(url: p.image) { $0.resizable().scaledToFit() } placeholder: { Look.back } } else { ZStack { Look.back; ProgressView() } }
            }.frame(width: 760, height: 520)
            Text(p.title).fontWeight(.medium).lineLimit(1)
            HStack { Text(p.credit).font(.caption).foregroundStyle(Look.dim).lineLimit(1); Spacer(); if let u = p.page { Link("Wikimedia Commons", destination: u).font(.caption) } }
        }.padding(10).frame(width: 780)
    }
}
