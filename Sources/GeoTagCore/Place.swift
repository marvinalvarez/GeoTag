import Foundation

/// A position the user chose, with a name if it has one.
public struct Place: Codable, Hashable, Sendable {
    public var latitude: Double, longitude: Double, altitude: Double?, name: String?
    public init?(_ lat: Double, _ lon: Double, altitude: Double? = nil, name: String? = nil) {
        guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        latitude = lat; longitude = lon; self.altitude = altitude; self.name = name
    }
    /// Metres to another place.
    public func distance(_ o: Place) -> Double { fix.distance(o.fix) }
    var fix: Fix { Fix(latitude: latitude, longitude: longitude, altitude: altitude, time: nil) }
    public var coordinates: String { String(format: "%.6f, %.6f", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude) }

    /// Coordinates as people paste them: "46.05, 14.50", "46°03'14.5\"N 14°30'18\"E", or a full Google Maps or Apple Maps link.
    /// Nil if it is anything else, or if it could be read in more than one way.
    public static func parse(_ text: String) -> Place? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines), n = "(-?\\d{1,3}(?:\\.\\d+)?)"
        if s.lowercased().hasPrefix("http") {
            let u = s.removingPercentEncoding ?? s
            // The pin (!3d !4d) comes before the middle of the view (@), which is often somewhere else.
            for p in ["!3d\(n)!4d\(n)", "[?&](?:q|ll|query|destination|coordinate|center)=(?:loc:)?\(n),[ +]?\(n)(?![\\d.])", "/(?:place|search)/\(n),[ +]*\(n)(?![\\d.])", "@\(n),\(n)"] {
                if let m = match(u, p, last: p.hasPrefix("!")), let a = Double(m[0]), let b = Double(m[1]) { return Place(a, b) }
            }
            return nil
        }
        if let m = match(s, "^\\(?\(n)\\s*[,;\\s]\\s*\(n)\\)?$"), let a = Double(m[0]), let b = Double(m[1]) { return Place(a, b) }
        let part = { (l: String) in "(\\d{1,3}(?:\\.\\d+)?)\\s*°?\\s*(?:(\\d{1,2}(?:\\.\\d+)?)\\s*['′’]\\s*)?(?:(\\d{1,2}(?:\\.\\d+)?)\\s*(?:\"|″|”|'')\\s*)?([\(l)])" }
        guard let m = match(s.uppercased(), "^" + part("NS") + "\\s*[,;]?\\s*" + part("EW") + "$") else { return nil }
        func value(_ i: Int) -> Double? {
            guard let d = Double(m[i]), let mi = m[i + 1].isEmpty ? 0 : Double(m[i + 1]), let se = m[i + 2].isEmpty ? 0 : Double(m[i + 2]), mi < 60, se < 60 else { return nil }
            return (d + mi / 60 + se / 3600) * ("SW".contains(m[i + 3]) ? -1 : 1)
        }
        return value(0).flatMap { a in value(4).flatMap { Place(a, $0) } }
    }
    private static func match(_ s: String, _ p: String, last: Bool = false) -> [String]? {
        let all = try! NSRegularExpression(pattern: p).matches(in: s, range: NSRange(s.startIndex..., in: s))
        guard let m = last ? all.last : all.first else { return nil }
        return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }
}

