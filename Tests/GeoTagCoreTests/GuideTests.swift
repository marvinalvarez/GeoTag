import Foundation
import Testing
@testable import GeoTagCore

@Suite struct GuideTests {
    let pin = Place(46.3698241, 14.1005678)!
    func page(_ t: String, _ lat: Double, _ about: String, _ q: String, _ more: String = "") -> String { "{\"title\":\"\(t)\",\"description\":\"\(about)\",\"extract\":\"Text  about\\n\(t).\",\"coordinates\":[{\"lat\":\(lat),\"lon\":14.1}],\"pageprops\":{\"wikibase_item\":\"\(q)\"}\(more)}" }
    func reply(_ p: [String]) -> Data { Data("{\"query\":{\"pages\":[\(p.joined(separator: ","))]}}".utf8) }
    func guide(_ t: String, _ lat: Double, _ text: String) -> String { "{\"title\":\"\(t)\",\"extract\":\"About \(t)\",\"fullurl\":\"https://en.wikivoyage.org/wiki/X\",\"coordinates\":[{\"lat\":\(lat),\"lon\":14.1}],\"revisions\":[{\"slots\":{\"main\":{\"content\":\"\(text)\"}}}]}" }

    @Test func guideSightsComeFirst() throws {
        let w = reply([page("School", 46.3699, "Business school", "Q1"), page("Old Bridge", 46.371, "Bridge in Slovenia", "Q2"), page("Lake Bled", 46.364, "Lake", "Q3"), page("Grad", 46.372, "Something", "Q4")])
        let v = reply([guide("Region", 46.37, "{{see|name=x}} {{outlineregion}}"), guide("Bled", 46.38, "{{see\\n| name=Láke Bled | alt= | wikidata=\\n| content=Big}} {{do|name=The castle|wikidata=Q4|lat=1}} {{eat|name=School|wikidata=Q1}} {{usablecity|x}}")])
        let i = try Guide.read(pin, wiki: w, voyage: v)
        #expect(i.sights.map(\.title) == ["Grad", "Lake Bled", "Old Bridge", "School"]); #expect(i.sights.map(\.listed) == [true, true, false, false]); #expect(i.destination?.title == "Bled" && i.destination?.page != nil)
        #expect(i.sights[0].text == "Text about Grad." && i.sights[0].place.name == "Grad"); #expect(abs(i.sights[0].metres - 246) < 5)
    }
    @Test func onlyARoundedPositionIsSent() {
        let u = Guide.requests(pin); for x in [u.wiki, u.voyage] { let s = x.absoluteString; #expect(s.hasPrefix("https://en.wiki")); #expect(s.contains("ggscoord=46.370%7C14.101")); #expect(!s.contains("46.369") && !s.contains("14.1005")) }
    }
    @Test func emptyAndBadReplies() throws {
        #expect(try Guide.read(pin, wiki: Data("{\"batchcomplete\":true}".utf8), voyage: Data("nonsense".utf8)) == PlaceInfo(destination: nil, sights: [])); #expect(throws: (any Error).self) { try Guide.read(pin, wiki: Data("<html>".utf8), voyage: Data()) }
        #expect(try Guide.read(pin, wiki: reply(["{\"title\":\"No position\"}"]), voyage: Data()).sights.isEmpty)
    }
    @Test func onlyExpectedAddresses() {
        #expect(Guide.safe("https://thumb.wikimedia.org/a.jpg", "wikimedia.org") != nil)
        for s in ["http://thumb.wikimedia.org/a.jpg", "https://evilwikimedia.org/a", "https://wikimedia.org.evil.com/a", "file:///etc/passwd", ""] { #expect(Guide.safe(s, "wikimedia.org") == nil, "\(s)") }
    }
}
