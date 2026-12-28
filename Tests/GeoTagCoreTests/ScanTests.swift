import Foundation
import Testing
@testable import GeoTagCore

// MARK: small photos made by hand, so broken values can be tested

private struct Entry { let tag: Int, type: Int, count: Int, data: [UInt8] }
private struct Maker {
    var big = false
    func n(_ v: Int, _ size: Int) -> [UInt8] { let b = (0..<size).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) }; return big ? b.reversed() : b }
    func text(_ t: Int, _ s: String) -> Entry { let d = Array(s.utf8) + [0]; return Entry(tag: t, type: 2, count: d.count, data: d) }
    func byte(_ t: Int, _ v: UInt8) -> Entry { Entry(tag: t, type: 1, count: 1, data: [v]) }
    func ratio(_ t: Int, _ v: [(Int, Int)]) -> Entry { Entry(tag: t, type: 5, count: v.count, data: v.flatMap { n($0.0, 4) + n($0.1, 4) }) }
    func long(_ t: Int, _ v: Int) -> Entry { Entry(tag: t, type: 4, count: 1, data: n(v, 4)) }
    func ifd(_ e: [Entry], at: Int) -> [UInt8] {
        var head = n(e.count, 2), tail: [UInt8] = []; let end = at + 2 + e.count * 12 + 4
        for x in e.sorted(by: { $0.tag < $1.tag }) {
            head += n(x.tag, 2) + n(x.type, 2) + n(x.count, 4)
            if x.data.count <= 4 { head += x.data + [UInt8](repeating: 0, count: 4 - x.data.count) } else { head += n(end + tail.count, 4); tail += x.data }
        }
        return head + n(0, 4) + tail
    }
    func tiff(gps: [Entry]?, zone: String? = "+01:00", taken: String? = "2025:06:08 13:21:25", xmp: String? = nil) -> Data {
        var top: [Entry] = [long(0x8769, 0)]; if gps != nil { top.append(long(0x8825, 0)) }; if let xmp { let d = Array(xmp.utf8); top.append(Entry(tag: 700, type: 1, count: d.count, data: d)) }
        let one = ifd(top, at: 8), x = ifd([taken.map { text(0x9003, $0) }, zone.map { text(0x9011, $0) }].compactMap { $0 }, at: 8 + one.count), g = gps.map { ifd($0, at: 8 + one.count + x.count) } ?? []
        top[0] = long(0x8769, 8 + one.count); if gps != nil { top[1] = long(0x8825, 8 + one.count + x.count) }
        return Data((big ? [0x4D, 0x4D, 0, 42] : [0x49, 0x49, 42, 0]) + n(8, 4) + ifd(top, at: 8) + x + g)
    }
    func jpeg(_ t: Data) -> Data { let b = Array("Exif\0\0".utf8) + t; return Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 1, 2, 0xFF, 0xE1, UInt8((b.count + 2) >> 8), UInt8((b.count + 2) & 255)] + b + [0xFF, 0xDA, 0, 2, 0xFF, 0xD9]) }
    func at(_ lat: (Int, Int, Int), _ ns: String?, _ lon: (Int, Int, Int), _ ew: String?, more: [Entry] = []) -> [Entry] {
        [ns.map { text(1, $0) }, ratio(2, [(lat.0, 1), (lat.1, 1), (lat.2, 100)]), ew.map { text(3, $0) }, ratio(4, [(lon.0, 1), (lon.1, 1), (lon.2, 100)])].compactMap { $0 } + more
    }
}
private func xmp(_ body: String, _ attrs: String = "") -> Data { Data("<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\"><rdf:Description rdf:about=\"\" xmlns:exif=\"http://ns.adobe.com/exif/1.0/\" \(attrs)>\(body)</rdf:Description></rdf:RDF></x:xmpmeta>".utf8) }
private func pos(_ lat: String, _ lon: String, _ more: String = "") -> Data { xmp("<exif:GPSLatitude>\(lat)</exif:GPSLatitude><exif:GPSLongitude>\(lon)</exif:GPSLongitude>\(more)") }
private func why(_ r: Reading) -> String { if case .bad(let w) = r { return w }; return "\(r)" }

