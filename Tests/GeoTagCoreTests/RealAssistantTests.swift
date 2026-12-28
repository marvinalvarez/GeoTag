import Foundation
import Testing
@testable import GeoTagCore

/// Asks a real tool one harmless question, and counts towards the user's plan: GEOTAG_ASK=codex ./test.sh --filter RealAssistant
@Suite struct RealAssistantTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GEOTAG_ASK"] != nil)) func answers() async throws {
        let a: Assistant = ProcessInfo.processInfo.environment["GEOTAG_ASK"] == "codex" ? .codex : .claude, tool = try #require(a.find())
        let r = try await a.ask(tool, Ask.text([.init(mine: true, text: "Which bridge in Ljubljana has dragon statues? Search the web for its coordinates.")], picked: [], all: [], clues: [], pin: nil, shown: []) { _ in nil })
        print(a.rawValue, tool.path, r); let p = try #require(r.places.first?.place); #expect(p.distance(Place(46.05196, 14.51041)!) < 300)
    }
}
