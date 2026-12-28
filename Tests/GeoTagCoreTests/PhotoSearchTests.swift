import Foundation
import Testing
@testable import GeoTagCore

@Suite struct PhotoSearchTests {
    @Test func oneSearchForAGroupAndNoneTwice() {
        let p = ["a", "b", "c", "d", "e"].map { Photo(file: $0) }
        let u = PhotoSearch.units(p, [["d", "b"]], needs: { $0.file != "c" }, searched: { $0 == "e" })
        #expect(u == [["a"], ["b", "d"]])
        #expect(PhotoSearch.units(p, [["b", "d"]], needs: { _ in true }, searched: { $0 == "d" }) == [["a"], ["c"], ["e"]])
    }
    @Test func whatTheUserSaidAboutTheTripIsSent() {
        let t = Ask.text([], picked: [], all: [], clues: [], pin: nil, shown: [], trip: "Country: Slovenia.") { _ in nil }
        #expect(t.contains("Country: Slovenia.")); #expect(!Ask.text([], picked: [], all: [], clues: [], pin: nil, shown: []) { _ in nil }.contains("at the start"))
    }
    @Test func aPinCountsInsteadOfWhatWasSaidAtTheStart() {
        let t = Ask.text([], picked: [], all: [], clues: [], pin: Place(1.30, 103.84), shown: [], trip: "Country: Slovenia. Also: Party.", also: "Also: Party.", pinTown: "Singapore, Singapore") { _ in nil }
        #expect(t.contains("The GPS position of the pin is in Singapore, Singapore.")); #expect(t.contains("Also: Party.")); #expect(!t.contains("Slovenia"))
    }
    @Test func tripPlacesOnlyForTheDaysAndTheAreaOfThePhotos() throws {
        func photo(_ f: String, _ at: String?) -> Photo { var p = Photo(file: f); if let at { p.taken = at; p.zone = "+01:00"; p.utc = Clock.date(at)!.addingTimeInterval(-3600) }; return p }
        let day = try #require(Clock.date("2025:06:10 09:00:00"))
        let clues = [Clue(from: day, to: day.addingTimeInterval(3600), place: try #require(Place(46.05, 14.50, name: "Cankarjev dom")), why: "w", rough: false)]
        func ask(_ p: Photo, pin: Place? = nil) -> String { Ask.text([], picked: [p], all: [p, photo("x", "2025:06:10 09:00:00")], clues: clues, pin: pin, shown: []) { _ in nil } }
        #expect(ask(photo("near", "2025:06:11 12:00:00")).contains("Cankarjev dom"))
        #expect(!ask(photo("undated", nil)).contains("Cankarjev dom"))
        #expect(!ask(photo("earlier", "2025:06:03 12:00:00")).contains("Cankarjev dom"))
        #expect(!ask(photo("elsewhere", "2025:06:11 12:00:00"), pin: Place(1.30, 103.84)).contains("Cankarjev dom"))
    }
    @Test func theSelectedPhotosOwnTownCounts() {
        var p = Photo(file: "a"); p.taken = "2025:06:03 12:29:00"
        let t = Ask.text([], picked: [p], all: [p], clues: [], pin: nil, shown: [], trip: "Country: Slovenia.", town: { _ in "Singapore, Singapore" }) { _ in Place(1.30, 103.84) }
        #expect(t.contains("of the selected photos is in Singapore, Singapore.")); #expect(!t.contains("Slovenia"))
    }
}