/// The names that go into a sidecar with a position. The five IPTC fields Capture One shows; empty ones are not written.
public struct PlaceText: Codable, Hashable, Sendable {
    public var sub = "", city = "", state = "", country = "", code = ""
    public init(sub: String = "", city: String = "", state: String = "", country: String = "", code: String = "") { self.sub = sub; self.city = city; self.state = state; self.country = country; self.code = code }
    /// One line each, without characters that XML cannot hold.
    public var clean: PlaceText {
        func c(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) || $0.value & 0xFFFE == 0xFFFE ? " " : $0 })).split(separator: " ").joined(separator: " ") }
        return PlaceText(sub: c(sub), city: c(city), state: c(state), country: c(country), code: c(code).uppercased())
    }
    public var isEmpty: Bool { self == PlaceText() }
    /// "Bled Castle, Bled, Slovenia"
    public var line: String { [sub, city, state, country.isEmpty ? code : country].filter { !$0.isEmpty }.joined(separator: ", ") }
    var fields: [(key: Key, value: String)] { [(Key(XMP.iptc, "Location"), sub), (Key(XMP.photoshop, "City"), city), (Key(XMP.photoshop, "State"), state), (Key(XMP.photoshop, "Country"), country), (Key(XMP.iptc, "CountryCode"), code)] }
}

/// The order photos are shown in: by the real moment they were taken.
public enum Timeline {
    /// The time zone most of the photos have, in seconds.
    static func usual(_ photos: [Photo]) -> Double {
        let zones = Dictionary(grouping: photos.compactMap { $0.utcOnly ? nil : $0.zone.flatMap(Clock.offset) }) { $0 }.mapValues(\.count)
        return Double(zones.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 0)
    }
    /// A photo's time on a clock in that zone.
    static func local(_ p: Photo, _ usual: Double) -> Date? { p.utc?.addingTimeInterval(usual) ?? p.taken.flatMap(Clock.date) }

    /// When each photo was taken, on a clock in the folder's usual time zone.
    public static func times(_ photos: [Photo]) -> [String: Date] {
        let u = usual(photos); return Dictionary(photos.compactMap { p in local(p, u).map { (p.file, $0) } }) { a, _ in a }
    }
    /// Sorts by the real moment, so photos taken before the camera's clock was moved to a new time zone are in the right place.
    /// A photo without a time zone is taken to have the usual one of the folder, for sorting only. Photos without a time come last.
    public static func sorted(_ photos: [Photo]) -> [Photo] {
        let usual = usual(photos)
        let timed = photos.compactMap { p in local(p, usual).map { (p, $0) } }.sorted { ($0.1, $0.0.file) < ($1.1, $1.0.file) }
        return timed.map(\.0) + photos.filter { local($0, usual) == nil }
    }
    /// The same order, but the photos of a group follow its first one.
    public static func together(_ photos: [Photo], _ groups: [[String]]) -> [Photo] {
        let of = Dictionary(groups.enumerated().flatMap { n, g in g.map { ($0, n) } }) { a, _ in a }
        let members = Dictionary(grouping: photos.filter { of[$0.file] != nil }) { of[$0.file]! }
        var done: Set<Int> = []
        return photos.flatMap { p -> [Photo] in guard let n = of[p.file] else { return [p] }; return done.insert(n).inserted ? members[n]! : [] }
    }
}

/// Locations the user has set but that are not in any sidecar yet. Kept in GeoTag's own folder, never beside the photos.
public final class Drafts {
    public struct Draft: Codable, Equatable, Sendable { public var place: Place, stamp: String, set: Date; public var text: PlaceText? = nil
        /// Names only: the place is the photo's own position.
        public var own: Bool? = nil
        public var namesOnly: Bool { own == true }
    }
    private struct File: Codable { var version = 1, drafts: [String: [String: Draft]] = [:], recent: [Place] = []
        /// Photos whose camera position the user found right: folder, photo, stamp. Missing in files from before 0.6.
        var checked: [String: [String: String]]?
        /// Photos the user knows were taken at one place: folder, then groups of photo names. Missing in files from before 0.16.
        var groups: [String: [[String]]]? }
    private let url: URL, lock: Int32
    private var file = File(), undos: [(folder: String, before: [String: Draft?], recent: [Place], checked: [String: [String: String]]?, groups: [String: [[String]]]?)] = []

