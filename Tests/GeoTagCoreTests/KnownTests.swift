import Foundation
import Testing
@testable import GeoTagCore

@Suite struct KnownTests {
    private let pin = Place(46.0542712, 14.5065481)!
    private let items = Data(#"{"entities":{"Q1":{"labels":{"en":{"value":"Castle Hill"}},"sitelinks":{"enwiki":{"title":"Castle Hill"}}},"Q2":{"labels":{"sl":{"value":"Miklošičev park"},"en":{"value":"Miklošič Park"}},"descriptions":{"en":{"value":"urban park"}},"aliases":{},"sitelinks":{"slwiki":{"title":"Slovenski trg, Ljubljana"},"dewiki":{"title":"X"}}},"Q3":{"labels":{"en":{"value":"Dragon Bridge"}},"aliases":{"sl":[{"value":"Zmajski most"}]},"sitelinks":{"enwiki":{"title":"Dragon Bridge (Ljubljana)"},"slwiki":{"title":"Zmajski most"}}}}}"#.utf8)

    @Test func findsTheSamePlaceOnly() throws {
        let o = ["Q1", "Q2", "Q3"], a = try #require(try Guide.item("Miklosicev Park", items, order: o)), b = try #require(try Guide.item("Zmajski most", items, order: o))
        #expect(a.about == "urban park" && a.wiki == "sl" && a.title == "Slovenski trg, Ljubljana"); #expect(b.wiki == "en" && b.title == "Dragon Bridge (Ljubljana)")
        #expect(try Guide.item("Castle", items, order: o) == nil); #expect(try Guide.item("Parkirna hiša Kozolec", items, order: o) == nil)
    }
    @Test func sendsWordsAndARoundedPosition() {
        for u in [Guide.itemsRequest("Bar \"X\" insource:/a/ | b", pin), Guide.picturesRequest("Bar \"X\" insource:/a/ | b", pin, km: 0.5)] {
            let s = u.absoluteString.removingPercentEncoding!; #expect(s.contains("Bar X insource a b nearcoord:")); #expect(s.contains("m,46.054,14.507")); #expect(!s.contains("46.0542"))
        }
    }
    @Test func aBusyAnswerIsNotNothingFound() throws {
        #expect(throws: (any Error).self) { try Guide.checked(Data(#"{"error":{"code":"cirrussearch-too-busy-error","info":"x"}}"#.utf8)) }
        let ok = Data(#"{"batchcomplete":true}"#.utf8); #expect(try Guide.checked(ok) == ok)
    }
    @Test func findsTheAlbumOfAPlace() {
        let d = Data(#"{"entities":{"Q2":{"claims":{"P18":[{"mainsnak":{"datavalue":{"value":"Park (3).JPG"}}}],"P373":[{"mainsnak":{"datavalue":{"value":"A|B"}}},{"mainsnak":{"datavalue":{"value":"Park"}}}],"P625":[{"mainsnak":{"datavalue":{"value":{"latitude":46}}}},{"mainsnak":{}}]}}}}"#.utf8)
        let a = Guide.album(d, "Q2"); #expect(a.lead == "Park (3).JPG" && a.category == "Park"); #expect(Guide.album(d) == a); #expect(Guide.album(d, "Q9") == Known.Album())
    }
    @Test func readsPictures() throws {
        func page(_ n: Int, _ mime: String, _ host: String) -> String { #"{"title":"File:P\#(n).jpg","index":\#(n),"imageinfo":[{"thumburl":"https://\#(host)/a/500px-P\#(n).jpg","descriptionurl":"https://commons.wikimedia.org/wiki/File:P\#(n).jpg","mime":"\#(mime)","extmetadata":{"Artist":{"value":"<a href=\"x\">A &amp; B</a>"},"LicenseShortName":{"value":"CC BY 2.0"}}}]}"# }
        let d = Data("{\"query\":{\"pages\":[\(page(3, "image/jpeg", "thumb.wikimedia.org")),\(page(1, "image/jpeg", "thumb.wikimedia.org")),\(page(2, "application/pdf", "thumb.wikimedia.org")),\(page(4, "image/jpeg", "evil.org"))]}}".utf8), p = try Guide.pictures(d)
        #expect(p.map(\.title) == ["P1", "P3"]); #expect(p[0].credit == "A & B, CC BY 2.0"); #expect(p[0].large.absoluteString.hasSuffix("/1280px-P1.jpg")); #expect(try Guide.pictures(Data("{\"batchcomplete\":true}".utf8)).isEmpty)
    }
}
