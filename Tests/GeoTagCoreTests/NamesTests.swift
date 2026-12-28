import Foundation
import Testing
@testable import GeoTagCore

@Suite struct NamesTests {
    private let bled = Place(46.3625, 14.0936)!, piran = Place(45.528, 13.5683)!
    private let castle = PlaceText(sub: "Blejski grad – Šent & <1>", city: "Bled", state: "Upper \"Carniola\"", country: "Slovenia", code: "SI"), town = PlaceText(city: "Piran", country: "Slovenia")
    private func side(_ body: String, _ attrs: String = "") -> Data { Data("<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"\(XMP.rdf)\"><rdf:Description rdf:about=\"\" xmlns:photoshop=\"\(XMP.photoshop)\" xmlns:c=\"\(XMP.iptc)\" xmlns:xmp=\"http://ns.adobe.com/xap/1.0/\" xmp:Rating=\"4\" \(attrs)>\(body)<photoshop:Credit>Me</photoshop:Credit></rdf:Description></rdf:RDF></x:xmpmeta>".utf8) }
    private func str(_ d: Data) -> String { String(decoding: d, as: UTF8.self) }

    @Test func newAndEmptySidecars() throws {
        for old in [nil, side("")] { for t in [castle, town] {
            let d = try #require(try Merge.merge(old, bled, t)); #expect(try XMP.text(d) == t); #expect(try XMP.gps(d).fix != nil); #expect(try Merge.merge(d, bled, t) == nil); #expect(str(d).contains("CountryCode") == !t.code.isEmpty)
            if old != nil { #expect(str(d).contains("<photoshop:Credit>Me<") && str(d).contains("Rating=\"4\"")) }
        } }
        #expect(!str(try #require(try Merge.merge(nil, bled))).contains("photoshop"))
    }
    /// Names that are there stay unless the user says otherwise, and are never mixed with new ones.
    @Test func otherNamesStay() throws {
        for old in [side("<photoshop:City>Ljubljana</photoshop:City><c:Location>Old</c:Location>"), side("", "photoshop:City=\"Ljubljana\" c:Location=\"Old\"")] {
            let kept = try #require(try Merge.merge(old, piran, town)); #expect(try XMP.text(kept) == PlaceText(sub: "Old", city: "Ljubljana")); #expect(try Merge.other(old, town) != nil); #expect(try XMP.gps(kept).fix != nil)
            let new = try #require(try Merge.merge(old, piran, town, replace: true)); #expect(try XMP.text(new) == town); #expect(!str(new).contains("Old") && !str(new).contains("Ljubljana") && str(new).contains("Credit")); #expect(try Merge.merge(new, piran, town, replace: true) == nil)
            #expect(str(new).contains("photoshop:City=\"Piran\"") == str(old).contains("photoshop:City=\""))
        }
        // The same names, only fewer: the rest is filled in.
        let part = side("<photoshop:City>Bled</photoshop:City>"); #expect(try Merge.other(part, castle) == nil); #expect(try XMP.text(try #require(try Merge.merge(part, bled, castle))) == castle)
    }
    /// Adding names to a sidecar that has the position already leaves every GPS property alone.
    @Test func namesOnly() throws {
        let e = "xmlns:exif=\"\(XMP.exif)\"", old = side("<exif:GPSLatitude \(e)>46,21.750000N</exif:GPSLatitude><exif:GPSLongitude \(e)>14,5.616000E</exif:GPSLongitude><exif:GPSAltitude \(e)>500/1</exif:GPSAltitude><exif:GPSTimeStamp \(e)>2025-06-08T12:00:00Z</exif:GPSTimeStamp>")
        #expect(try Merge.merge(old, bled) == nil); let d = try #require(try Merge.merge(old, bled, town)); #expect(str(d).contains("GPSTimeStamp") && str(d).contains("500/1")); #expect(try XMP.text(d) == town)
    }
    @Test func unusualFormsAndDamage() throws {
        let odd = side("<photoshop:City><rdf:Alt><rdf:li>Bled</rdf:li></rdf:Alt></photoshop:City>"), twice = side("<photoshop:City>A</photoshop:City><photoshop:City>B</photoshop:City>")
        for s in [odd, twice] { for r in [false, true] { #expect(throws: Problem.self) { try Merge.merge(s, bled, town, replace: r) } }; #expect(try Merge.merge(s, bled) != nil) }
        let d = try #require(try Merge.merge(side(""), bled, town)), keys = Merge.position.union(town.fields.map(\.key)); try Merge.verify(side(""), d, bled, town, keys)
        for (a, b) in [("Piran", "Koper"), ("Me<", "You<"), ("Rating=\"4\"", "Rating=\"5\"")] { #expect(throws: Problem.self, "\(a)") { try Merge.verify(side(""), Data(str(d).replacingOccurrences(of: a, with: b).utf8), bled, town, keys) } }
    }
    @Test func knowsCaptureOne() throws {
        #expect(try XMP.fromCaptureOne(side("<xmp:CreatorTool>Capture One Macintosh</xmp:CreatorTool>"))); #expect(try XMP.fromCaptureOne(side("", "xmp:CreatorTool=\"Capture One 16\""))); #expect(try !XMP.fromCaptureOne(side("<xmp:CreatorTool>Z f</xmp:CreatorTool>")))
        for (t, w) in [("XMP Core 5.5.0", true), ("Adobe XMP Core 7.0", false), ("FaceTag", false)] { #expect(try XMP.fromCaptureOne(Data(str(side("")).replacingOccurrences(of: "<x:xmpmeta ", with: "<x:xmpmeta x:xmptk=\"\(t)\" ").utf8)) == w, "\(t)") }
    }
    @Test func cleaning() throws {
        #expect(PlaceText(sub: "  a\nb\u{0}\u{7}  c ", code: " si ").clean == PlaceText(sub: "a b c", code: "SI")); #expect(PlaceText(city: " \n").clean.isEmpty); #expect(castle.line == "Blejski grad – Šent & <1>, Bled, Upper \"Carniola\", Slovenia"); #expect(PlaceText(code: "SI").line == "SI")
        #expect(try XMP.text(try #require(try Merge.merge(nil, bled, PlaceText(city: "a\u{1}\u{FFFF}b")))).city == "a b")
    }
    @Test func draftsPlanAndUndo() throws {
        let b = realpath(NSTemporaryDirectory(), nil).map { p in defer { free(p) }; return String(cString: p) }! + "/geotag-names-" + UUID().uuidString, f = b + "/photos"; defer { try? FileManager.default.removeItem(atPath: b) }
        try FileManager.default.createDirectory(atPath: f, withIntermediateDirectories: true); let raw = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0]), old = side("<photoshop:City>Ljubljana</photoshop:City>")
        for n in ["a.nef", "b.nef", "c.nef", "c.jpg"] { try raw.write(to: URL(fileURLWithPath: f + "/" + n)) }; try old.write(to: URL(fileURLWithPath: f + "/b.xmp"))
        let s = try Scanner.run(f); let u = URL(fileURLWithPath: b + "/D.json")
        do { let d = try Drafts(u); try d.set(piran, f, s.photos, names: town); try d.set(piran, f, s.photos.filter { $0.file == "c.jpg" }, names: PlaceText(city: "  ")) }
        let d = try Drafts(u), all = d.drafts(f, s.photos); #expect(all["a.nef"]?.text == town && all["c.jpg"]?.text == nil)
        let w = Writer(URL(fileURLWithPath: b + "/Runs")); w.faceTag = b + "/none"; let p = w.plan(s, all); #expect(p.map(\.status) == [.create, .update, .refused]); #expect(p[1].keepsText && p[1].note.contains("Ljubljana"))
        let r = try w.write(w.plan(s, all, replaceText: true), f); #expect(r.created == 1 && r.updated == 1); #expect(try XMP.text(Data(contentsOf: URL(fileURLWithPath: f + "/b.xmp"))) == town)
        let (x, back) = try w.undo(r); #expect(x.undone == 2 && back["a.nef"]?.text == town); #expect(try Data(contentsOf: URL(fileURLWithPath: f + "/b.xmp")) == old)
    }
}
