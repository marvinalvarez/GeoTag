import Foundation
import Testing
@testable import GeoTagCore

@Suite struct AssistantTests {
    private let good = #"{"reply":" On the bridge. ","places":[{"name":"Zmajski\nmost","latitude":46.05196,"longitude":14.51041,"certainty":"sure","why":"dragons"},{"name":"x","latitude":99,"longitude":14,"certainty":"sure","why":""},{"name":"zero","latitude":0,"longitude":0,"certainty":"sure","why":""},{"name":"odd","latitude":46,"longitude":14,"certainty":"100%","why":""}]}"#
    private func tool(_ body: String) throws -> URL { let u = FileManager.default.temporaryDirectory.appendingPathComponent("geotag-tool-\(UUID().uuidString)"); try Data("#!/bin/bash\n\(body)\n".utf8).write(to: u); chmod(u.path, 0o700); return u }
    private func photo(_ f: String, _ t: String, _ zone: String = "+01:00") -> Photo { var p = Photo(file: f); p.taken = t; p.zone = zone; p.utc = Clock.date(t)!.addingTimeInterval(-Double(Clock.offset(zone)!)); return p }

    @Test func readsBothTools() throws {
        let s = String(data: try JSONSerialization.data(withJSONObject: good, options: .fragmentsAllowed), encoding: .utf8)!
        let c = try Assistant.claude.read(Data("{\"type\":\"system\"}\nnoise\n{\"type\":\"result\",\"is_error\":false,\"structured_output\":\(good)}\n".utf8), ""), x = try Assistant.codex.read(Data("{\"type\":\"item.completed\",\"item\":{\"type\":\"reasoning\",\"text\":\"hm\"}}\n{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\",\"text\":\(s)}}\n".utf8), "")
        #expect(c == x); #expect(c.reply == "On the bridge."); #expect(c.places.map(\.place.name) == ["Zmajski most", "odd"]); #expect(c.places.map(\.certainty) == ["sure", "guess"])
    }
    @Test func passesOnTheReason() {
        func why(_ a: Assistant, _ out: String, _ err: String = "") -> String { do { _ = try a.read(Data(out.utf8), err); return "" } catch { return "\(error)" } }
        #expect(why(.codex, #"{"type":"turn.failed","error":{"message":"You’ve hit your usage limit."}}"#) == "Codex: You’ve hit your usage limit."); #expect(why(.claude, #"{"type":"result","is_error":true,"result":"Not logged in"}"#) == "Claude: Not logged in")
        #expect(why(.codex, "", "a\nUnknown feature flag: x") == "Codex: Unknown feature flag: x"); #expect(why(.claude, "") == "Claude: no answer"); #expect(why(.claude, #"{"type":"result","is_error":false,"result":"hello"}"#).contains("could not be read"))
    }
    /// Neither tool may get files, commands or the user's own connections.
    @Test func toolsAreLocked() {
        let c = Assistant.claude.arguments("/d", []), x = Assistant.codex.arguments("/d", ["/d/photo1.jpg"])
        #expect(c[c.firstIndex(of: "--tools")! + 1] == "WebSearch"); for f in ["--restricted", "--safe-mode", "--strict-mcp-config", "--no-session-persistence"] { #expect(c.contains(f)) }
        for f in ["--ephemeral", "--ignore-user-config", "read-only", "shell_tool", "unified_exec", "apps", "plugins", "computer_use"] { #expect(x.contains(f)) }; #expect(x.suffix(3) == ["-i", "/d/photo1.jpg", "-"])
    }
    @Test func runsAndCleansUp() async throws {
        let mark = FileManager.default.temporaryDirectory.appendingPathComponent("geotag-seen-\(UUID().uuidString)").path
        let t = try tool("pwd > '\(mark)'; ls -A | wc -l >> '\(mark)'; env | grep -c SECRET >> '\(mark)'; cat > /dev/null; echo '{\"type\":\"result\",\"is_error\":false,\"structured_output\":{\"reply\":\"ok\",\"places\":[]}}'"); setenv("GEOTAG_SECRET", "1", 1)
        #expect(try await Assistant.claude.ask(t, "hi", images: [Data(count: 300_000)]).reply == "ok")
        let l = try String(contentsOfFile: mark, encoding: .utf8).split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }; #expect(l[1] == "0" && l[2] == "0"); #expect(!FileManager.default.fileExists(atPath: l[0]))
    }
    @Test func stopsWhenAskedOrLate() async throws {
        let t = try tool("exec sleep 30"), start = Date(); await #expect(throws: Problem.self) { try await Assistant.codex.ask(t, "hi", limit: 0.5) }
        let k = Task { try await Assistant.claude.ask(t, "hi") }; try await Task.sleep(for: .milliseconds(400)); k.cancel(); await #expect(throws: CancellationError.self) { try await k.value }; #expect(Date().timeIntervalSince(start) < 10)
    }
    @Test func tellsWhatIsKnown() throws {
        let a = photo("in/a.NEF", "2025:06:11 15:37:42"), b = photo("b.NEF", "2025:06:11 22:40:00", "+08:00"), far = photo("far.NEF", "2025:06:10 12:00:00"), all = [a, b, far]
        let c = try Clue.parse("from,to,place,latitude,longitude,approximate,why\n2025-06-11T15:40:43+01:00,2025-06-11T15:41:11+01:00,Krekov trg,46.05036,14.51059,yes,Receipt\n2025-06-12T09:00:00+01:00,,Bled,46.3,14.1,,Card payment\n2025-04-01T10:00:00+01:00,,Piran,45.5,13.6,,")
        let s = Ask.text([.init(mine: false, text: "Which one?"), .init(mine: true, text: "The bridge")], picked: [a], all: all, clues: c, pin: nil, shown: [a]) { $0.file == "a" ? nil : Place(46.5, 14.5, name: $0.file) }
        #expect(s.contains("- a.NEF, 2025:06:11 15:37")); #expect(s.contains("2025:06:11 15:40: 46.500000, 14.500000 (b.NEF)")); #expect(!s.contains("far.NEF")); #expect(s.contains("Krekov trg), approximate. Receipt")); // Another day of the trip: the place is named, without why it is known. Another trip\u{2019}s is not.
        #expect(s.contains("- 46.300000, 14.100000 (Bled): 2025:06:12")); #expect(!s.contains("Card payment")); #expect(!s.contains("Piran")); #expect(s.hasSuffix("You: Which one?\nUser: The bridge"))
    }
    @Test func namesAndSamples() {
        #expect(Answer.same("Zmajski Most", "zmajski most (Dragon Bridge)")); #expect(Answer.same("Leskovacki dvor", "Leskovački dvor")); #expect(!Answer.same("Velika Zaka", "Zaka-Šport hotel")); #expect(!Answer.same("", "x"))
        let p = (0..<82).map { Photo(file: "\($0)") }; #expect(Ask.sample(p).map(\.file) == ["0", "20", "40", "60", "81"]); #expect(Ask.sample(Array(p.prefix(3))).count == 3)
    }
}
