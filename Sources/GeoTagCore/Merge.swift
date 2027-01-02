import Foundation

/// Puts a position and its place names into a sidecar and leaves everything else in it as it was.
enum Merge {
    static let empty = "<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n<x:xmpmeta xmlns:x=\"adobe:ns:meta/\" x:xmptk=\"GeoTag\">\n <rdf:RDF xmlns:rdf=\"\(XMP.rdf)\">\n  <rdf:Description rdf:about=\"\"/>\n </rdf:RDF>\n</x:xmpmeta>\n<?xpacket end=\"w\"?>\n"
    /// The only properties GeoTag may touch. The last ones describe how the old position was measured, so they go when it changes.
    static let sets: Set<String> = ["GPSVersionID", "GPSLatitude", "GPSLongitude", "GPSAltitude", "GPSAltitudeRef"]
    static let drops: Set<String> = ["GPSTimeStamp", "GPSStatus", "GPSSatellites", "GPSMeasureMode", "GPSDOP", "GPSHPositioningError", "GPSProcessingMethod", "GPSDifferential"]

    /// A new position this close to the old one, in metres, and without an altitude of its own, keeps the old altitude.
    static let near = 150.0

    static func coordinate(_ v: Double, _ pos: String, _ neg: String) -> String {
        var d = Int(abs(v)), m = ((abs(v) - Double(d)) * 60 * 1e6).rounded() / 1e6; if m >= 60 { d += 1; m = 0 }
        return String(format: "%d,%.6f%@", locale: Locale(identifier: "en_US_POSIX"), d, m, v < 0 ? neg : pos)
    }

    /// The names already in the sidecar, if they say something else. Names of two places are never mixed: all of them stay or all are replaced.
    static func other(_ old: Data?, _ t: PlaceText) throws -> PlaceText? {
        guard let old else { return nil }; let have = try XMP.text(old)
        return zip(have.fields, t.fields).contains { !$0.value.isEmpty && $0.value != $1.value } ? have : nil
    }

    /// The new content, or nil if the sidecar already says this. Without a place only the names are written.
    static func merge(_ old: Data?, _ p: Place?, _ text: PlaceText? = nil, replace: Bool = false) throws -> Data? {
        let start = old ?? Data(empty.utf8), before = try XMP.gps(start); var want: [Key: String?] = [:]
        if case .bad(let w) = before { throw Problem("the sidecar has a problem: \(w)") }
        var p = p, keeps = false
        if let f = before.fix, let a = f.altitude, let n = p, n.altitude == nil, f.distance(n.fix) <= near { p?.altitude = a; keeps = true }
        if let p { if let f = before.fix, f.distance(p.fix) < 0.05, p.altitude == nil || p.altitude == f.altitude {} else { gps(p).forEach { if !keeps || !$0.hasPrefix("GPSAltitude") { want[Key(XMP.exif, $0)] = .some($1) } } } }
        let moved = !want.isEmpty; var names: PlaceText?
        if let t = text?.clean, !t.isEmpty, try replace || other(old, t) == nil {
            for (h, f) in zip(try XMP.text(start).fields, t.fields) where h.value != f.value { want[f.key] = .some(f.value.isEmpty ? nil : f.value) }; names = t
        }
        if want.isEmpty { return nil }
        let (doc, d) = try XMP.parse(start, keep: true)
        for (key, value) in want.sorted(by: { ($0.key.uri, $0.key.name) < ($1.key.uri, $1.key.name) }) { put(key, value, d) }
        var out = doc.xmlData(options: [.nodePreserveAll])
        // Foundation adds an XML declaration; keep the file's own style.
        if start.range(of: Data("<?xml ".utf8)) == nil, out.starts(with: Data("<?xml ".utf8)), let e = out.range(of: Data("?>".utf8)) { out = Data(out[e.upperBound...].drop { $0 == 10 }) }
        try verify(start, out, moved ? p : nil, names, Set(want.keys)); return out
    }
    private static func gps(_ p: Place) -> [String: String?] {
        var want: [String: String?] = Dictionary(uniqueKeysWithValues: drops.map { ($0, nil) })
        want["GPSVersionID"] = "2.3.0.0"; want["GPSLatitude"] = coordinate(p.latitude, "N", "S"); want["GPSLongitude"] = coordinate(p.longitude, "E", "W")
        // Without a known altitude the old one goes, unless merge keeps it: it belongs to the old position.
        want["GPSAltitude"] = .some(p.altitude.map { "\(Int((abs($0) * 100).rounded()))/100" }); want["GPSAltitudeRef"] = .some(p.altitude.map { $0 < 0 ? "1" : "0" })
        return want
    }
    private static func put(_ k: Key, _ value: String?, _ d: [XMLElement]) {
        let there = d.flatMap { $0.elements(forLocalName: k.name, uri: k.uri) }, attrs = d.compactMap { e in e.attribute(forLocalName: k.name, uri: k.uri).map { (e, $0) } }
        guard let value else { there.forEach { $0.detach() }; attrs.forEach { $0.1.detach() }; return }
        // Keep the first one where it is, in the form it has. Any second one goes.
        if let f = there.first { f.setChildren(nil); f.stringValue = value; there.dropFirst().forEach { $0.detach() }; attrs.forEach { $0.1.detach() } }
        else if let f = attrs.first { f.1.stringValue = value; attrs.dropFirst().forEach { $0.1.detach() } }
        else {
            var prefix = d[0].resolvePrefix(forNamespaceURI: k.uri) ?? "", new = false
            if prefix.isEmpty { let usual = [XMP.exif: "exif", XMP.photoshop: "photoshop", XMP.iptc: "Iptc4xmpCore"][k.uri]!; prefix = usual; new = true; var n = 1; while d[0].resolveNamespace(forName: prefix + ":x") != nil { prefix = "\(usual)\(n)"; n += 1 } }
            let e = XMLElement(name: prefix + ":" + k.name, uri: k.uri); if new { e.addNamespace(XMLNode.namespace(withName: prefix, stringValue: k.uri) as! XMLNode) }
            e.stringValue = value; d[0].addChild(e)
        }
    }