private final class Folder {
    let path = realpath(NSTemporaryDirectory(), nil).map { p in defer { free(p) }; return String(cString: p) }! + "/geotag-test-" + UUID().uuidString
    init() throws { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(atPath: path) }
    func put(_ n: String, _ d: Data) throws { let p = path + "/" + n; try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true); try d.write(to: URL(fileURLWithPath: p)) }
    func scan() throws -> [String: Photo] { Dictionary(uniqueKeysWithValues: try Scanner.run(path).photos.map { ($0.file, $0) }) }
    func one(_ d: Data, _ side: Data? = nil) throws -> Photo { try put("a.nef", d); if let side { try put("a.xmp", side) }; return try scan()["a.nef"]! }
    /// Every file: content, size, times, permissions, file number.
    func inventory() -> [String: String] {
        var o: [String: String] = [:]
        for case let n as String in FileManager.default.enumerator(atPath: path)! { var s = stat(); lstat(path + "/" + n, &s); o[n] = "\(s.st_ino) \(s.st_size) \(s.st_mode) \(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec) \(s.st_ctimespec.tv_sec).\(s.st_ctimespec.tv_nsec) \(((try? Data(contentsOf: URL(fileURLWithPath: path + "/" + n))) ?? Data()).hashValue)" }
        return o
    }
}
private let m = Maker(), ljubljana = m.at((46, 3, 1453), "N", (14, 30, 1800), "E", more: [m.byte(5, 0), m.ratio(6, [(346, 1)]), m.ratio(7, [(12, 1), (17, 1), (53, 1)]), m.text(29, "2025:06:08")])

@Suite struct CameraTests {
    @Test(arguments: [false, true]) func readsBothByteOrdersAndJPEG(_ big: Bool) throws {
        let m = Maker(big: big), t = m.tiff(gps: m.at((33, 51, 2441), "S", (151, 12, 5508), "W", more: [m.byte(5, 1), m.ratio(6, [(4305, 10)])]))
        for d in [t, m.jpeg(t)] {
            let p = try Folder().one(d), f = try #require(p.camera.fix)
            #expect(abs(f.latitude + 33.8567806) < 1e-6 && abs(f.longitude + 151.2153) < 1e-6); #expect(f.altitude == -430.5); #expect(p.state == .camera); #expect(p.zone == "+01:00")
        }
    }
    @Test func timeZoneAndFixAge() throws {
        let p = try Folder().one(m.tiff(gps: ljubljana)); #expect(p.utc == Clock.date("2025:06:08", 12, 21, 25)); #expect(p.fixAge == 212)
        let none = try Folder().one(m.tiff(gps: ljubljana, zone: nil)); #expect(none.utc == nil && none.fixAge == nil); #expect(none.notes.contains("no time zone in the photo"))
        let east = try Folder().one(m.tiff(gps: ljubljana, zone: "+08:00")); #expect(east.notes.contains { $0.contains("newer than the photo") })
    }
    @Test func zeroIsAPosition() throws {
        let p = try Folder().one(m.tiff(gps: m.at((51, 28, 4000), "N", (0, 0, 0), "E"))); #expect(p.state == .camera); #expect(p.camera.fix?.longitude == 0); #expect(!p.notes.contains { $0.contains("0, 0") })
        #expect(try Folder().one(m.tiff(gps: m.at((0, 0, 0), "N", (0, 0, 0), "E"))).notes.contains { $0.contains("exactly 0, 0") })
    }
    @Test func brokenGPSIsReported() throws {
        let z = m.ratio(2, [(0, 0), (0, 0), (0, 0)]), z4 = m.ratio(4, [(0, 0), (0, 0), (0, 0)])
        for (g, w) in [(m.at((46, 3, 0), nil, (14, 30, 0), "E"), "hemisphere"), (m.at((46, 3, 0), "X", (14, 30, 0), "E"), "hemisphere"), (m.at((91, 0, 0), "N", (14, 30, 0), "E"), "out of range"), (m.at((46, 61, 0), "N", (14, 30, 0), "E"), "out of range"),
                       (Array(ljubljana.prefix(2)), "longitude"), ([m.text(1, "N"), z, m.text(3, "E"), ljubljana[3]], "latitude"), ([ljubljana[0], m.ratio(2, [(46, 1)]), ljubljana[2], ljubljana[3]], "latitude")] {
            let p = try Folder().one(m.tiff(gps: g)); #expect(p.state == .invalid && why(p.camera).contains(w), "\(w): \(p.camera)")
        }
        #expect(try Folder().one(m.tiff(gps: [m.text(1, "N"), z, m.text(3, "E"), z4])).state == .missing)       // written, but blank
        #expect(try Folder().one(m.tiff(gps: [m.byte(0, 2)])).state == .missing)
        #expect(try Folder().one(m.tiff(gps: ljubljana + [m.text(9, "V")])).notes.contains { $0.contains("not reliable") })
    }
    @Test func gpsInsideThePhotosOwnXMP() throws {
        #expect(try Folder().one(m.tiff(gps: nil, xmp: String(decoding: pos("1,17.2152N", "103,51.2742E"), as: UTF8.self))).camera.fix?.longitude == 103.85457)
    }
    /// Cut or scramble a good file at every position: it may be unreadable, but it must never crash or hang.
    @Test func damagedFilesDoNotCrash() throws {
        let t = m.tiff(gps: ljubljana), dir = try Folder()
        for d in [t, m.jpeg(t)] {
            for i in 0..<d.count { try dir.put("cut\(i).nef", d.prefix(i)); var x = d; x[i] = 0xFF; try dir.put("bad\(i).nef", x) }
            #expect(try dir.scan().count == d.count * 2); try FileManager.default.removeItem(atPath: dir.path); try FileManager.default.createDirectory(atPath: dir.path, withIntermediateDirectories: true)
        }
    }
}

