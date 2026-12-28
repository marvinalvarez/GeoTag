import Foundation
import Testing
@testable import GeoTagCore

/// Writes in a disposable copy of a real folder: GEOTAG_COPY=FOLDER GEOTAG_RUNS=FOLDER GEOTAG_STEP=write|undo ./test.sh --filter RealCopy
/// Refuses a folder without a file named DISPOSABLE beside it.
@Suite struct RealCopy {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GEOTAG_COPY"] != nil)) func run() throws {
        let e = ProcessInfo.processInfo.environment, f = e["GEOTAG_COPY"]!; try #require(FileManager.default.fileExists(atPath: (f as NSString).deletingLastPathComponent + "/DISPOSABLE"))
        let w = Writer(URL(fileURLWithPath: e["GEOTAG_RUNS"]!)); w.faceTag = "/nonexistent"; let t = Date()
        if e["GEOTAG_STEP"] == "undo" { let r = try w.undo(w.runs().first { $0.kind == "write" }!).0; print("REAL", r.text.split(separator: "\n").prefix(12).joined(separator: " | "), Date().timeIntervalSince(t)); return }
        let s = try Scanner.run(f); var d: [String: Drafts.Draft] = [:]
        // A different place for every photo, on both sides of the equator and of Greenwich.
        for (n, p) in s.photos.enumerated() where p.state == .missing || n % 5 == 0 { d[p.file] = .init(place: Place(-80 + Double(n) * 0.2034567, -179 + Double(n) * 0.4512345, altitude: n % 3 == 0 ? Double(n) - 100.25 : nil)!, stamp: p.stamp, set: Date(), text: n % 4 == 0 ? nil : PlaceText(sub: n % 4 == 1 ? "Blejski grad \u{2013} \u{160}ent & <\(n)>" : "", city: "\u{17d}iri \(n)", state: n % 4 == 2 ? "Upper \"Carniola\"" : "", country: "Slovenia", code: "SI")) }
        let c = w.plan(s, d, replaceText: e["GEOTAG_REPLACE"] != nil), r = try w.write(c, f); print("REAL", r.text.split(separator: "\n").prefix(14).joined(separator: " | "), Date().timeIntervalSince(t))
        try JSONSerialization.data(withJSONObject: Dictionary(uniqueKeysWithValues: c.filter { $0.status != .refused }.map { ($0.sidecar, [$0.place.latitude, $0.place.longitude] + ($0.place.altitude.map { [$0] } ?? [])) })).write(to: URL(fileURLWithPath: e["GEOTAG_RUNS"]! + "/expected.json"))
        try JSONSerialization.data(withJSONObject: Dictionary(uniqueKeysWithValues: c.filter { $0.status != .refused }.map { ($0.sidecar, $0.text.map { [$0.sub, $0.city, $0.state, $0.country, $0.code] } ?? []) })).write(to: URL(fileURLWithPath: e["GEOTAG_RUNS"]! + "/names.json"))
        #expect(r.failed == 0); #expect(r.audit.contains("same as before"))
    }
}
