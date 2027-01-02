import Foundation
import Testing
@testable import GeoTagCore

@Suite struct ConfirmTests {
    private let bled = PlaceText(city: "Bled", country: "Slovenia", code: "SI")
    private func photo(_ n: String, _ lat: Double = 46.05, sidecar: Bool = false, names: PlaceText? = nil) -> Photo {
        var p = Photo(file: n); p.stamp = "1"; let f = Fix(latitude: lat, longitude: 14.5, altitude: 300, time: nil)
        p.camera = .ok(f); if sidecar { p.sidecar = .ok(f) }; p.names = names; p.state = sidecar ? .same : .camera; return p
    }
    @Test func waitsUntilTheSidecarSaysWhere() {
        #expect(photo("a").unwritten(names: false))
        #expect(photo("a", sidecar: true).unwritten(names: true) && !photo("a", sidecar: true).unwritten(names: false))
        #expect(!photo("a", sidecar: true, names: bled).unwritten(names: true))
        #expect(!Photo(file: "none").unwritten(names: true))
    }
    @Test func oneCardForEachSpot() {
        let at = ["a": Place(46.05, 14.5)!, "b": Place(46.0503, 14.5)!, "c": Place(46.37, 14.1)!]
        let rows = Suggest.spots([["a"], ["b", "c"], ["d"]], at: { at[$0] })
        #expect(rows.map(\.files) == [["a", "b"], ["c"]] && rows.allSatisfy { $0.own && $0.sure } && Set(rows.map(\.id)).count == 2)
    }
    /// The venue comes from the clue with the shortest time, near enough; two venues at one spot are two cards.
    @Test func venues() throws {
        var p = photo("a"); p.utc = Date(timeIntervalSince1970: 1000)
        func clue(_ n: String, _ from: Double, _ to: Double, _ lat: Double = 46.05) -> Clue { Clue(from: Date(timeIntervalSince1970: from), to: Date(timeIntervalSince1970: to), place: Place(lat, 14.5, name: n)!, why: n, rough: false) }
        let here = Place(46.05, 14.5)!, all = [clue("day", 0, 9000), clue("bar", 999, 1001), clue("far", 1000, 1000, 46.1), clue("later", 2000, 3000)]
        #expect(Suggest.venue(all, p, here)?.place.name == "bar")
        let rows = Suggest.spots([["a", "b"]], at: { _ in here }, venue: { $0 == "a" ? Suggest.venue(all, p, here, found: []) : nil })
        #expect(rows.map(\.name) == ["bar", "Same as camera"])
    }
    /// What the photo search named counts if it is near the camera\u{2019}s position: after an exact clue, before an approximate one unless it only guessed.
    @Test func searchedVenues() {
        var p = photo("a"); p.utc = Date(timeIntervalSince1970: 1000); let here = Place(46.05, 14.5)!
        func clue(_ rough: Bool) -> Clue { Clue(from: p.utc!, to: p.utc!, place: Place(46.05, 14.5, name: "clue")!, why: "w", rough: rough) }
        func spot(_ n: String, _ c: String, _ lat: Double = 46.051) -> ChatLine.Spot { ChatLine.Spot(place: Place(lat, 14.5, name: n)!, certainty: c, why: "sign", onMap: true) }
        func name(_ clues: [Clue], _ found: [ChatLine.Spot]) -> String? { Suggest.venue(clues, p, here, found: found).map { "\($0.name) \($0.sure)" } }
        #expect(name([clue(false)], [spot("inn", "sure")]) == "clue true")
        #expect(name([clue(true)], [spot("maybe", "guess"), spot("inn", "likely")]) == "inn true")
        #expect(name([clue(true)], [spot("maybe", "guess")]) == "clue false")
        #expect(name([], [spot("maybe", "guess")]) == "maybe false")
        #expect(name([], [spot("elsewhere", "sure", 46.06)]) == nil)
        let v = Suggest.venue([], p, here, found: [spot("inn", "likely")])!
        #expect(v.why == "AI (likely): sign" && Suggest.spots([["a"]], at: { _ in here }, venue: { _ in v })[0].name == "inn")
    }
    /// A search of one visit can name two neighbours: a photo takes one close to it, a sure one first. Spellings of one name become one.
    @Test func neighbours() {
        let p = photo("a"), here = Place(46.05, 14.5)!
        func spot(_ n: String, _ c: String, _ lat: Double) -> ChatLine.Spot { ChatLine.Spot(place: Place(lat, 14.5, name: n)!, certainty: c, why: "w", onMap: true) }
        #expect(Suggest.venue([], p, here, found: [spot("bar", "likely", 46.0507), spot("burek", "sure", 46.0501)])?.name == "burek")
        #expect(Suggest.venue([], p, here, found: [spot("bar", "likely", 46.05), spot("burek", "sure", 46.0507)])?.name == "bar")
        #expect(Suggest.venue([], p, here, found: [spot("car park", "likely", 46.05), spot("castle", "sure", 46.0505)])?.name == "castle")
        #expect(Suggest.venue([], p, here, found: [spot("guess", "guess", 46.05), spot("bar", "likely", 46.0507)])?.name == "bar")
        let rows = Suggest.spots([["a", "b"]], at: { _ in here }, venue: { .init(name: $0 == "a" ? "B-Bar" : "B Bar", why: "", sure: true) })
        #expect(rows.map(\.name) == ["B-Bar"] && rows[0].files == ["a", "b"])
    }
    /// One search for what was taken at one spot, one after the other.
    @Test func visits() {
        let at = ["a": Place(46.05, 14.5)!, "b": Place(46.0503, 14.5)!, "c": Place(46.37, 14.1)!, "d": Place(46.05, 14.5)!, "e": Place(46.05, 14.5)!]
        let t = ["a": 0.0, "b": 600, "c": 700, "d": 1400, "e": 9000].mapValues { Date(timeIntervalSince1970: $0) }
        #expect(PhotoSearch.visits([["a"], ["b"], ["c"], ["d"], ["e"], ["none"]], at: { at[$0] }, time: { t[$0] }) == [["a", "b", "d"], ["c"], ["e"]])
        #expect(PhotoSearch.venueQuestion(at["a"]!).contains(at["a"]!.coordinates))
    }
    /// Each photo keeps its own position, a pair that shares a sidecar gets the RAW's, and one undo takes it back.
    @Test func keep() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("geotag-keep-\(UUID().uuidString)/D.json"); let d = try Drafts(u)
        let all = [photo("x.jpg", 46.06), photo("x.nef", 46.05), photo("y.heic", 46.07)]
        try d.keep(all.map { ($0, bled) }, "/f"); let got = d.drafts("/f", all)
        #expect(got["x.jpg"]?.place == got["x.nef"]?.place && got["x.nef"]?.place.latitude == 46.05 && got["y.heic"]?.place.latitude == 46.07)
        #expect(got.values.allSatisfy { !$0.namesOnly && $0.text == bled && $0.place.altitude == 300 })
        try d.undo(); #expect(d.drafts("/f", all).isEmpty && !d.canUndo)
        // Once written, the camera position is settled and not doubted again.
        try d.keep([(all[2], bled)], "/f"); try d.written("/f", ["y.heic"]); #expect(d.checked("/f", all) == ["y.heic"])
    }
    /// A location set near the camera's own gets the camera's altitude; one far away does not.
    @Test func nearTheCameraTakesItsAltitude() throws {
        let b = realpath(NSTemporaryDirectory(), nil).map { p in defer { free(p) }; return String(cString: p) }! + "/geotag-alt-" + UUID().uuidString, f = b + "/photos"; defer { try? FileManager.default.removeItem(atPath: b) }
        try FileManager.default.createDirectory(atPath: f, withIntermediateDirectories: true); try Data([0x49, 0x49, 42, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0]).write(to: URL(fileURLWithPath: f + "/a.nef"))
        var s = try Scanner.run(f); s.photos[0].camera = .ok(Fix(latitude: 46.05, longitude: 14.5, altitude: 300, time: nil))
        let w = Writer(URL(fileURLWithPath: b + "/Runs")); w.faceTag = b + "/none"
        for (lat, want) in [(46.0505, 300.0), (46.06, nil)] as [(Double, Double?)] {
            let c = try #require(w.plan(s, ["a.nef": .init(place: Place(lat, 14.5)!, stamp: s.photos[0].stamp, set: Date())]).first)
            #expect(c.status == .create && c.position?.altitude == want && c.position?.latitude == lat && c.keepsAltitude == (want == nil))
        }
    }
    /// Names only, on a photo whose position is only inside it: the sidecar gets the GPS too.
    @Test func theSidecarAlwaysSaysWhere() throws {
        let b = realpath(NSTemporaryDirectory(), nil).map { p in defer { free(p) }; return String(cString: p) }! + "/geotag-cam-" + UUID().uuidString, f = b + "/photos"; defer { try? FileManager.default.removeItem(atPath: b) }
        try FileManager.default.createDirectory(atPath: f, withIntermediateDirectories: true); try Data([0x49, 0x49, 42, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0]).write(to: URL(fileURLWithPath: f + "/a.nef"))
        var s = try Scanner.run(f); s.photos[0].camera = .ok(Fix(latitude: 46.05, longitude: 14.5, altitude: 300, time: nil))
        let d = try Drafts(URL(fileURLWithPath: b + "/D.json")); try d.name([(s.photos[0], bled)], f)
        let w = Writer(URL(fileURLWithPath: b + "/Runs")); w.faceTag = b + "/none"; let p = w.plan(s, d.drafts(f, s.photos))
        #expect(p.map(\.status) == [.create] && p[0].namesOnly && p[0].position?.latitude == 46.05)
        #expect(try w.write(p, f).created == 1); let new = try #require(FileManager.default.contents(atPath: f + "/a.xmp"))
        #expect(try XMP.gps(new).fix?.altitude == 300 && XMP.gps(new).fix?.latitude == 46.05 && XMP.text(new) == bled)
    }
}
