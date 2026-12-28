import Foundation
import Testing
@testable import GeoTagCore

@Suite struct ChatsTests {
    private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("geotag-chats-\(UUID().uuidString)/Chats.json") }

    @Test func eachPhotoHasItsOwnAndItIsKept() throws {
        let u = temp(); var c = try Chats(u)
        let spot = ChatLine.Spot(place: Place(46.05, 14.5, name: "Ljubljana")!, certainty: "likely", why: "w", onMap: true)
        try c.add(ChatLine(mine: true, text: "one"), "/x", ["a", "b"]); try c.add(ChatLine(text: "two", spots: [spot]), "/x", ["a"])
        let again = try Chats(u)
        #expect(again.lines("/x", "a").map(\.text) == ["one", "two"]); #expect(again.lines("/x", "a")[1].spots == [spot]); #expect(again.lines("/x", "b").map(\.text) == ["one"])
        #expect(!again.has("/x", "c") && !again.has("/y", "a")); #expect(again.lines("/x", "a") == c.lines("/x", "a"))
    }
    @Test func aLaterAnswerDoesNotHideWhatTheSearchFound() throws {
        let found = ChatLine.Spot(place: Place(46.05, 14.5, name: "Found")!, certainty: "likely", why: "w", onMap: true), told = ChatLine.Spot(place: Place(50.04, 8.57, name: "Told")!, certainty: "guess", why: "w", onMap: true)
        var c = Chats(); try c.add(ChatLine(text: "search", spots: [found], note: "\(PhotoSearch.mark) by Codex"), "/x", ["a"])
        #expect(c.places("/x", "a").latest == [found] && c.places("/x", "a").searched.isEmpty)
        try c.add(ChatLine(text: "no place"), "/x", ["a"]); try c.add(ChatLine(text: "answer", spots: [told], note: "Codex"), "/x", ["a"])
        #expect(c.places("/x", "a").latest == [told] && c.places("/x", "a").searched == [found])
        let s = Suggest.merge(Suggest.fromChat(c.places("/x", "a"), nearby: false)); #expect(s.map(\.name) == ["Found", "Told"] && s[0].why.hasPrefix("Photo search (likely)"))
        #expect(c.places("/x", "b").latest.isEmpty)
    }
    @Test func startingOverKeepsWhatWasSaid() throws {
        var c = Chats(); try c.restart("/x", ["a"]); #expect(!c.has("/x", "a"))
        try c.add(ChatLine(mine: true, text: "old"), "/x", ["a"]); try c.restart("/x", ["a"]); try c.restart("/x", ["a"])
        #expect(c.lines("/x", "a").count == 2 && c.current("/x", "a").isEmpty)
        try c.add(ChatLine(mine: true, text: "new"), "/x", ["a"]); #expect(c.current("/x", "a").map(\.text) == ["new"]); #expect(c.lines("/x", "a").count == 3)
    }
    @Test func aGroupGetsOneChatOfAllThatWasSaid() throws {
        var c = Chats(); var a = ChatLine(text: "about a"), b = ChatLine(text: "about b"), both = ChatLine(text: "about both")
        a.date = Date(timeIntervalSince1970: 1); b.date = Date(timeIntervalSince1970: 2); both.date = Date(timeIntervalSince1970: 3)
        try c.add(b, "/x", ["b"]); try c.add(a, "/x", ["a"]); try c.add(both, "/x", ["a", "b"]); try c.merge("/x", ["a", "b", "c"])
        for p in ["a", "b", "c"] { #expect(c.lines("/x", p).map(\.text) == ["about a", "about b", "about both"]) }
    }
    @Test func aDamagedFileIsNotWrittenOver() throws {
        let u = temp(); try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try Data("{broken".utf8).write(to: u)
        #expect(throws: Problem.self) { try Chats(u) }; #expect(try String(contentsOf: u, encoding: .utf8) == "{broken")
    }
}