@Suite struct SidecarTests {
    @Test func coordinateForms() {
        let ns: [Character: Double] = ["N": 1, "S": -1]
        #expect(XMP.coordinate("33,51.4068S", ns) == -(33 + 51.4068 / 60)); #expect(XMP.coordinate("33,30,36N", ns) == 33.51); #expect(XMP.coordinate("0,0.0N", ns) == 0)
        for s in ["", "N", "46.05", "46.05N", "46,3.2", "46,60N", "46,3.2E", "-46,3N", "46,nanN", "46,1e1N", "46.5,3N", "46,,3N", "1,2,3,4N", "46, 3N"] { #expect(XMP.coordinate(s, ns) == nil, "\(s)") }
        #expect(XMP.ratio("43050/100") == 430.5 && XMP.ratio("-5.5") == -5.5 && XMP.ratio("5/0") == nil && XMP.ratio("x") == nil)
    }
    @Test func attributesAndElements() throws {
        let a = try XMP.gps(xmp("", "exif:GPSLatitude=\"51,30.0438N\" exif:GPSLongitude=\"0,7.4778W\" exif:GPSAltitude=\"20/1\" exif:GPSAltitudeRef=\"1\"")).fix
        #expect(a?.latitude == 51.50073 && a?.longitude == -0.12463 && a?.altitude == -20)
        #expect(try XMP.gps(xmp("")) == .none)
        #expect(why(try XMP.gps(xmp("<exif:GPSLatitude>1,1N</exif:GPSLatitude><exif:GPSLongitude>1,1E</exif:GPSLongitude>", "exif:GPSLatitude=\"2,1N\""))).contains("twice"))
        #expect(why(try XMP.gps(xmp("<exif:GPSLatitude>1,1N</exif:GPSLatitude>"))).contains("longitude")); #expect(why(try XMP.gps(pos("91,0N", "1,1E"))).contains("range"))
    }
    @Test func badSidecars() throws {
        for (d, w) in [(Data(), "XML"), (Data("<x".utf8), "XML"), (Data("<!DOCTYPE a [<!ENTITY b SYSTEM \"file:///etc/passwd\">]><a>&b;</a>".utf8), "DTD"), (Data("<a/>".utf8), "no metadata")] {
            let p = try Folder().one(m.tiff(gps: ljubljana), d); #expect(p.state == .invalid && why(p.sidecar).contains(w), "\(p.sidecar)"); #expect(p.camera.fix != nil)
        }
    }
    @Test func states() throws {
        let cam = m.tiff(gps: ljubljana), plain = m.tiff(gps: nil), paris = pos("48,51.5022N", "2,17.6688E")
        #expect(try Folder().one(plain).state == .missing); #expect(try Folder().one(plain, xmp("")).state == .missing); #expect(try Folder().one(plain, paris).state == .sidecar)
        #expect(try Folder().one(cam, xmp("")).state == .camera); #expect(try Folder().one(cam, pos("46,3.2422N", "14,30.3E")).state == .same); #expect(try Folder().one(cam, pos("46,3.2452N", "14,30.3E")).state == .conflict)
        // As measured in Capture One: the sidecar's place with the camera's altitude.
        let p = try Folder().one(cam, paris); #expect(p.state == .conflict); #expect(p.shown?.latitude == 48.85837 && p.shown?.altitude == 346); #expect(p.notes.contains { $0.contains("keeps the camera's 346 m") })
        #expect(abs(p.apart! - 966_000) < 5000)
        #expect(try Folder().one(cam, pos("48,51.5022N", "2,17.6688E", "<exif:GPSAltitude>35/1</exif:GPSAltitude>")).shown?.altitude == 35)
    }
}

@Suite struct FolderTests {
    @Test func whatIsScanned() throws {
        let t = try Folder(), d = m.tiff(gps: nil), out = try Folder(); try out.put("x.nef", d); try out.put("side.xmp", pos("1,1N", "1,1E"))
        for n in ["a.NEF", "a.jpg", "sub/b.dng", "CaptureOne/c.nef", ".hidden.nef", "note.txt", "x.cocatalog/d.nef"] { try t.put(n, d) }
        try t.put("a.xmp", pos("1,1N", "1,1E")); try t.put("lost.xmp", xmp(""))
        symlink(out.path, t.path + "/linkdir"); symlink(out.path + "/x.nef", t.path + "/link.nef"); symlink(t.path + "/sub", t.path + "/sub/loop"); symlink(out.path + "/side.xmp", t.path + "/sub/b.xmp")
        let s = try Scanner.run(t.path); #expect(s.photos.map(\.file) == ["a.NEF", "a.jpg", "sub/b.dng"]); #expect(s.orphans == ["lost.xmp"]); #expect(s.links == 4 && s.others == 1 && s.complete)
        #expect(s.photos[0].sharing == 2 && s.photos[0].state == .sidecar && s.photos[1].state == .sidecar); #expect(s.photos[2].state == .missing)
    }
    @Test func unreadableFilesAndFolders() throws {
        let t = try Folder(), d = m.tiff(gps: nil); try t.put("a.nef", d); try t.put("b.nef", Data()); try t.put("c.jpg", Data("text".utf8)); try t.put("no/d.nef", d); chmod(t.path + "/a.nef", 0); chmod(t.path + "/no", 0)
        let s = try Scanner.run(t.path); chmod(t.path + "/no", 0o755); #expect(s.count(.unreadable) == 3); #expect(s.unlisted == ["no"] && !s.complete)
        #expect(throws: Problem.self) { try Scanner.run(t.path + "/nothing") }; #expect(throws: Problem.self) { try Scanner.run(t.path + "/b.nef") }
    }
    @Test func oddTimeZone() throws {
        let t = try Folder(); for i in 0..<3 { try t.put("\(i).nef", m.tiff(gps: nil, zone: i == 1 ? "+08:00" : "+01:00")) }
        let s = try t.scan(); #expect(s["1.nef"]!.notes.contains { $0.contains("+08:00, but most") }); #expect(s["0.nef"]!.notes.isEmpty && s["2.nef"]!.notes.isEmpty)
    }
    @Test func cancelling() throws { let t = try Folder(); for i in 0..<50 { try t.put("\(i).nef", m.tiff(gps: nil)) }; let s = try Scanner.run(t.path, cancelled: { true }); #expect(s.cancelled && !s.complete) }
    @Test func writesNothing() throws {
        let t = try Folder(); try t.put("a.nef", m.tiff(gps: ljubljana)); try t.put("a.xmp", pos("1,1N", "1,1E")); try t.put("sub/b.nef", m.tiff(gps: nil)); let before = t.inventory(), s = try Scanner.run(t.path)
        #expect(throws: Problem.self) { try s.export(to: t.path + "/list.csv") }; #expect(throws: Problem.self) { try s.export(to: t.path.uppercased() + "/sub/list.csv") }; #expect(t.inventory() == before)
        let o = try Folder(); try s.export(to: o.path + "/l.csv"); #expect(throws: Problem.self) { try s.export(to: o.path + "/l.csv") }; #expect(try String(contentsOfFile: o.path + "/l.csv", encoding: .utf8).split(separator: "\n").count == 3); #expect(t.inventory() == before)
    }
}