    public static var standard: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/GeoTag/Drafts.json") }
    public init(_ url: URL = standard) throws {
        self.url = url; try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // One GeoTag at a time, or the second would overwrite the first one's drafts. The system frees this if the app dies.
        lock = open(url.path + ".lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw Problem("GeoTag is already open. Use that window, or quit it first.") }
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)); guard file.version == 1 else { throw Problem("") } }
        catch { throw Problem("The saved locations cannot be read. Nothing was changed. File: \(url.path)") }
    }
    deinit { if lock >= 0 { close(lock) } }        // also runs when init throws

    public var recent: [Place] { file.recent }
    public var canUndo: Bool { !undos.isEmpty }
    /// Drafts for photos that are still the same file.
    public func drafts(_ folder: String, _ photos: [Photo]) -> [String: Draft] {
        let d = file.drafts[folder] ?? [:]; return Dictionary(uniqueKeysWithValues: photos.compactMap { p in d[p.file].flatMap { $0.stamp == p.stamp ? (p.file, $0) : nil } })
    }
    /// Photos that were replaced or edited after their location was set. Their draft is not used.
    public func outdated(_ folder: String, _ photos: [Photo]) -> [String] {
        let d = file.drafts[folder] ?? [:]; return photos.filter { p in d[p.file].map { $0.stamp != p.stamp } ?? false }.map(\.file)
    }
    /// Sets one place for these photos, or removes their drafts if it is nil. Either everything is saved or nothing changes.
    public func set(_ place: Place?, _ folder: String, _ photos: [Photo], names text: PlaceText? = nil) throws {
        let photos = photos.filter { !$0.stamp.isEmpty }, text = text?.clean.isEmpty == false ? text?.clean : nil; guard !photos.isEmpty else { return }
        let old = file, before = Dictionary(uniqueKeysWithValues: photos.map { ($0.file, old.drafts[folder]?[$0.file]) })
        for p in photos { file.drafts[folder, default: [:]][p.file] = place.map { Draft(place: $0, stamp: p.stamp, set: Date(), text: text) } }
        if let place { file.recent = Array(([place] + file.recent.filter { $0 != place }).prefix(30)) }
        do { try save() } catch { file = old; throw error }
        undos.append((folder, before, old.recent, old.checked, old.groups))
    }
    /// Sets names for photos that keep their own position. All in one step, for undo.
    public func name(_ items: [(photo: Photo, text: PlaceText)], _ folder: String) throws {
        let items = items.compactMap { i in i.photo.shown.flatMap { Place($0.latitude, $0.longitude, altitude: $0.altitude) }.map { (i.photo, $0, i.text.clean) } }.filter { !$0.0.stamp.isEmpty && !$0.2.isEmpty }; guard !items.isEmpty else { return }
        let old = file, before = Dictionary(uniqueKeysWithValues: items.map { ($0.0.file, old.drafts[folder]?[$0.0.file]) })
        for (p, place, t) in items { file.drafts[folder, default: [:]][p.file] = Draft(place: place, stamp: p.stamp, set: Date(), text: t, own: true) }
        do { try save() } catch { file = old; throw error }
        undos.append((folder, before, old.recent, old.checked, old.groups))
    }
    /// The photos' own positions, confirmed by the user, to go into their sidecars with these names. All in one step, for undo.
    /// Photos that share a sidecar get the same one, the RAW's.
    public func keep(_ items: [(photo: Photo, text: PlaceText?)], _ folder: String) throws {
        let items = items.filter { !$0.photo.stamp.isEmpty }; var new: [String: Draft] = [:]
        for group in Dictionary(grouping: items, by: { $0.photo.pair }).values {
            let sorted = group.sorted { $0.photo.file < $1.photo.file }, lead = sorted.first { ["nef", "dng"].contains(($0.photo.file as NSString).pathExtension.lowercased()) } ?? sorted[0]
            // The sidecar's own position first, so that one already there is not rewritten.
            guard let f = lead.photo.sidecar.fix ?? lead.photo.camera.fix, let place = Place(f.latitude, f.longitude, altitude: f.altitude) else { continue }
            for i in group { new[i.photo.file] = Draft(place: place, stamp: i.photo.stamp, set: Date(), text: lead.text?.clean.isEmpty == false ? lead.text?.clean : nil) }
        }
        guard !new.isEmpty else { return }
        let old = file, before = Dictionary(uniqueKeysWithValues: new.keys.map { ($0, old.drafts[folder]?[$0]) })
        for (f, d) in new { file.drafts[folder, default: [:]][f] = d }
        do { try save() } catch { file = old; throw error }
        undos.append((folder, before, old.recent, old.checked, old.groups))
    }
    /// Notes that the camera's position is right for these photos, or takes that back. Nothing of this goes into a sidecar.
    public func check(_ on: Bool, _ folder: String, _ photos: [Photo]) throws {
        let photos = photos.filter { !$0.stamp.isEmpty }; guard !photos.isEmpty else { return }
        let old = file; var c = file.checked ?? [:]; for p in photos { c[folder, default: [:]][p.file] = on ? p.stamp : nil }; file.checked = c.filter { !$0.value.isEmpty }
        do { try save() } catch { file = old; throw error }
        undos.append((folder, Dictionary(uniqueKeysWithValues: photos.map { ($0.file, old.drafts[folder]?[$0.file]) }), old.recent, old.checked, old.groups))
    }
    /// Photos found right that are still the same file.
    public func checked(_ folder: String, _ photos: [Photo]) -> Set<String> { let c = file.checked?[folder] ?? [:]; return Set(photos.filter { c[$0.file] == $0.stamp }.map(\.file)) }
    public func groups(_ folder: String) -> [[String]] { file.groups?[folder] ?? [] }
    /// Makes one group of these photos, or takes them out of their groups. A group has two photos or more. Nothing of this goes into a sidecar.
    public func group(_ on: Bool, _ folder: String, _ files: [String]) throws {
        let s = Set(files), before = groups(folder)
        var g = before.map { $0.filter { !s.contains($0) } }.filter { $0.count > 1 }; if on, s.count > 1 { g.append(s.sorted()) }
        guard g != before else { return }
        let old = file; var all = file.groups ?? [:]; all[folder] = g.isEmpty ? nil : g; file.groups = all
        do { try save() } catch { file = old; throw error }
        undos.append((folder, [:], old.recent, old.checked, old.groups))
    }
    /// Takes back the last change. Returns its folder and photos.
    @discardableResult public func undo() throws -> (folder: String, files: [String])? {
        guard let u = undos.last else { return nil }; let old = file
        for (f, d) in u.before { file.drafts[u.folder, default: [:]][f] = d }
        file.recent = u.recent; file.checked = u.checked; file.groups = u.groups
        do { try save() } catch { file = old; throw error }
        undos.removeLast(); return (u.folder, u.before.keys.sorted())
    }
    /// These are in sidecars now. Undoing older changes would bring them back as if they were not, so that history ends here.
    public func written(_ folder: String, _ files: [String]) throws {
        let old = file
        // What was written is settled: a sidecar that repeats the camera's position must not be asked about again.
        for f in files { if let d = file.drafts[folder]?[f] { var c = file.checked ?? [:]; c[folder, default: [:]][f] = d.stamp; file.checked = c }; file.drafts[folder]?[f] = nil }
        do { try save() } catch { file = old; throw error }; undos = [] }
    /// Puts locations back after their sidecars were undone, except where the user has set another one since.
    public func restore(_ folder: String, _ back: [String: Draft]) throws { let old = file; file.drafts[folder, default: [:]].merge(back) { now, _ in now }; do { try save() } catch { file = old; throw error }; undos = [] }
    private func save() throws {
        file.drafts = file.drafts.filter { !$0.value.isEmpty }
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; do { try e.encode(file).write(to: url, options: .atomic) } catch { throw Problem("Not saved: \(error.localizedDescription)") }
    }
}
