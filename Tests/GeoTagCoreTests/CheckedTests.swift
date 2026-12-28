import Foundation
import Testing
@testable import GeoTagCore

@Suite struct CheckedTests {
    private func photo(_ f: String, _ stamp: String = "1") -> Photo { var p = Photo(file: f); p.stamp = stamp; return p }
    private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("geotag-checked-\(UUID().uuidString)/Drafts.json") }
    private let bled = Place(46.3625, 14.0936)!

    @Test func isKeptAndTiedToTheFile() throws {
        let u = temp(), a = photo("a"), b = photo("b")
        do { let d = try Drafts(u); try d.check(true, "/x", [a, b]); try d.check(false, "/x", [b]) }
        let d = try Drafts(u); #expect(d.checked("/x", [a, b]) == ["a"]); #expect(d.checked("/y", [a]).isEmpty); #expect(d.checked("/x", [photo("a", "2")]).isEmpty); #expect(d.drafts("/x", [a, b]).isEmpty)
    }
    @Test func undoGoesBackStepByStep() throws {
        let d = try Drafts(temp()), a = photo("a"), b = photo("b"), all = [a, b]
        try d.check(true, "/x", [a]); try d.set(bled, "/x", all); try d.check(true, "/x", [b])
        #expect(try d.undo()?.files == ["b"]); #expect(d.checked("/x", all) == ["a"] && d.drafts("/x", all).count == 2)
        try d.undo(); #expect(d.checked("/x", all) == ["a"] && d.drafts("/x", all).isEmpty); try d.undo(); #expect(d.checked("/x", all).isEmpty && !d.canUndo)
    }
    /// Locations saved by 0.5 and earlier still open.
    @Test func readsOlderFiles() throws {
        let u = temp(); try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"drafts":{"/x":{"a":{"place":{"latitude":46.3625,"longitude":14.0936},"set":1,"stamp":"1"}}},"recent":[],"version":1}"#.utf8).write(to: u)
        let d = try Drafts(u); #expect(d.drafts("/x", [photo("a")])["a"]?.place == bled); #expect(d.checked("/x", [photo("a")]).isEmpty)
    }
}
