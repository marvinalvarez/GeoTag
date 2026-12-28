import Foundation
import Testing
@testable import GeoTagCore

@Suite struct GroupTests {
    private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("geotag-group-\(UUID().uuidString)/Drafts.json") }

    @Test func isMadeKeptAndUndone() throws {
        let u = temp()
        do {
            let d = try Drafts(u)
            try d.group(true, "/x", ["b", "a"]); try d.group(true, "/x", ["c", "d"]); #expect(d.groups("/x") == [["a", "b"], ["c", "d"]])
            try d.group(true, "/x", ["a", "b", "e"]); #expect(d.groups("/x") == [["c", "d"], ["a", "b", "e"]])
            try d.group(false, "/x", ["c"]); #expect(d.groups("/x") == [["a", "b", "e"]])
            try d.undo(); #expect(d.groups("/x") == [["c", "d"], ["a", "b", "e"]]); #expect(d.groups("/y").isEmpty)
        }
        #expect(try Drafts(u).groups("/x") == [["c", "d"], ["a", "b", "e"]])
    }
    @Test func membersFollowTheFirstOne() {
        let p = ["a", "b", "c", "d", "e"].map { Photo(file: $0) }
        #expect(Timeline.together(p, [["d", "b"]]).map(\.file) == ["a", "b", "d", "c", "e"]); #expect(Timeline.together(p, []).map(\.file) == ["a", "b", "c", "d", "e"])
    }
}
