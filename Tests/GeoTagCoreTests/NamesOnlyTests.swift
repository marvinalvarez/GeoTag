import Foundation
import Testing
@testable import GeoTagCore

@Suite struct NamesOnlyTests {
    private let bled = PlaceText(city: "Bled", country: "Slovenia", code: "SI")
    private func side(_ body: String) -> Data { Data("<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"><rdf:RDF xmlns:rdf=\"\(XMP.rdf)\"><rdf:Description rdf:about=\"\" xmlns:exif=\"\(XMP.exif)\" xmlns:photoshop=\"\(XMP.photoshop)\">\(body)</rdf:Description></rdf:RDF></x:xmpmeta>".utf8) }
    private let gps = "<exif:GPSLatitude>46,21.750000N</exif:GPSLatitude><exif:GPSLongitude>14,5.616000E</exif:GPSLongitude><exif:GPSTimeStamp>2025-06-08T12:00:00Z</exif:GPSTimeStamp>"

    /// The position is never written, whether the sidecar has one or not.
    @Test func mergeLeavesTheGPS() throws {
        let new = try #require(try Merge.merge(nil, nil, bled)); #expect(try XMP.gps(new) == .none); #expect(try XMP.text(new) == bled); #expect(!String(decoding: new, as: UTF8.self).contains("GPS"))
        let old = side(gps), d = try #require(try Merge.merge(old, nil, bled)); #expect(try XMP.gps(d) == XMP.gps(old)); #expect(String(decoding: d, as: UTF8.self).contains("GPSTimeStamp")); #expect(try Merge.merge(d, nil, bled) == nil && Merge.merge(old, nil) == nil)
        #expect(throws: Problem.self) { try Merge.merge(side("<exif:GPSLatitude>1,1N</exif:GPSLatitude>"), nil, bled) }
    }
    @Test func wholeWay() throws {
        let b = realpath(NSTemporaryDirectory(), nil).map { p in defer { free(p) }; return String(cString: p) }! + "/geotag-only-" + UUID().uuidString, f = b + "/photos"; defer { try? FileManager.default.removeItem(atPath: b) }
        try FileManager.default.createDirectory(atPath: f, withIntermediateDirectories: true); let raw = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0]), old = side(gps), named = side(gps + "<photoshop:City>Koper</photoshop:City>")
        for n in ["a.nef", "b.nef", "c.nef", "c.jpg"] { try raw.write(to: URL(fileURLWithPath: f + "/" + n)) }; try old.write(to: URL(fileURLWithPath: f + "/a.xmp")); try old.write(to: URL(fileURLWithPath: f + "/c.xmp")); try named.write(to: URL(fileURLWithPath: f + "/b.xmp"))
        let s = try Scanner.run(f), u = URL(fileURLWithPath: b + "/D.json"); #expect(s.photos.first { $0.file == "a.nef" }?.names == nil && s.photos.first { $0.file == "b.nef" }?.names == PlaceText(city: "Koper"))
        do { let d = try Drafts(u); try d.name(s.photos.map { ($0, bled) }, f); #expect(d.recent.isEmpty && d.canUndo) }
        let d = try Drafts(u), all = d.drafts(f, s.photos); #expect(all.count == 4 && all.values.allSatisfy { $0.namesOnly && $0.text == bled })
        let w = Writer(URL(fileURLWithPath: b + "/Runs")); w.faceTag = b + "/none"; let p = w.plan(s, all); #expect(p.map(\.status) == [.update, .same, .update] && p.allSatisfy(\.namesOnly) && p[1].keepsText)
        let r = try w.write(p, f); #expect(r.updated == 2 && r.status == "completed"); let now = try Scanner.run(f); #expect(now.photos.filter { $0.names == bled }.count == 3 && now.photos.allSatisfy { $0.sidecar == s.photos[0].sidecar })
        #expect(try w.undo(r).0.undone == 2); #expect(FileManager.default.contents(atPath: f + "/a.xmp") == old)
        // One of a pair with a location, the other with names only: not written.
        var mixed = all; mixed["c.jpg"] = .init(place: Place(1, 1)!, stamp: all["c.jpg"]!.stamp, set: Date(), text: bled); #expect(w.plan(s, mixed)[2].status == .refused)
    }
    @Test func oneUndoAndNoPosition() throws {
        let d = try Drafts(FileManager.default.temporaryDirectory.appendingPathComponent("geotag-only-\(UUID().uuidString)/D.json")); var a = Photo(file: "a"), b = Photo(file: "b"); a.stamp = "1"; b.stamp = "1"; a.camera = .ok(Fix(latitude: 46, longitude: 14, altitude: 500, time: nil))
        try d.name([(a, bled), (b, bled)], "/x"); #expect(Set(d.drafts("/x", [a, b]).keys) == ["a"]); try d.undo(); #expect(d.drafts("/x", [a, b]).isEmpty && !d.canUndo)
    }
}
