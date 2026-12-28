import Foundation

public enum GPSState: String, Codable, CaseIterable, Sendable {
    case missing, camera, sidecar, same, conflict, invalid, unreadable
    public var title: String { switch self {
        case .missing: "No GPS"; case .camera: "Camera GPS"; case .sidecar: "Sidecar GPS"; case .same: "Both agree"
        case .conflict: "Camera and sidecar differ"; case .invalid: "Broken GPS"; case .unreadable: "Not readable" } }
}

public struct Photo: Identifiable, Sendable {
    public var id: String { file }
    /// Path inside the scanned folder.
    public let file: String
    public var state = GPSState.missing, camera = Reading.none, sidecar = Reading.none
    public var taken: String?, zone: String?, utc: Date?
    /// The sidecar that belongs to this photo, and how many photos use it.
    public var xmp: String?, sharing = 1
    public var notes: [String] = []
    /// A video: how long it is, and whether its time is only known in UTC.
    public var seconds: Double?, utcOnly = false
    /// A video with the same name as a photo, such as a Live Photo, has a sidecar of its own: "IMG_1.MOV.xmp".
    public var ownSidecar = false
    public var isVideo: Bool { Movie.isVideo(file) }
    /// Photos with the same value share one sidecar.
    public var pair: String { ownSidecar ? file.lowercased() : Scanner.stem(file) }
    /// The place names in the sidecar, if there are any.
    public var names: PlaceText?
    /// Size and time of the file, to notice when another photo takes its name.
    public var stamp = ""

    /// What Capture One 16.9 shows: the sidecar's position first. It keeps the camera's altitude if the sidecar has none.
    public var shown: Fix? {
        guard var f = sidecar.fix else { return camera.fix }
        if f.altitude == nil { f.altitude = camera.fix?.altitude }
        return f
    }
    /// It has a position, but its sidecar does not yet say where it was taken: no GPS there, or, if names are wanted, no place names.
    public func unwritten(names wanted: Bool) -> Bool { shown != nil && state != .invalid && (sidecar.fix == nil || wanted && names == nil) }
    /// Metres between the camera's and the sidecar's position.
    public var apart: Double? { camera.fix.flatMap { c in sidecar.fix.map { c.distance($0) } } }
    /// Why the camera's position is probably not where the photo was taken. Nil if it looks right, or if a sidecar already says otherwise.
    /// Capture One copies the camera's position into sidecars, so one that says the same settles nothing.
    public var doubt: String? {
        guard sidecar == .none || apart.map({ $0 <= Scanner.same }) == true, let f = camera.fix else { return nil }
        if f.latitude == 0, f.longitude == 0 { return "position is 0, 0" }
        if let a = fixAge, abs(a) > Scanner.old { return a > 0 ? "GPS \(Scanner.span(a)) old" : "GPS \(Scanner.span(-a)) too new" }
        return f.void ? "GPS not reliable" : nil
    }
    /// Seconds from the camera's GPS fix to the photo. Large values mean an old position, or a camera clock that is wrong.
    public var fixAge: Double? { utc.flatMap { u in camera.fix?.time.map { u.timeIntervalSince($0) } } }
}

public struct Scan: Sendable {
    public let folder: String, started: Date
    public var ended = Date(), photos: [Photo] = [], cancelled = false
    /// Files that are not photos or sidecars, and links, which are not followed.
    public var others = 0, links = 0
    /// Sidecars without a photo, and folders or files that could not be listed.
    public var orphans: [String] = [], unlisted: [String] = []
    public var complete: Bool { !cancelled && unlisted.isEmpty }
    public func count(_ s: GPSState) -> Int { photos.lazy.filter { $0.state == s }.count }
}

/// Finds photos in one folder and reads their GPS. Never writes.
public enum Scanner {
    public static let types: Set<String> = Set(["nef", "dng", "jpg", "jpeg", "heic", "png", "tif", "tiff"]).union(Movie.types)
    static let skipped: Set<String> = ["captureone", "#recycle", "@eadir", ".trashes"]
    /// Positions closer than this are the same place written with different rounding.
    static let same = 2.0
    /// Older fixes get a note. Five minutes is a few hundred metres on foot.
    public static let old = 300.0