    static let position = Set(sets.union(drops).map { Key(XMP.exif, $0) })
    /// Reads the result again. Refuses it if the position or the names are not exactly right, or if anything outside these keys differs.
    static func verify(_ a: Data, _ b: Data, _ p: Place?, _ text: PlaceText? = nil, _ keys: Set<Key> = position) throws {
        if let text { guard try XMP.text(b) == text else { throw Problem("safety check failed: the place names would not be read back correctly") } }
        if let p { guard let f = try XMP.gps(b).fix, abs(f.latitude - p.latitude) < 1e-7, abs(f.longitude - p.longitude) < 1e-7, p.altitude.map({ w in f.altitude.map { abs($0 - w) < 0.006 } ?? false }) ?? (f.altitude == nil) else { throw Problem("safety check failed: the position would not be read back correctly") } }
        guard try facts(a, keys) == facts(b, keys) else { throw Problem("safety check failed: other metadata would have changed") }
    }
    /// Everything in the sidecar except these properties, independent of how it is spaced.
    static func facts(_ data: Data, _ keys: Set<Key> = position) throws -> [String] {
        func ours(_ n: XMLNode) -> Bool { keys.contains(Key(n.uri ?? "", n.localName ?? "")) }
        let (doc, d) = try XMP.parse(data, keep: true)
        func attributes(_ e: XMLElement, _ skip: Bool) -> String { (e.attributes ?? []).filter { !skip || !ours($0) }.map { "\($0.uri ?? "")\($0.localName ?? "")=\($0.stringValue ?? "")" }.sorted().joined(separator: ";") }
        func blank(_ n: XMLNode) -> Bool { n.kind == .text && (n.stringValue ?? "").allSatisfy(\.isWhitespace) }
        func canon(_ n: XMLNode) -> String {
            guard let e = n as? XMLElement else { return "\(n.kind.rawValue):\(n.name ?? ""):\(n.stringValue ?? "")" }
            let top = d.contains { $0 === e }, kids = (e.children ?? []).filter { !top || !ours($0) && !blank($0) }
            return "<\(e.uri ?? "")\(e.localName ?? "") \(attributes(e, top))>" + kids.map(canon).joined(separator: "|") + "</>"
        }
        let out = (doc.children ?? []).map(canon)
        return out
    }
}
