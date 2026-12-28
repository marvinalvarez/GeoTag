import Foundation
import Testing
@testable import GeoTagCore

@Suite struct SuggestTests {
    private let hotel = Place(46.05707, 14.50542, name: "Hotel")!, park = Place(46.05427, 14.50655)!
    private func at(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }
    private func known(_ f: String, _ s: Double, _ p: Place) -> Suggest.Known { .init(file: f, time: at(s), place: p, name: p.name) }

    @Test func photosJustBeforeAndAfter() {
        let k = [known("a", 1000, hotel), known("b", 5000, park)]
        let s = Suggest.inTime(at(1060), at(1100), k); #expect(s.map(\.rank) == [90] && s[0].place == hotel && s[0].why == "Taken 1 min before: a")
        #expect(Suggest.inTime(at(2500), at(2500), k).count == 1); #expect(Suggest.inTime(at(20000), at(20000), k).isEmpty)
        #expect(Suggest.inTime(at(4990), at(5010), k).map(\.why) == ["Taken between them: b"])
    }
    @Test func aPhotoIsSettledOnlyByAnotherOneMomentsAway() {
        let k = [known("a", 1000, hotel), known("b", 5000, park)]
        #expect(Suggest.settled("x", at(1120), k) && Suggest.settled("x", at(880), k) && !Suggest.settled("x", at(1121), k) && !Suggest.settled("x", at(3000), k))
        #expect(!Suggest.settled("a", at(1000), k) && !Suggest.settled("x", at(1000), []))
    }
    @Test func sameSpotCountsOnceAndMore() {
        let a = Suggestion(place: hotel, name: "Hotel", why: "clue", rank: 42), b = Suggestion(place: Place(46.0571, 14.5055)!, name: "x", why: "photo", rank: 58), c = Suggestion(place: park, name: "Park", why: "ai", rank: 60)
        let m = Suggest.merge([a, b, c]); #expect(m.count == 2 && m[0].name == "Hotel" && m[0].rank == 63 && m[0].why.contains("clue") && m[0].why.contains("photo"))
    }
    @Test func oneRowPerPlaceForWhatCanBeConfirmed() {
        let here = Suggestion(place: hotel, name: "Hotel", why: "a", rank: 58), better = Suggestion(place: Place(46.0571, 14.5055)!, name: "Hotel door", why: "b", rank: 90)
        let weak = Suggestion(place: park, name: "Park", why: "c", rank: 42), there = Suggestion(place: park, name: "Park", why: "d", rank: 75)
        let ideas = ["a": here, "b": weak, "c": there, "d": better]
        let r = Suggest.review([["a"], ["b"], ["c"], ["d", "e"], ["f"]]) { ideas[$0[0]] }
        // Good rows first, then the weak idea on its own, then the one nobody knows. Every photo is in one row.
        #expect(r.map(\.files) == [["a", "d", "e"], ["c"], ["b"], ["f"]] && r.map(\.sure) == [true, true, false, false])
        #expect(r[0].name == "Hotel door" && r[0].why == "b" && r[1].name == "Park" && r[2].place == park && r[3].place == nil)
        #expect(Set(r.map(\.id)).count == 4)
    }
    @Test func onlyCloseMatchesCount() {
        #expect(Suggest.looksLike(known("a", 0, park), 0.7) == nil); #expect(Suggest.looksLike(known("a", 0, park), 0.45)?.rank == 70)
    }
    @Test func aSearchThatFoundNothingIsAskedAgainOnlyWithMoreToSay() {
        let found = ChatLine(text: "there", spots: [ChatLine.Spot(place: park, certainty: "guess", why: "", onMap: true)]), before = ChatLine(text: "?"), with = ChatLine(text: "?", known: 2)
        #expect(!PhotoSearch.again([], known: 5) && PhotoSearch.again([before], known: 0))
        #expect(!PhotoSearch.again([with], known: 2) && PhotoSearch.again([with], known: 3))
        #expect(!PhotoSearch.again([before, found], known: 9) && !PhotoSearch.again([before, with, with], known: 9))
    }
    @Test func neighboursAreNotSearchedTwice() {
        let t: [String: Date] = ["a": at(0), "b": at(60), "c": at(100), "d": at(400), "e": at(1000)]
        #expect(PhotoSearch.thin([["a"], ["b"], ["c"], ["d"], ["e"]], time: { t[$0] }, done: [at(950)]) == [["a"], ["d"]])
    }
}