    public static func run(_ path: String, cancelled: @escaping @Sendable () -> Bool = { false }, progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) throws -> Scan {
        guard let r = realpath(path, nil) else { throw Problem("folder not available: \(path)") }
        let root = String(cString: r); free(r)
        var isDir: ObjCBool = false; guard FileManager.default.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else { throw Problem("not a folder: \(root)") }
        var out = Scan(folder: root, started: Date()), photos: [String] = [], xmps: [String: [String]] = [:]

        func walk(_ dir: String) {
            if cancelled() { return }
            let full = dir.isEmpty ? root : root + "/" + dir
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: full) else { out.unlisted.append(dir.isEmpty ? "." : dir); return }
            for n in names.sorted() where !n.hasPrefix(".") {
                let rel = dir.isEmpty ? n : dir + "/" + n, ext = (n as NSString).pathExtension.lowercased(); var s = stat()
                guard lstat(root + "/" + rel, &s) == 0 else { out.unlisted.append(rel); continue }
                switch s.st_mode & S_IFMT {
                case S_IFLNK: out.links += 1
                case S_IFDIR: if !skipped.contains(n.lowercased()), !["cocatalog", "cosessiondb", "photoslibrary", "app"].contains(ext) { walk(rel) }
                case S_IFREG where types.contains(ext): photos.append(rel)
                case S_IFREG where ext == "xmp": xmps[stem(rel), default: []].append(rel)
                default: out.others += 1
                }
            }
        }
        walk("")
        // A video takes "name.xmp" only if nothing else has that name, as LightCraft does; otherwise "name.mov.xmp".
        let named = Dictionary(grouping: photos, by: stem)
        func own(_ rel: String) -> Bool { Movie.isVideo(rel) && named[stem(rel)]!.count > 1 }
        func key(_ rel: String) -> String { own(rel) ? rel.lowercased() : stem(rel) }
        let share = Dictionary(grouping: photos, by: key)
        let sidecars = Dictionary(uniqueKeysWithValues: photos.map { p in (p, (own(p) ? [] : xmps[stem(p)] ?? []) + (Movie.isVideo(p) ? xmps[p.lowercased()] ?? [] : [])) })
        let used = Set(sidecars.values.joined())
        out.orphans = xmps.values.joined().filter { !used.contains($0) }.sorted()

