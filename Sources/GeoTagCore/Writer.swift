import CryptoKit
import Foundation

/// One sidecar that would be written.
public struct Change: Identifiable, Sendable {
    public enum Status: String, Codable, Sendable { case create, update, same, refused }
    public var id: String { sidecar }
    public let sidecar: String
    public let photos: [Photo]
    public let place: Place
    public var status: Status = .refused
    public var note = ""
    public var text: PlaceText?
    /// The photo keeps its own position and only names were set for it.
    public var namesOnly = false
    /// What goes into the sidecar's GPS. With names only, the photo's own position if the sidecar has none; else nil, to leave it.
    public var position: Place?
    /// The sidecar names another place, and keeps it.
    public var keepsText = false
    /// Capture One will keep showing the camera's altitude.
    public var keepsAltitude = false
    /// The sidecar's altitude goes: the new location is far from the old one and has none.
    public var dropsAltitude = false
    /// Capture One saved this sidecar last, so the photo is probably in a catalog.
    public var fromCaptureOne = false
    var replaceText = false
    /// The sidecar's content when it was previewed.
    var hash: String?
    var drafts: [String: Drafts.Draft] = [:]
}

/// What a write or an undo did. Kept beside the backups, never in a photo folder.
public struct Run: Codable, Identifiable, Sendable {
    public struct Line: Codable, Hashable, Sendable { public var file: String; public var status: String; public var note: String }
    public var id: String
    public var kind: String
    public var folder: String
    public var started = Date()
    public var ended: Date?
    public var status = "running"
    public var undoes: String?
    public var created = 0
    public var updated = 0
    public var same = 0
    public var refused = 0
    public var failed = 0
    public var undone = 0
    public var audit = ""
    public var lines: [Line] = []

    public var title: String { kind == "write" ? "Write locations" : "Undo" }
    public var text: String {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .medium
        var o = ["GeoTag report: \(title)", "Status: \(status)", "Folder: \(folder)", "Started: \(f.string(from: started))", "Ended: \(ended.map(f.string) ?? "not finished")", ""]
        o += kind == "write" ? ["Sidecars created: \(created)", "Updated: \(updated)", "Already correct: \(same)", "Left alone: \(refused)", "Failed: \(failed)"] : ["Undone: \(undone)", "Left alone: \(refused)", "Failed: \(failed)"]
        return (o + ["", "SAFETY CHECK", audit, ""] + (lines.isEmpty ? [] : ["DETAILS"]) + lines.map { "\($0.status): \($0.file)\($0.note.isEmpty ? "" : " (\($0.note))")" }).joined(separator: "\n") + "\n"
    }
}

/// The only code in GeoTag that writes in a photo folder. It writes .xmp files and nothing else.
public final class Writer {
    public static var standard: URL { Drafts.standard.deletingLastPathComponent().appendingPathComponent("Runs") }
    static let staging = ".geotag-"
    let store: URL
    /// FaceTag holds this lock while it scans, and the one beside it, ending .write.lock, while it writes names.
    /// Both apps may not work on sidecars at the same time.
    var faceTag = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FaceTag/facetag.sqlite.lock").path
    /// Tests: called at named points, to imitate a crash or another program.
    var hook: (String) throws -> Void = { _ in }
    struct Stopped: Error {}
    var noSwap = false
    public init(_ store: URL = standard) { self.store = store }

    /// The journal of one sidecar. Saved before anything happens in the photo folder.
    struct Item: Codable {
        var sidecar: String
        var stage: String
        /// writing, written, failed, undoing, undone
        var state: String
        /// From here on the staging name may hold another program's file.
        var exchanging = false
        var before: String?
        var after: String
        var drafts: [String: Drafts.Draft]
    }

