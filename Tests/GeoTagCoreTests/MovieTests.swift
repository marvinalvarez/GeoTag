import Foundation
import Testing
@testable import GeoTagCore

// MARK: small videos made by hand: only the atoms GeoTag reads

private func be(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).reversed().map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
private func atom(_ type: String, _ body: [UInt8]) -> [UInt8] { be(body.count + 8, 4) + type.unicodeScalars.map { UInt8($0.value) } + body }
/// Seconds since 1904, as the movie header counts, for "YYYY:MM:DD hh:mm:ss" in UTC.
private func header(_ made: String?, seconds: Int = 65) -> [UInt8] {
    let m = made.map { Int(Clock.date($0)!.timeIntervalSince1970) + 2_082_844_800 } ?? 0
    return atom("mvhd", [0, 0, 0, 0] + be(m, 4) + be(m, 4) + be(1000, 4) + be(seconds * 1000, 4) + [UInt8](repeating: 0, count: 80))
}
private func android(_ position: String) -> [UInt8] { atom("\u{A9}xyz", be(position.utf8.count, 2) + [0x15, 0xC7] + Array(position.utf8)) }
private func phone(_ name: String) -> [UInt8] { atom("auth", [0, 0, 0, 0, 0x15, 0xC7] + Array(name.utf8) + [0]) }
/// Apple's named values, as an iPhone writes them.
private func apple(_ values: [(String, String)]) -> [UInt8] {
    let names = values.flatMap { atom("mdta", Array($0.0.utf8)) }
    let list = values.enumerated().flatMap { n, v in be(v.1.utf8.count + 24, 4) + be(n + 1, 4) + atom("data", be(1, 4) + be(0, 4) + Array(v.1.utf8)) }
    return atom("meta", atom("hdlr", [UInt8](repeating: 0, count: 25)) + atom("keys", [0, 0, 0, 0] + be(values.count, 4) + names) + atom("ilst", list))
}
private func video(_ moov: [UInt8]) -> Data { Data(atom("ftyp", Array("qt  ".utf8)) + atom("mdat", [UInt8](repeating: 7, count: 100)) + atom("moov", moov)) }
private let iphone = video(header("2026:03:04 09:00:00") + apple([("com.apple.quicktime.location.ISO6709", "+46.0500+014.4990+313.228/"), ("com.apple.quicktime.model", "iPhone"), ("com.apple.quicktime.creationdate", "2026-03-04T10:00:00+0100")]))
private let galaxy = video(header("2026:03:04 09:30:00") + atom("udta", phone("Galaxy")))
private let picture = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0])
private let here = Place(46.3625, 14.0936, name: "Bled")!