        let lock = NSLock(); var found = [Photo?](repeating: nil, count: photos.count), next = 0, done = 0
        DispatchQueue.concurrentPerform(iterations: min(8, ProcessInfo.processInfo.activeProcessorCount)) { _ in
            while !cancelled() {
                lock.lock(); let i = next; next += 1; lock.unlock(); if i >= photos.count { return }
                let f = photos[i]; var p = autoreleasepool { read(root, f, sidecars[f]!, share[key(f)]!.count) }; p.ownSidecar = own(f)
                lock.lock(); found[i] = p; done += 1; let d = done; lock.unlock()
                if d % 25 == 0 || d == photos.count { progress(d, photos.count) }
            }
        }
        out.photos = found.compactMap { $0 };
        // Usually the first photos of a trip, taken before the camera's clock was changed. Sorting allows for it, but a wrong setting would sort them wrongly, so it is pointed out.
        let zones = Dictionary(grouping: out.photos.compactMap { $0.utcOnly ? nil : $0.zone }) { $0 }.mapValues(\.count)
        if let most = zones.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) {
            for i in out.photos.indices { if let z = out.photos[i].zone, z != most.key, !out.photos[i].utcOnly { out.photos[i].notes.append("time zone \(z), but most photos here say \(most.key); sorted by the real time") } }
        }
        out.cancelled = out.photos.count < photos.count || cancelled(); out.ended = Date()
        return out
    }
    static func stem(_ rel: String) -> String { (rel as NSString).deletingPathExtension.lowercased() }

    /// Changes if the file is replaced or edited.
    private static func mark(_ p: String) throws -> String {
        var s = stat(); guard lstat(p, &s) == 0 else { throw Problem("the file is gone") }
        guard s.st_flags & UInt32(SF_DATALESS) == 0 else { throw Problem("only in the cloud; download it first") }        // reading would download it
        return "\(s.st_ino) \(stamp(s))"
    }
    static func stamp(_ s: stat) -> String { "\(s.st_size) \(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec)" }

    static func read(_ root: String, _ rel: String, _ xmps: [String], _ sharing: Int) -> Photo {
        var p = Photo(file: rel); let full = root + "/" + rel; p.xmp = xmps.first; p.sharing = sharing
        do {
            let before = try mark(full), e: Embedded
            if p.isVideo { let m = try Movie.read(full); e = Embedded(gps: m.gps, taken: m.taken, zone: m.zone); p.seconds = m.seconds; p.utcOnly = m.utcOnly }
            else { e = try Embedded.read(full) }
            guard try mark(full) == before else { throw Problem("changed while it was read; scan again") }
            p.stamp = String(before.drop { $0 != " " }.dropFirst()); p.camera = e.gps; p.taken = e.taken; p.zone = e.zone; p.utc = e.utc
        } catch { p.state = .unreadable; p.notes.append("\(p.isVideo ? "video" : "photo"): \(error)"); return p }
        if xmps.count > 1 { p.sidecar = .bad("there are \(xmps.count) sidecars for this photo") }
        else if let x = xmps.first {
            do {
                _ = try mark(root + "/" + x)
                let fd = open(root + "/" + x, O_RDONLY | O_NOFOLLOW | O_CLOEXEC); guard fd >= 0 else { throw Problem("cannot open: \(String(cString: strerror(errno)))") }
                let d = try FileHandle(fileDescriptor: fd, closeOnDealloc: true).readToEnd() ?? Data(); p.sidecar = try XMP.gps(d)
                do { let t = try XMP.text(d); p.names = t.isEmpty ? nil : t } catch { p.names = PlaceText(sub: "unreadable"); p.notes.append("place names: \(error)") }
            } catch { p.sidecar = .bad("\(error)") }
        }
        if case .bad(let w) = p.camera { p.notes.append("camera GPS: \(w)") }
        if case .bad(let w) = p.sidecar { p.notes.append("sidecar: \(w)") }
        switch (p.camera, p.sidecar) {
        case (.bad, _), (_, .bad): p.state = .invalid
        case (.none, .none): p.state = .missing
        case (.ok, .none): p.state = .camera
        case (.none, .ok): p.state = .sidecar
        case (.ok, .ok): p.state = p.apart! <= same ? .same : .conflict
        }
        if let d = p.apart, p.state == .conflict {
            p.notes.append("positions are \(d < 1000 ? "\(Int(d.rounded())) m" : String(format: "%.1f km", d / 1000)) apart; Capture One shows the sidecar's")
            if p.sidecar.fix?.altitude == nil, let a = p.camera.fix?.altitude { p.notes.append("the sidecar has no altitude, so Capture One keeps the camera's \(Int(a.rounded())) m") }
        }
        if let f = p.shown, f.latitude == 0, f.longitude == 0 { p.notes.append("position is exactly 0, 0, which usually means no real fix") }
        if p.camera.fix?.void == true { p.notes.append("the camera marked its GPS as not reliable") }
        if let a = p.fixAge, abs(a) > old { p.notes.append(a > 0 ? "camera GPS is \(span(a)) older than the photo" : "camera GPS is \(span(-a)) newer than the photo") }
        if p.taken.flatMap(Clock.date) == nil { p.notes.append("no capture time") } else if p.utc == nil { p.notes.append("no time zone in the \(p.isVideo ? "video" : "photo")") }
        if sharing > 1 { p.notes.append("\(sharing) photos share one sidecar name") }
        return p
    }
    static func span(_ s: Double) -> String { s < 120 ? "\(Int(s.rounded())) s" : s < 7200 ? "\(Int((s / 60).rounded())) min" : String(format: "%.1f h", s / 3600) }
}