    static func hash(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
    private static func text(_ e: Int32) -> String { String(cString: strerror(e)) }

    // MARK: preview

    /// Works out every change. Writes nothing.
    public func plan(_ scan: Scan, _ drafts: [String: Drafts.Draft], replaceText: Bool = false) -> [Change] {
        Dictionary(grouping: scan.photos, by: \.pair).values.compactMap { group -> Change? in
            let set = group.compactMap { p in drafts[p.file].map { (p, $0) } }; guard let first = set.first else { return nil }
            let raw = group.first { ["nef", "dng"].contains(($0.file as NSString).pathExtension.lowercased()) } ?? group[0]
            var c = Change(sidecar: raw.xmp ?? (raw.ownSidecar ? raw.file : (raw.file as NSString).deletingPathExtension) + ".xmp", photos: group, place: first.1.place); c.text = first.1.text; c.namesOnly = first.1.namesOnly; c.replaceText = replaceText; c.drafts = Dictionary(uniqueKeysWithValues: set.map { ($0.0.file, $0.1) })
            do {
                if let other = group.first(where: { p in let d = drafts[p.file]; return d == nil || d!.namesOnly != c.namesOnly || !c.namesOnly && d!.place != first.1.place || d!.text != first.1.text }) { throw Problem("\(set.count == group.count ? "\(other.file) has another location or other place names" : "\(other.file) has no location set"), but shares this sidecar. Set the same one for both") }
                if case .bad(let w) = raw.sidecar { throw Problem("the sidecar has a problem: \(w)") }
                // Every sidecar GeoTag writes says where the photo was taken.
                c.position = !c.namesOnly ? c.place : raw.sidecar.fix == nil ? raw.camera.fix.flatMap { Place($0.latitude, $0.longitude, altitude: $0.altitude) } : nil
                let was = raw.sidecar.fix, stays = was?.altitude != nil && was.map { $0.distance(c.place.fix) <= Merge.near } == true
                // A location set next to where the camera recorded the photo takes the camera's altitude with it.
                if !c.namesOnly, c.place.altitude == nil, !stays { c.position?.altitude = group.lazy.compactMap({ $0.camera.fix }).first { $0.altitude != nil && !$0.void && $0.distance(c.place.fix) <= Merge.near }?.altitude }
                try same(scan.folder, c)
                let old = try content(try guarded(scan.folder, c.sidecar)); c.hash = old.map(Self.hash); c.fromCaptureOne = try old.map(XMP.fromCaptureOne) ?? false
                c.status = try Merge.merge(old, c.position, c.text, replace: replaceText) == nil ? .same : old == nil ? .create : .update
                if !c.namesOnly, c.position?.altitude == nil, !stays {
                    if let f = was, let a = f.altitude { c.dropsAltitude = true; c.note = "removes the altitude, \(Int(a.rounded())) m: the new location is \(Int(f.distance(c.place.fix).rounded())) m away" }
                    else if let a = group.lazy.compactMap({ $0.camera.fix?.altitude }).first { c.keepsAltitude = true; c.note = "Capture One will keep showing the camera's altitude, \(Int(a.rounded())) m" }
                }
                if !replaceText, let t = c.text, let have = try Merge.other(old, t) { c.keepsText = true; c.note = "keeps its own place names: \(have.line)" + (c.note.isEmpty ? "" : "; " + c.note) }
            } catch { c.status = .refused; c.note = "\(error)" }
            return c
        }.sorted { $0.sidecar < $1.sidecar }
    }

    /// What a sidecar holds now and what it would hold.
    public struct Preview: Sendable {
        public struct Field: Identifiable, Sendable { public var id: String { label }; public let label, value: String; public let was: String? }
        /// Position and place names, the only things GeoTag touches.
        public var fields: [Field] = []
        /// The names of everything else in the file.
        public var other: [String] = []
        public var old: String?, new: String?
    }
    /// For one row of the preview. Writes nothing.
    public func preview(_ folder: String, _ c: Change) throws -> Preview {
        let old = try content(try guarded(folder, c.sidecar))
        let new = c.status == .create || c.status == .update ? try Merge.merge(old, c.position, c.text, replace: c.replaceText) : nil
        var p = Preview(); p.old = old.map { String(decoding: $0, as: UTF8.self) }; p.new = new.map { String(decoding: $0, as: UTF8.self) }
        func read(_ d: Data) throws -> [String] {
            let fix = try XMP.gps(d).fix
            return [fix.map { String(format: "%.6f, %.6f", locale: Locale(identifier: "en_US_POSIX"), $0.latitude, $0.longitude) } ?? "", fix?.altitude.map { "\(Int($0.rounded())) m" } ?? ""] + (try XMP.text(d)).fields.map(\.value)
        }
        let labels = ["GPS", "Height", "Place", "Town", "Region", "Country", "Country code"]
        let before = try old.map(read), after = try new.map(read) ?? before ?? []
        for (i, v) in after.enumerated() {
            let was = before.map { $0[i] }.flatMap { new != nil && $0 != v ? $0 : nil }
            if !v.isEmpty || was?.isEmpty == false { p.fields.append(.init(label: labels[i], value: v, was: was)) }
        }
        if let old {
            let mine = Merge.position.union(PlaceText().fields.map(\.key)), (_, d) = try XMP.parse(old)
            let all = d.flatMap { e in (e.attributes ?? []) + (e.children ?? []).filter { $0.kind == .element } }.filter { !mine.contains(Key($0.uri ?? "", $0.localName ?? "")) && $0.uri != XMP.rdf }
            p.other = Set(all.compactMap(\.name)).sorted()
        }
        return p
    }

    /// Sidecars that would now be written otherwise than `shown` says, because another program has changed them since,
    /// or because a location was set or forgotten.
    public static func stale(_ shown: [Change], _ now: [Change]) -> [String] {
        func facts(_ all: [Change]) -> [String: String] {
            Dictionary(all.map { c in (c.sidecar, "\(c.status.rawValue) \(c.hash ?? "-") \(c.place.coordinates) \(c.text?.line ?? "") \(c.keepsText)") }) { a, _ in a }
        }
        let a = facts(shown), b = facts(now); return Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted()
    }

    /// The photos are still the ones the locations were set for.
    private func same(_ folder: String, _ c: Change) throws {
        for p in c.photos {
            var s = stat(); guard lstat(folder + "/" + p.file, &s) == 0 else { throw Problem("\(p.file) is no longer there") }
            guard p.stamp == Scanner.stamp(s), c.drafts[p.file]?.stamp == p.stamp else { throw Problem("\(p.file) changed since its location was set") }
        }
    }
    /// The path, if it is safe to write: an .xmp file in this folder, reached without links, on a drive GeoTag was tested on.
    func guarded(_ folder: String, _ rel: String) throws -> String {
        let parts = rel.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (rel as NSString).pathExtension.lowercased() == "xmp", !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { throw Problem("refused: not a sidecar") }
        guard let r = realpath(folder, nil) else { throw Problem("the photo folder is not available") }; defer { free(r) }
        guard String(cString: r) == folder else { throw Problem("the photo folder has moved") }
        var f = statfs(); guard statfs(folder, &f) == 0 else { throw Problem("the photo folder is not available") }
        guard ["apfs", "hfs"].contains(withUnsafeBytes(of: &f.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }) else { throw Problem("this drive's format is not supported for writing; only APFS and Mac OS Extended are") }
        var p = folder, s = stat()
        for (i, c) in parts.enumerated() {
            p += "/" + c; let last = i == parts.count - 1
            if lstat(p, &s) != 0 { if errno == ENOENT, last { break }; throw Problem("cannot reach \(c)") }
            guard s.st_mode & S_IFMT == (last ? S_IFREG : S_IFDIR) else { throw Problem("refused: \(c) is a link or not a normal file") }
        }
        return p
    }
    private func content(_ p: String) throws -> Data? {
        let fd = open(p, O_RDONLY | O_NOFOLLOW | O_CLOEXEC); if fd < 0 { if errno == ENOENT { return nil }; throw Problem("cannot read the sidecar: \(Self.text(errno))") }
        return try FileHandle(fileDescriptor: fd, closeOnDealloc: true).readToEnd() ?? Data()
    }
    private func hash(at p: String) throws -> String? { try content(p).map(Self.hash) }

    // MARK: journal

    private func dir(_ run: String) -> URL { store.appendingPathComponent(run) }
    private func url(_ run: String, _ n: Int, _ kind: String) -> URL { dir(run).appendingPathComponent(String(format: "%05d.", n) + kind) }
    /// Saved in full and on the disk itself before this returns.
    private func put(_ d: Data, _ u: URL) throws {
        let t = u.path + ".part", fd = open(t, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600); guard fd >= 0 else { throw Problem("cannot save GeoTag's own records: \(Self.text(errno))") }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true); try h.write(contentsOf: d); guard fsync(fd) == 0, rename(t, u.path) == 0 else { throw Problem("cannot save GeoTag's own records: \(Self.text(errno))") }
    }
    private func save(_ i: Item, _ run: String, _ n: Int) throws { try put(try JSONEncoder().encode(i), url(run, n, "json")) }
    private func save(_ r: Run) throws { try put(try JSONEncoder().encode(r), dir(r.id).appendingPathComponent("run.json")) }
    private func items(_ run: String) throws -> [(Int, Item)] {
        try FileManager.default.contentsOfDirectory(atPath: dir(run).path).filter { $0.hasSuffix(".json") && $0 != "run.json" }.sorted().map { f in (Int(f.prefix(5)) ?? 0, try JSONDecoder().decode(Item.self, from: Data(contentsOf: dir(run).appendingPathComponent(f)))) }
    }
    /// Newest first.
    public func runs() -> [Run] {
        ((try? FileManager.default.contentsOfDirectory(atPath: store.path)) ?? []).compactMap { try? JSONDecoder().decode(Run.self, from: Data(contentsOf: dir($0).appendingPathComponent("run.json"))) }.sorted { $0.started > $1.started }
    }
    /// How many sidecars of this run can still be undone.
    public func undoable(_ r: Run) -> Int { r.kind == "write" ? ((try? items(r.id)) ?? []).filter { $0.1.state == "written" }.count : 0 }