private final class Folder {
    let base = realpath(NSTemporaryDirectory(), nil).map { p in defer { free(p) }; return String(cString: p) }! + "/geotag-movie-" + UUID().uuidString
    var path: String { base + "/videos" }
    init() throws { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(atPath: base) }
    func put(_ n: String, _ d: Data) throws { try d.write(to: URL(fileURLWithPath: path + "/" + n)) }
    func get(_ n: String) -> Data? { try? Data(contentsOf: URL(fileURLWithPath: path + "/" + n)) }
    func scan() throws -> Scan { try Scanner.run(path) }
    func one(_ d: Data, _ name: String = "a.mp4") throws -> Photo { try put(name, d); return try #require(try scan().photos.first { $0.file == name }) }
    /// Sets one place for these files and writes it.
    func write(_ files: Set<String>) throws -> (Writer, Run) {
        let s = try scan(), drafts = try Drafts(URL(fileURLWithPath: base + "/Drafts.json")), chosen = s.photos.filter { files.contains($0.file) }
        try drafts.set(here, s.folder, chosen)
        let w = Writer(URL(fileURLWithPath: base + "/Runs")); w.faceTag = base + "/face.lock"
        return (w, try w.write(w.plan(s, drafts.drafts(s.folder, s.photos)), s.folder))
    }
}

@Suite struct MovieTests {
    @Test func iPhoneVideoHasPositionAndZone() throws {
        let p = try Folder().one(iphone, "a.MOV"), f = try #require(p.camera.fix)
        #expect(p.state == .camera && p.isVideo); #expect(f.latitude == 46.05 && f.longitude == 14.499 && f.altitude == 313.228)
        #expect(p.taken == "2026:03:04 10:00:00" && p.zone == "+01:00" && !p.utcOnly); #expect(p.utc == Clock.date("2026:03:04 09:00:00")); #expect(p.seconds == 65)
    }
    @Test func androidVideoHasUTCAndItsOwnPosition() throws {
        let d = video(header("2026:03:04 09:30:00") + atom("udta", phone("Galaxy") + android("-33.8567-151.2153/"))), x = try Folder(), p = try x.one(d)
        #expect(p.camera.fix?.latitude == -33.8567 && p.camera.fix?.longitude == -151.2153); #expect(p.utc == Clock.date("2026:03:04 09:30:00") && p.utcOnly)
        #expect(Movie.line(x.path + "/a.mp4") == "Galaxy  \u{B7}  1:05")
        let none = try Folder().one(galaxy); #expect(none.state == .missing && none.notes.isEmpty)
    }
    /// The movie header of a Nikon is the camera's clock, so it is not taken for UTC.
    @Test func nikonAndNoClock() throws {
        let p = try Folder().one(video(header("2026:03:04 10:00:00") + atom("udta", atom("NCDT", [0])))); #expect(p.zone == nil && p.utc == nil && p.taken == "2026:03:04 10:00:00")
        let none = try Folder().one(video(header(nil))); #expect(none.taken == nil && none.utc == nil && none.notes.contains("no capture time"))
    }
    @Test func damagedOrStrange() throws {
        let p = try Folder().one(video(header(nil) + atom("udta", android("4603.0000+01430.0000/")))); #expect(p.state == .invalid)
        for d in [Data("not a video at all".utf8), Data(be(1, 4) + Array("moov".utf8) + be(-1, 8)), Data(be(4, 4) + Array("moov".utf8))] { #expect(try Folder().one(d).state == .unreadable) }
    }
    /// Videos in UTC do not count when the folder's usual time zone is worked out, and are not said to differ from it.
    @Test func utcVideosLeaveTheUsualZoneAlone() throws {
        let x = try Folder(); try x.put("a.mp4", galaxy); try x.put("b.mp4", galaxy); try x.put("c.mov", iphone)
        let s = try x.scan(); #expect(Timeline.usual(s.photos) == 3600); #expect(!s.photos.contains { $0.notes.contains { $0.hasPrefix("time zone") } })
    }
    @Test func writesASidecarAndLeavesTheVideoAlone() throws {
        let x = try Folder(); try x.put("a.mp4", galaxy)
        let (w, r) = try x.write(["a.mp4"]); #expect(r.created == 1 && r.failed == 0 && r.refused == 0); #expect(x.get("a.mp4") == galaxy)
        let p = try #require(try x.scan().photos.first); #expect(p.xmp == "a.xmp" && p.state == .sidecar && p.shown?.latitude == 46.3625)
        #expect(try w.undo(r).0.undone == 1); #expect(x.get("a.xmp") == nil && x.get("a.mp4") == galaxy)
    }
    /// A Live Photo: the picture keeps "name.xmp", the video gets "name.mov.xmp", and each can have its own location.
    @Test func videoBesideAPhotoOfTheSameName() throws {
        let x = try Folder(); try x.put("IMG_1.nef", picture); try x.put("IMG_1.MOV", iphone)
        let s = try x.scan(); #expect(s.photos.allSatisfy { $0.sharing == 1 }); #expect(Set(s.photos.map(\.pair)).count == 2)
        let (_, r) = try x.write(["IMG_1.MOV"]); #expect(r.created == 1 && r.refused == 0)
        #expect(x.get("IMG_1.MOV.xmp") != nil && x.get("IMG_1.xmp") == nil)
        let after = try x.scan(); #expect(after.orphans.isEmpty); #expect(after.photos.first { $0.isVideo }?.xmp == "IMG_1.MOV.xmp"); #expect(after.photos.first { !$0.isVideo }?.xmp == nil)
        let (_, both) = try x.write(["IMG_1.nef", "IMG_1.MOV"]); #expect(both.created == 1 && both.same == 1); #expect(x.get("IMG_1.xmp") != nil)
    }
    /// Alone with its name, a video also finds a sidecar another program named after the whole file name.
    @Test func eitherSidecarName() throws {
        let x = try Folder(); try x.put("a.mp4", galaxy); _ = try x.write(["a.mp4"])
        try FileManager.default.moveItem(atPath: x.path + "/a.xmp", toPath: x.path + "/a.mp4.xmp")
        let s = try x.scan(); #expect(s.photos.first?.xmp == "a.mp4.xmp" && s.orphans.isEmpty)
    }
}

/// A recap edited days later has a date no other photo shares. The rest of its folder still says where it was.
@Suite struct SameFolderTests {
    private func known(_ n: Int, _ lat: Double, _ name: String?) -> [Suggest.Known] { (0..<n).map { Suggest.Known(file: "party/\(lat)-\($0).jpg", time: Clock.date("2026:03:04 19:00:00")! + Double($0), place: Place(lat, 14.5)!, name: name) } }
    @Test func almostAllAtOneSpot() throws {
        let s = try #require(Suggest.fromFolder(Suggest.gatherings(known(19, 46.05, "Hall") + known(1, 46.36, nil)), folder: "party"))
        #expect(s.name == "Hall" && s.strong && s.place.latitude == 46.05); #expect(s.why == "19 of 20 located photos in \u{201C}party\u{201D} were taken here, 2026-03-04")
        #expect(Suggest.fromFolder(Suggest.gatherings(known(19, 46.05, "Hall")), folder: nil)?.strong == false)
    }
    @Test func mixedOrTooFew() {
        #expect(Suggest.fromFolder(Suggest.gatherings(known(8, 46.05, "Hall") + known(2, 46.36, "Lake")), folder: "a") == nil)
        #expect(Suggest.fromFolder(Suggest.gatherings(known(2, 46.05, "Hall")), folder: "a") == nil); #expect(Suggest.fromFolder([], folder: "a") == nil)
    }
    @Test func theAssistantIsGivenPositionsAndDates() {
        func photo(_ f: String, _ t: String) -> Photo { var p = Photo(file: f); p.taken = t; p.zone = "+00:00"; p.utc = Clock.date(t); return p }
        let recap = photo("party/recap.mov", "2026:03:09 09:00:00"), other = photo("party/a.jpg", "2026:03:04 19:00:00")
        let text = Ask.text([], picked: [recap], all: [other, recap], clues: [], pin: nil, shown: []) { $0.file == "party/a.jpg" ? Place(46.05, 14.5, name: "Hall") : nil }
        #expect(text.contains("Other photos in the same folder, \"party\", were taken at:\n- 46.050000, 14.500000 (Hall): 1 photo, 2026:03:04 19:00"))
        #expect(text.contains("The nearest ones in time with a known position:\n- 2026:03:04 19:00: 46.050000, 14.500000 (Hall)"))
    }
}
