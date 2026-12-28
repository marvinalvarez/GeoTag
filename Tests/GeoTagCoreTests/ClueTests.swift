import Foundation
import Testing
@testable import GeoTagCore

@Suite struct ClueTests {
    private let head = "from,to,place,latitude,longitude,approximate,why\n"
    private func photo(_ taken: String, _ zone: String?) -> Photo { var p = Photo(file: "a"); p.taken = taken; p.zone = zone; p.utc = Clock.date(taken).flatMap { d in zone.flatMap(Clock.offset).map { d.addingTimeInterval(-Double($0)) } }; return p }

    @Test func readsAndSorts() throws {
        let c = try Clue.parse("\u{FEFF}" + head + "2025-06-08T17:30:00+01:00,2025-06-08T17:40:00+01:00,Hotel,46.05,14.5,,\r\n\r\n2025-06-08T13:19:00+01:00,,\"Bakery \"\"A\"\", centre\",46.1,14.6,yes,\"Paid, 13:17\"\n")
        #expect(c.map(\.place.name) == ["Bakery \"A\", centre", "Hotel"]); #expect(c[0].rough && !c[1].rough); #expect(c[0].from == c[0].to && c[0].why == "Paid, 13:17")
    }
    /// A photo from before the camera's clock was changed still finds its clue.
    @Test func matchesByRealTime() throws {
        let c = try Clue.parse(head + "2025-06-08T13:00:00+01:00,2025-06-08T13:30:00+01:00,Bakery,46.05,14.5,,")[0]
        #expect(c.covers(photo("2025:06:08 13:19:10", "+01:00"))); #expect(c.covers(photo("2025:06:08 20:19:10", "+08:00"))); #expect(c.covers(photo("2025:06:08 13:30:00", "+01:00")))
        #expect(!c.covers(photo("2025:06:08 13:19:10", "+08:00"))); #expect(!c.covers(photo("2025:06:08 13:19:10", nil))); #expect(!c.covers(photo("2025:06:08 13:30:01", "+01:00")))
    }
    @Test(arguments: ["2025-06-08T13:00:00,,A,46,14,,", "2025-06-08T13:00:00Z,2025-06-08T12:00:00Z,A,46,14,,", "2025-06-08T13:00:00Z,,A,96,14,,", "2025-06-08T13:00:00Z,,,46,14,,", "2025-06-08T13:00:00Z,,A,46,14,maybe,", "2025-06-08T13:00:00Z,,A,46,14", "2025-06-08T13:00:00Z,,\"A,46,14,,"])
    func refuses(_ row: String) { #expect("\(#expect(throws: Problem.self) { try Clue.parse(head + row) }!)".contains("line 2")) }
    @Test func fileIsOptional() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("none-\(UUID().uuidString)/Clues.csv"); #expect(try Clue.read(u).isEmpty); #expect(throws: Problem.self) { try Clue.parse("") }
    }
}