    private func begin(_ kind: String, _ folder: String) throws -> Run {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        let r = Run(id: f.string(from: Date()) + "-" + UUID().uuidString.prefix(8), kind: kind, folder: folder)
        try FileManager.default.createDirectory(at: dir(r.id), withIntermediateDirectories: true); try save(r); return r
    }
    /// Holds GeoTag's own lock and FaceTag's while something is written.
    private final class Locks { var fds: [Int32] = []; deinit { fds.forEach { close($0) } } }
    private func lock() throws -> Locks {
        let l = Locks(); try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        let busy = "FaceTag is working at the moment. Wait until it has finished, then try again.", faceTagWrite = (faceTag as NSString).deletingPathExtension + ".write.lock"
        for (p, flags, who) in [(store.path + "/lock", O_RDWR | O_CREAT, "GeoTag is already writing."), (faceTag, O_RDWR, busy), (faceTagWrite, O_RDWR, busy)] {
            let fd = open(p, flags | O_CLOEXEC, 0o600); if fd < 0 { if p != store.path + "/lock" && errno == ENOENT { continue }; throw Problem("cannot check whether another program is writing: \(Self.text(errno))") }
            l.fds.append(fd); guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Problem(who) }
        }
        return l
    }

    // MARK: writing

    public func write(_ changes: [Change], _ folder: String, cancelled: () -> Bool = { false }, progress: (Int, Int) -> Void = { _, _ in }) throws -> Run {
        let l = try lock(); defer { withExtendedLifetime(l) {} }
        settle(); var r = try begin("write", folder); let before = inventory(folder); var stopped = false, bad = 0
        for (n, c) in changes.enumerated() {
            if cancelled() { stopped = true; break }
            var status = "\(c.status.rawValue)", note = c.note
            if c.status == .create || c.status == .update {
                do { try one(c, folder, r.id, n); if c.status == .create { r.created += 1; status = "created" } else { r.updated += 1; status = "updated" }; bad = 0 }
                catch let p as Problem { r.refused += 1; status = "left alone"; note = p.description; bad += 1 }
                catch let s as Stopped { throw s }
                catch { r.failed += 1; status = "failed"; note = "\(error)"; bad += 1 }
            } else if c.status == .same { r.same += 1; status = "already correct" } else { r.refused += 1; status = "left alone" }
            r.lines.append(.init(file: c.sidecar, status: status, note: note))
            if bad >= 5 { stopped = true; r.lines.append(.init(file: folder, status: "stopped", note: "five problems in a row; check the drive")); break }
            progress(n + 1, changes.count)
        }
        r.status = stopped ? "stopped early; what is listed was done" : r.refused + r.failed > 0 ? "completed, some left alone" : "completed"
        audit(&r, before, "\(r.created + r.updated) sidecars written and read back correctly."); r.ended = Date(); try save(r); return r
    }

    private func one(_ c: Change, _ folder: String, _ run: String, _ n: Int) throws {
        let path = try guarded(folder, c.sidecar); try same(folder, c)
        let old = try content(path); guard old.map(Self.hash) == c.hash else { throw Problem("the sidecar changed after the preview; preview again") }
        guard let new = try Merge.merge(old, c.position, c.text, replace: c.replaceText) else { return }
        try put(new, url(run, n, "new.xmp")); if let old { try put(old, url(run, n, "old.xmp")) }
        let sub = (c.sidecar as NSString).deletingLastPathComponent
        var i = Item(sidecar: c.sidecar, stage: (sub.isEmpty ? "" : sub + "/") + Self.staging + UUID().uuidString + ".xmp", state: "writing", before: c.hash, after: Self.hash(new), drafts: c.drafts); try save(i, run, n)
        do { try exchange(&i, folder, run, n, from: c.hash, to: new) } catch { if !(error is Stopped) { try recover(&i, folder, run, n) }; if !(i.state == "written") { throw error } }
        guard try hash(at: path) == i.after else { throw Problem("the sidecar read back differs from what was written") }
        i.state = "written"; try save(i, run, n); try same(folder, c)
    }

    /// Replaces the sidecar's content, or removes the sidecar if there is no new content. The old one stays complete until the last step.
    private func exchange(_ i: inout Item, _ folder: String, _ run: String, _ n: Int, from: String?, to: Data?) throws {
        let path = try guarded(folder, i.sidecar), stage = try guarded(folder, i.stage), changed = Problem("another program changed the sidecar; left as it is")
        func step() throws { i.exchanging = true; try save(i, run, n); try hook("checked") }
        guard let to else {
            guard try hash(at: path) == from else { throw changed }
            try step(); guard renamex_np(path, stage, UInt32(RENAME_EXCL)) == 0 else { throw Problem("cannot remove the sidecar: \(Self.text(errno))") }
            try hook("exchanged"); if try hash(at: stage) != from { throw changed }; unlink(stage); try hook("finished"); return
        }
        var s = stat(); let mode = lstat(path, &s) == 0 ? s.st_mode & 0o777 : 0o644, fd = open(stage, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard fd >= 0 else { throw Problem("cannot write here: \(Self.text(errno))") }
        do { let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true); try h.write(contentsOf: to); fchmod(fd, mode); guard fsync(fd) == 0 else { throw Problem("cannot write here: \(Self.text(errno))") } }
        if from != nil { copyfile(path, stage, nil, copyfile_flags_t(COPYFILE_XATTR)) }        // Finder tags and comments
        try hook("staged")
        guard try hash(at: stage) == Self.hash(to), try hash(at: path) == from else { throw changed }
        try step()
        if from == nil {
            guard renamex_np(stage, path, UInt32(RENAME_EXCL)) == 0 else { throw errno == EEXIST ? Problem("another program created the sidecar; left as it is") : Problem("cannot create the sidecar: \(Self.text(errno))") }
        } else {
            let e = noSwap ? ENOTSUP : renamex_np(stage, path, UInt32(RENAME_SWAP)) == 0 ? 0 : errno
            if e == 0 { try hook("exchanged"); if try hash(at: stage) != from { throw changed }; unlink(stage) }
            else if e == ENOTSUP || e == EINVAL {
                // Mac OS Extended cannot swap. Look once more at the last moment, then replace in one step.
                guard try hash(at: path) == from else { throw changed }; guard rename(stage, path) == 0 else { throw Problem("cannot replace the sidecar: \(Self.text(errno))") }
            } else { throw Problem("cannot replace the sidecar: \(Self.text(e))") }
        }
        try hook("finished")
    }

    /// Settles one sidecar after a crash or a refusal: no staging file stays, no other program's work is lost, and the journal says what is there.
    private func recover(_ i: inout Item, _ folder: String, _ run: String, _ n: Int) throws {
        let path = try guarded(folder, i.sidecar), stage = try guarded(folder, i.stage), undoing = i.state == "undoing", to = undoing ? i.before : i.after
        if let d = try content(stage) {
            let h = Self.hash(d)
            if !i.exchanging || h == i.before || h == i.after { unlink(stage) }
            else {
                // Another program saved this at the last moment. It goes back to its place.
                let now = try hash(at: path); if now == nil { _ = renamex_np(stage, path, UInt32(RENAME_EXCL)) } else if now == to { if renamex_np(stage, path, UInt32(RENAME_SWAP)) == 0, try hash(at: stage) == to { unlink(stage) } }
                if let left = try content(stage) { try put(left, url(run, n, "kept.xmp")); unlink(stage) }
            }
        }
        let now = try hash(at: path); i.exchanging = false
        i.state = undoing ? (now == i.before ? "undone" : "written") : (now == i.after ? "written" : "failed"); try save(i, run, n)
    }

    /// Finishes what a crash left behind. Folders that are not connected wait until next time.
    private func settle() {
        for r in runs() { for (n, i) in r.kind == "write" ? (try? items(r.id)) ?? [] : [] where i.state == "writing" || i.state == "undoing" { var i = i; try? recover(&i, r.folder, r.id, n) }
            if r.ended == nil { var r = r; r.status = "interrupted"; r.ended = r.started; r.audit = "GeoTag stopped before its safety check. Every sidecar is complete: either the old or the new one."
                if r.kind == "write", let all = try? items(r.id) { let w = all.filter { $0.1.state == "written" }; r.created = w.filter { $0.1.before == nil }.count; r.updated = w.count - r.created }; try? save(r) } }
    }
    /// At start-up. Returns folders and photos whose locations were written although GeoTag had no time to note it.
    public func recover() -> [(folder: String, files: [String])] {
        // Usually there is nothing to do, and FaceTag need not be disturbed.
        guard runs().contains(where: { r in r.ended == nil || r.kind == "write" && ((try? items(r.id)) ?? []).contains { $0.1.state == "writing" || $0.1.state == "undoing" } }) else { return [] }
        guard let l = try? lock() else { return [] }; defer { withExtendedLifetime(l) {} }
        let open = runs().filter { $0.ended == nil && $0.kind == "write" }.map(\.id); settle()
        return runs().filter { open.contains($0.id) }.map { r in (r.folder, ((try? items(r.id)) ?? []).filter { $0.1.state == "written" }.flatMap { $0.1.drafts.keys }) }
    }

    // MARK: undo

    /// Puts back the sidecars of one run. One that was edited since is left alone. Also returns the locations that are open again.
    public func undo(_ of: Run) throws -> (Run, [String: Drafts.Draft]) {
        let l = try lock(); defer { withExtendedLifetime(l) {} }
        settle(); var r = try begin("undo", of.folder), back: [String: Drafts.Draft] = [:]; r.undoes = of.id; let before = inventory(of.folder)
        for (n, x) in try items(of.id).reversed() where x.state == "written" {
            var i = x
            do {
                let path = try guarded(of.folder, i.sidecar), old = i.before == nil ? nil : try Data(contentsOf: url(of.id, n, "old.xmp"))
                guard old.map(Self.hash) == i.before else { throw Problem("the backup is damaged") }
                guard try hash(at: path) == i.after else { throw Problem("edited since; left as it is") }
                i.state = "undoing"; i.exchanging = false; let sub = (i.sidecar as NSString).deletingLastPathComponent; i.stage = (sub.isEmpty ? "" : sub + "/") + Self.staging + UUID().uuidString + ".xmp"; try save(i, of.id, n)
                do { try exchange(&i, of.folder, of.id, n, from: i.after, to: old) } catch { if error is Stopped { throw error }; try recover(&i, of.folder, of.id, n); if i.state != "undone" { throw error } }
                i.state = "undone"; i.exchanging = false; try save(i, of.id, n); r.undone += 1; back.merge(i.drafts) { $1 }
                r.lines.append(.init(file: i.sidecar, status: "undone", note: old == nil ? "removed" : "restored"))
            } catch let p as Problem { r.refused += 1; r.lines.append(.init(file: i.sidecar, status: "left alone", note: p.description)) }
            catch let s as Stopped { throw s }
            catch { r.failed += 1; r.lines.append(.init(file: i.sidecar, status: "failed", note: "\(error)")) }
        }
        r.status = r.refused + r.failed > 0 ? "completed, some left alone" : "completed"
        audit(&r, before, "Only sidecars GeoTag wrote, and nobody edited since, were restored or removed."); r.ended = Date(); try save(r); return (r, back)
    }

    // MARK: safety check

    /// Every file except sidecars: size, times, permissions and file number.
    private func inventory(_ folder: String) -> [String: String] {
        var o: [String: String] = [:]; guard let e = FileManager.default.enumerator(atPath: folder) else { return o }
        for case let p as String in e where (p as NSString).pathExtension.lowercased() != "xmp" && (p as NSString).lastPathComponent != ".DS_Store" {
            var s = stat(); if lstat(folder + "/" + p, &s) == 0 { o[p] = s.st_mode & S_IFMT == S_IFDIR ? "folder \(s.st_mode)" : "\(s.st_ino) \(s.st_mode) \(Scanner.stamp(s))" }
        }
        return o
    }
    private func audit(_ r: inout Run, _ before: [String: String], _ start: String) {
        let after = inventory(r.folder); if after.isEmpty { r.audit = start + " The folder went offline, so its other files could not be checked."; return }
        let diff = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
        r.audit = start + (diff.isEmpty ? " All \(after.count) other files and folders are the same as before (name, size, time, permissions)." : " \(diff.count) other files changed while this ran. GeoTag only writes sidecars, but check them.")
        r.lines += diff.prefix(20).map { .init(file: $0, status: "changed", note: before[$0] == nil ? "appeared" : after[$0] == nil ? "disappeared" : "changed during the run") }
    }
}
