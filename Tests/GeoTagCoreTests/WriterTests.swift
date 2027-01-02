import Foundation
import Testing
@testable import GeoTagCore

private let rich = """
<?xpacket begin="\u{FEFF}" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Other"><!-- note -->
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="4" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:p="http://example.invalid/p/">
  <dc:subject><rdf:Bag><rdf:li>Žan &amp; Ana</rdf:li></rdf:Bag></dc:subject><p:Odd p:x="1"> keep  me </p:Odd>GPS</rdf:Description></rdf:RDF></x:xmpmeta>
<?xpacket end="w"?>
"""
private func with(_ body: String, _ attrs: String = "") -> Data { Data(rich.replacingOccurrences(of: "GPS</rdf", with: body + "</rdf").replacingOccurrences(of: "xmp:Rating", with: attrs + " xmp:Rating").utf8) }
private let bled = Place(46.3625, 14.0936, name: "Bled")!, rio = Place(-22.95191, -43.21049, altitude: 710)!, sea = Place(31.559, 35.4732, altitude: -430.5)!
private func str(_ d: Data?) -> String { String(decoding: d ?? Data(), as: UTF8.self) }

@Suite struct MergeTests {
    @Test func newSidecar() throws { for p in [bled, rio, sea, Place(0, 0)!, Place(51.4778, 0)!, Place(-89.99999999, 179.99999999)!] { let d = try #require(try Merge.merge(nil, p)); try Merge.verify(Data(Merge.empty.utf8), d, p); #expect(try Merge.merge(d, p) == nil) } }
    @Test func onlyThePositionChanges() throws {
        let e = "xmlns:exif=\"http://ns.adobe.com/exif/1.0/\""
        for old in [with(""), with("<exif:GPSLatitude \(e)>1,1N</exif:GPSLatitude><exif:GPSLongitude \(e)>1,1E</exif:GPSLongitude><exif:GPSAltitude \(e)>5/1</exif:GPSAltitude><exif:GPSTimeStamp \(e)>2025-06-08T12:00:00Z</exif:GPSTimeStamp><exif:FNumber \(e)>4/1</exif:FNumber>"), with("", "\(e) exif:GPSLatitude=\"1,1N\" exif:GPSLongitude=\"1,1E\" exif:GPSStatus=\"V\" exif:FNumber=\"4/1\"")] {
            for p in [bled, rio] {
                let d = try #require(try Merge.merge(old, p)), s = str(d); #expect(try Merge.facts(old) == Merge.facts(d)); #expect(s.contains("keep  me") && s.contains("<!-- note -->") && s.contains("Žan &amp; Ana") && !s.contains("<?xml ")); #expect(s.contains("FNumber") == str(old).contains("FNumber"))
                #expect(!s.contains("GPSTimeStamp") && !s.contains("GPSStatus")); #expect(s.contains("GPSAltitude") == (p.altitude != nil)); #expect(s.components(separatedBy: "GPSLatitude").count <= 3); #expect(try Merge.merge(d, p) == nil)
            }
        }
        // The attribute form stays an attribute.
        #expect(str(try Merge.merge(with("", "\(e) exif:GPSLatitude=\"1,1N\" exif:GPSLongitude=\"1,1E\""), bled)).contains("exif:GPSLatitude=\"46,21.750000N\""))
    }
    @Test func altitudeStaysNearby() throws {
        let old = try #require(try Merge.merge(nil, Place(46.3625, 14.0936, altitude: 416)!))
        let near = try #require(try Merge.merge(old, Place(46.3630, 14.0936)!))
        #expect(try XMP.gps(near).fix?.altitude == 416 && XMP.gps(near).fix?.latitude == 46.3630)
        #expect(try Merge.merge(near, Place(46.3630, 14.0936)!) == nil)
        #expect(try XMP.gps(#require(try Merge.merge(old, Place(46.3725, 14.0936)!))).fix?.altitude == nil)
        #expect(try XMP.gps(#require(try Merge.merge(old, Place(46.3630, 14.0936, altitude: 300)!))).fix?.altitude == 300)
    }
    @Test func verifyCatchesDamage() throws {
        let d = try #require(try Merge.merge(with(""), bled)); #expect(throws: Problem.self) { try Merge.verify(with(""), d, rio) }
        for (a, b) in [("Ana", "Eva"), ("Rating=\"4\"", "Rating=\"5\""), (" note ", ""), ("p:x=\"1\"", "")] { #expect(throws: Problem.self, "\(a)") { try Merge.verify(with(""), Data(str(d).replacingOccurrences(of: a, with: b).utf8), bled) } }
    }
    @Test func refusesWhatItCannotRead() { for s in ["", "<x", "<a/>", "<!DOCTYPE a><a/>"] { #expect(throws: Problem.self) { try Merge.merge(Data(s.utf8), bled) } } }
}

private final class Rig {
    let base = realpath(NSTemporaryDirectory(), nil).map { p in defer { free(p) }; return String(cString: p) }! + "/geotag-write-" + UUID().uuidString
    var photos: String { base + "/photos" }
    init() throws { try FileManager.default.createDirectory(atPath: photos + "/sub", withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(atPath: base) }
    var noSwap = false
    func writer(_ hook: @escaping (String) throws -> Void = { _ in }) -> Writer { let w = Writer(URL(fileURLWithPath: base + "/Runs")); w.hook = hook; w.noSwap = noSwap; w.faceTag = base + "/face.lock"; return w }
    /// Photos without GPS, in a format that needs no real picture.
    func photo(_ n: String) throws { try put(n, Data([0x49, 0x49, 42, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0])) }
    func put(_ n: String, _ d: Data) throws { try d.write(to: URL(fileURLWithPath: photos + "/" + n)) }
    func get(_ n: String) -> Data? { FileManager.default.contents(atPath: photos + "/" + n) }
    var files: [String] { (FileManager.default.enumerator(atPath: photos)!.allObjects as! [String]).sorted() }
    func plan(_ p: Place = bled, only: [String]? = nil) throws -> [Change] {
        let s = try Scanner.run(photos); return writer().plan(s, Dictionary(uniqueKeysWithValues: s.photos.filter { only?.contains($0.file) ?? true }.map { ($0.file, Drafts.Draft(place: p, stamp: $0.stamp, set: Date())) }))
    }
}

@Suite struct WriterTests {
    @Test func previewShowsWhatChangesAndWritesNothing() throws {
        let t = try Rig(); try t.photo("a.nef"); try t.photo("b.nef"); try t.put("b.xmp", with(""))
        let p = try t.plan(), new = try t.writer().preview(t.photos, p[0]), old = try t.writer().preview(t.photos, p[1])
        #expect(t.files == ["a.nef", "b.nef", "b.xmp", "sub"] && t.get("b.xmp") == with(""))
        #expect(new.old == nil && new.new?.contains("GPSLatitude") == true && new.fields.map(\.label) == ["GPS"] && new.fields[0].value == "46.362500, 14.093600" && new.fields[0].was == nil && new.other.isEmpty)
        #expect(old.fields[0].was == "" && old.other.contains("xmp:Rating") && old.other.contains("dc:subject"))
    }
    @Test(arguments: [false, true]) func writeAndUndo(_ noSwap: Bool) throws {
        let t = try Rig(); t.noSwap = noSwap; for n in ["a.nef", "b.nef", "sub/c.nef"] { try t.photo(n) }; try t.put("b.xmp", with("")); chmod(t.photos + "/b.xmp", 0o600); setxattr(t.photos + "/b.xmp", "com.example.tag", "red", 3, 0, 0)
        let p = try t.plan(); #expect(p.map(\.status) == [.create, .update, .create]); #expect(t.files == ["a.nef", "b.nef", "b.xmp", "sub", "sub/c.nef"])
        let w = t.writer(), r = try w.write(p, t.photos); #expect(r.created == 2 && r.updated == 1 && r.status == "completed"); #expect(r.audit.contains("same as before")); #expect(w.undoable(r) == 3)
        let s = try Scanner.run(t.photos); #expect(s.photos.allSatisfy { $0.state == .sidecar && abs($0.shown!.latitude - bled.latitude) < 1e-7 }); #expect(try Merge.facts(t.get("b.xmp")!) == Merge.facts(with("")))
        var st = stat(); lstat(t.photos + "/b.xmp", &st); #expect(st.st_mode & 0o777 == 0o600); #expect(getxattr(t.photos + "/b.xmp", "com.example.tag", nil, 0, 0, 0) == 3); #expect(try t.plan().allSatisfy { $0.status == .same })
        try t.put("a.xmp", with("")); let (u, back) = try w.undo(r); #expect(u.undone == 2 && u.refused == 1); #expect(t.get("b.xmp") == with("") && t.get("a.xmp") == with("")); #expect(t.files == ["a.nef", "a.xmp", "b.nef", "b.xmp", "sub", "sub/c.nef"]); #expect(Set(back.keys) == ["b.nef", "sub/c.nef"]); #expect(w.undoable(r) == 1 && w.runs().count == 2)
    }
    /// Stops as if the power failed at every point, for new and existing sidecars, while writing and undoing.
    @Test(arguments: [false, true]) func crashes(_ noSwap: Bool) throws {
        for undoing in [false, true] { for existing in [false, true] { for at in ["staged", "checked", "exchanged", "finished"] {
            let t = try Rig(), what = "undo \(undoing) existing \(existing) \(at) noSwap \(noSwap)"; t.noSwap = noSwap; try t.photo("a.nef"); if existing { try t.put("a.xmp", with("")) }
            let old = t.get("a.xmp"), p = try t.plan(); var run: Run?; if undoing { run = try t.writer().write(p, t.photos) }; let new = try Merge.merge(old, bled); var hit = false
            let w = t.writer { if $0 == at { hit = true; throw Writer.Stopped() } }
            if undoing { _ = try? w.undo(run!) } else { _ = try? w.write(p, t.photos) }
            if !hit { continue }        // this path does not pass that point
            let later = t.writer(), open = later.recover(), now = t.get("a.xmp"); #expect(now == old || now == new, "\(what)"); #expect(!t.files.contains { $0.contains(".geotag-") }, "\(what)")
            let done = now == new; if !undoing { #expect(open.first?.files == (done ? ["a.nef"] : []), "\(what)"); run = later.runs().first { $0.kind == "write" } }
            #expect(later.undoable(run!) == (done ? 1 : 0), "\(what)"); #expect(later.runs().allSatisfy { $0.ended != nil }); if done { #expect(try later.undo(run!).0.undone == 1); #expect(t.get("a.xmp") == old, "\(what)") }
        } } }
    }
    /// Another program saves the sidecar at the last moment. Its work must survive, with and without a crash right after.
    @Test(arguments: [false, true]) func outsideEdits(_ noSwap: Bool) throws {
        for undoing in [false, true] { for existing in [false, true] { for at in ["staged", "checked"] { for crash in [false, true] { for edit in [Data(), Data("<other/>".utf8), with("<p:New/>")] {
            let t = try Rig(), what = "undo \(undoing) existing \(existing) \(at) crash \(crash) \(edit.count) noSwap \(noSwap)"; t.noSwap = noSwap; try t.photo("a.nef"); if existing { try t.put("a.xmp", with("")) }; let p = try t.plan(); var run: Run?; if undoing { run = try t.writer().write(p, t.photos) }
            var hit = false; let w = t.writer { if $0 == at { hit = true; try t.put("a.xmp", edit) }; if crash, $0 == "exchanged" { throw Writer.Stopped() } }
            if undoing { let r = try? w.undo(run!).0; if hit, !crash { #expect(r?.refused == 1, "\(what)") } } else { let r = try? w.write(p, t.photos); if !crash { #expect(r?.refused == 1, "\(what)") } }
            if !hit { continue }; _ = t.writer().recover(); #expect(t.get("a.xmp") == edit, "\(what)"); #expect(!t.files.contains { $0.contains(".geotag-") }, "\(what)")
        } } } } }
    }
    @Test func saysWhatChangedSinceThePreview() throws {
        let t = try Rig(); for n in ["a.nef", "b.nef", "c.nef"] { try t.photo(n) }; try t.put("b.xmp", with(""))
        let shown = try t.plan(); #expect(Writer.stale(shown, try t.plan()).isEmpty)
        // One is edited, one appears, one stays as it was.
        try t.put("b.xmp", with("<xmp:Rating>3</xmp:Rating>")); try t.put("c.xmp", with(""))
        let now = try t.plan(); #expect(Writer.stale(shown, now) == ["b.xmp", "c.xmp"]); #expect(Writer.stale(now, try t.plan()).isEmpty)
    }
    @Test(arguments: ["face.lock", "face.write.lock"]) func waitsForFaceTag(_ name: String) throws {
        let t = try Rig(); try t.photo("a.nef"); let w = t.writer(); let p = try t.plan()
        let other = URL(fileURLWithPath: w.faceTag).deletingLastPathComponent().appendingPathComponent(name).path
        let fd = open(other, O_RDWR | O_CREAT, 0o600); defer { close(fd) }; #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
        #expect(throws: Problem.self) { try w.write(p, t.photos) }; #expect(!t.files.contains("a.xmp"))
        _ = flock(fd, LOCK_UN); #expect(try w.write(p, t.photos).created == 1)
    }
    @Test func changesAfterThePreview() throws {
        let t = try Rig(); for n in ["a.nef", "b.nef", "c.nef", "d.nef"] { try t.photo(n) }; let p = try t.plan(); try t.put("a.nef", Data("other photo".utf8)); try FileManager.default.removeItem(atPath: t.photos + "/b.nef"); try t.put("c.xmp", with(""))
        let r = try t.writer().write(p, t.photos); #expect(r.created == 1 && r.refused == 3); #expect(t.files == ["a.nef", "c.nef", "c.xmp", "d.nef", "d.xmp", "sub"]); #expect(t.get("c.xmp") == with(""))
    }
    @Test func sharedSidecars() throws {
        let t = try Rig(); try t.photo("a.nef"); try t.photo("a.jpg"); #expect(try t.plan(only: ["a.nef"]).map(\.status) == [.refused]); let p = try t.plan(); #expect(p.map(\.status) == [.create] && p[0].sidecar == "a.xmp")
        let s = try Scanner.run(t.photos), w = t.writer(); #expect(w.plan(s, ["a.nef": .init(place: bled, stamp: s.photos[0].stamp, set: Date()), "a.jpg": .init(place: rio, stamp: s.photos[0].stamp, set: Date())])[0].status == .refused)
    }
    @Test func linksAndBadSidecars() throws {
        let t = try Rig(), out = t.base + "/outside.xmp"; for n in ["a.nef", "b.nef", "c.nef"] { try t.photo(n) }; try with("").write(to: URL(fileURLWithPath: out)); try t.put("b.xmp", Data("<broken".utf8)); let p = try t.plan(); symlink(out, t.photos + "/a.xmp"); #expect(p.map(\.status) == [.create, .refused, .create])
        let r = try t.writer().write(p, t.photos); #expect(r.created == 1 && r.refused == 2); #expect(FileManager.default.contents(atPath: out) == with("")); #expect(str(t.get("b.xmp")) == "<broken")
        for bad in ["a.nef", "../a.xmp", "/a.xmp", "sub//a.xmp", "./a.xmp"] { #expect(throws: Problem.self, "\(bad)") { try t.writer().guarded(t.photos, bad) } }
    }
    @Test func waitsForFaceTag() throws {
        let t = try Rig(); try t.photo("a.nef"); let p = try t.plan(), fd = open(t.base + "/face.lock", O_RDWR | O_CREAT, 0o600); flock(fd, LOCK_EX); #expect(throws: Problem.self) { try t.writer().write(p, t.photos) }; #expect(!t.files.contains("a.xmp")); close(fd); #expect(try t.writer().write(p, t.photos).created == 1)
    }
    @Test func damagedBackupAndReadOnlyFolder() throws {
        let t = try Rig(); try t.photo("a.nef"); try t.put("a.xmp", with("")); let w = t.writer(), r = try w.write(try t.plan(), t.photos), now = t.get("a.xmp"); try Data("x".utf8).write(to: URL(fileURLWithPath: t.base + "/Runs/\(r.id)/00000.old.xmp")); #expect(try w.undo(r).0.refused == 1); #expect(t.get("a.xmp") == now)
        try t.photo("b.nef"); let p = try t.plan(rio); chmod(t.photos, 0o500); let f = try w.write(p, t.photos); chmod(t.photos, 0o700); #expect(f.created + f.updated == 0 && f.refused == 2); #expect(t.get("a.xmp") == now)
    }
    @Test func draftsFollow() throws {
        let t = try Rig(); try t.photo("a.nef"); let s = try Scanner.run(t.photos), d = try Drafts(URL(fileURLWithPath: t.base + "/D.json")); try d.set(bled, t.photos, s.photos); let all = d.drafts(t.photos, s.photos)
        try d.written(t.photos, ["a.nef"]); #expect(d.drafts(t.photos, s.photos).isEmpty && !d.canUndo); try d.restore(t.photos, all); #expect(d.drafts(t.photos, s.photos)["a.nef"]?.place == bled); try d.set(rio, t.photos, s.photos); try d.restore(t.photos, all); #expect(d.drafts(t.photos, s.photos)["a.nef"]?.place == rio)
    }
}
