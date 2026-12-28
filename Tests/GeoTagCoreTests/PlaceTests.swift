import Foundation
import Testing
@testable import GeoTagCore

private func photo(_ f: String, _ taken: String? = nil, zone: String? = "+01:00", stamp: String = "1") -> Photo { var p = Photo(file: f); p.taken = taken; p.zone = zone; p.stamp = stamp; p.utc = taken.flatMap(Clock.date).flatMap { d in zone.flatMap(Clock.offset).map { d.addingTimeInterval(-Double($0)) } }; return p }
private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("geotag-drafts-\(UUID().uuidString)/Drafts.json") }

@Suite struct PlaceTests {
    @Test(arguments: [("46.05403, 14.50500", 46.05403, 14.505), ("-33.85678 151.2153", -33.85678, 151.2153), ("(46.3625,14.0936)", 46.3625, 14.0936), ("0, 0", 0, 0),
        ("46°21'45\"N 14°05'36.96\"E", 46.3625, 14.0936), ("33°51′24.408″S, 151°12′55.08″E", -33.85678, 151.2153), ("46.3625° N, 14.0936° W", 46.3625, -14.0936), ("46° 21.75' N 14° 5.616' E", 46.3625, 14.0936),
        ("https://www.google.com/maps/place/Bled+Castle/@46.36,14.08,17z/data=!3m1!4b1!4m6!3m5!1s0x47!8m2!3d46.3625!4d14.0936!16s", 46.3625, 14.0936), ("https://www.google.com/maps/@46.3625,14.0936,15z", 46.3625, 14.0936),
        ("https://www.google.com/maps/search/?api=1&query=46.3625%2C14.0936", 46.3625, 14.0936), ("https://maps.google.com/?q=46.3625,14.0936", 46.3625, 14.0936), ("https://maps.apple.com/?ll=46.3625,14.0936&q=Bled", 46.3625, 14.0936), ("https://www.google.com/maps/search/46.3625,+14.0936", 46.3625, 14.0936)])
    func reads(_ s: String, _ lat: Double, _ lon: Double) throws { let p = try #require(Place.parse(s), "\(s)"); #expect(abs(p.latitude - lat) < 1e-6 && abs(p.longitude - lon) < 1e-6, "\(s): \(p)") }
    @Test(arguments: ["", "46.05", "Bled", "91, 14", "46, 181", "46,05, 14,50", "46,05 14,50", "46°61'N 14°E", "14°E 46°N", "https://maps.app.goo.gl/abc123", "https://www.google.com/maps?q=Bled", "46.05, 14.50, 300"])
    func refuses(_ s: String) { #expect(Place.parse(s) == nil, "\(s)") }
}

@Suite struct TimelineTests {
    /// A camera can still be on its home time zone after a flight: the real time decides the order.
    @Test func realTimeDecidesTheOrder() {
        let p = [photo("later", "2025:06:08 13:21:25"), photo("first", "2025:06:08 19:44:00", zone: "+08:00"), photo("second", "2025:06:08 20:19:10", zone: "+08:00"), photo("evening", "2025:06:08 19:50:00"), photo("plain", "2025:06:08 13:25:00", zone: nil)]
        #expect(Timeline.sorted(p).map(\.file) == ["first", "second", "later", "plain", "evening"])
    }
    @Test func photosWithoutATimeComeLast() {
        let p = [photo("e"), photo("b", "2025:06:09 00:10:00"), photo("a", "2025:06:08 19:20:00")]
        #expect(Timeline.sorted(p).map(\.file) == ["a", "b", "e"]); #expect(Timeline.sorted([]).isEmpty)
    }
}

@Suite struct DraftTests {
    let bled = Place(46.3625, 14.0936, name: "Bled")!, piran = Place(45.528, 13.5683)!
    @Test func savesUndoesAndRemembers() throws {
        let u = temp(), a = photo("a"), b = photo("b"), all = [a, b]
        do {
            let d = try Drafts(u); try d.set(bled, "/x", all); try d.set(piran, "/x", [a]); #expect(d.drafts("/x", all).mapValues(\.place) == ["a": piran, "b": bled]); #expect(d.recent == [piran, bled])
            #expect(try d.undo()?.files == ["a"]); #expect(d.drafts("/x", all).mapValues(\.place) == ["a": bled, "b": bled]); #expect(d.recent == [bled])
            try d.set(nil, "/x", [b]); #expect(d.drafts("/x", all).count == 1); try d.undo(); #expect(d.drafts("/x", all).count == 2); #expect(d.drafts("/y", all).isEmpty)
            #expect(throws: Problem.self) { try Drafts(u) }        // a second window
        }
        let d = try Drafts(u); #expect(d.drafts("/x", all).count == 2 && !d.canUndo); try d.set(nil, "/x", all); #expect(d.drafts("/x", all).isEmpty); #expect(try d.undo() != nil); #expect(try d.undo() == nil)
    }
    /// The mistake FaceTag once had: what was decided for one photo must not pass to another that takes its name.
    @Test func replacedPhotoLosesItsDraft() throws {
        let d = try Drafts(temp()); try d.set(bled, "/x", [photo("a")]); let new = photo("a", stamp: "2"); #expect(d.drafts("/x", [new]).isEmpty); #expect(d.outdated("/x", [new]) == ["a"]); #expect(d.outdated("/x", [photo("a")]).isEmpty)
        try d.set(bled, "/x", [photo("z", stamp: "")]); #expect(d.drafts("/x", [photo("z", stamp: "")]).isEmpty)      // unreadable photo
    }
    @Test func damagedFileIsKept() throws {
        let u = temp(); try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        for s in ["{", "{\"version\":2,\"drafts\":{},\"recent\":[]}"] { try Data(s.utf8).write(to: u); #expect(throws: Problem.self) { try Drafts(u) }; #expect(try String(contentsOf: u, encoding: .utf8) == s) }
    }
    @Test func failedSaveChangesNothing() throws {
        let u = temp(), d = try Drafts(u), a = photo("a"), dir = u.deletingLastPathComponent().path; try d.set(bled, "/x", [a]); chmod(dir, 0o500); defer { chmod(dir, 0o700) }
        #expect(throws: Problem.self) { try d.set(piran, "/x", [a]) }; #expect(d.drafts("/x", [a])["a"]?.place == bled); #expect(throws: Problem.self) { try d.undo() }; #expect(d.canUndo && d.drafts("/x", [a]).count == 1)
    }
}
