import Foundation

/// One property in a sidecar.
struct Key: Hashable { let uri: String, name: String; init(_ u: String, _ n: String) { uri = u; name = n } }

/// Reads GPS and place names from XMP.
enum XMP {
    static let rdf = "http://www.w3.org/1999/02/22-rdf-syntax-ns#", exif = "http://ns.adobe.com/exif/1.0/"
    static let photoshop = "http://ns.adobe.com/photoshop/1.0/", iptc = "http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/"

    /// Checks that this is a sidecar for one photo and returns its description elements.
    static func parse(_ data: Data, keep: Bool = false) throws -> (XMLDocument, [XMLElement]) {
        guard data.count < 20_000_000 else { throw Problem("unusually large") }
        // XML without entities or outside references only.
        guard data.range(of: Data("<!DOCTYPE".utf8)) == nil, data.range(of: Data("<!ENTITY".utf8)) == nil else { throw Problem("contains a DTD") }
        let doc: XMLDocument
        do { doc = try XMLDocument(data: data, options: keep ? [.nodePreserveAll, .nodeLoadExternalEntitiesNever] : [.nodeLoadExternalEntitiesNever]) } catch { throw Problem("not valid XML") }
        guard let root = doc.rootElement() else { throw Problem("empty") }
        let r = root.localName == "RDF" && root.uri == rdf ? root : root.elements(forLocalName: "RDF", uri: rdf).first
        let d = r?.elements(forLocalName: "Description", uri: rdf) ?? []
        guard !d.isEmpty else { throw Problem("no metadata description") }
        guard Set(d.map { $0.attribute(forLocalName: "about", uri: rdf)?.stringValue ?? "" }).count == 1 else { throw Problem("describes more than one item") }
        return (doc, d)
    }

    /// Capture One 16.9 names its toolkit "XMP Core 5.5.0" and often keeps the camera's name as the creator. Adobe's says "Adobe XMP Core".
    static func fromCaptureOne(_ data: Data) throws -> Bool {
        let xmp = "http://ns.adobe.com/xap/1.0/", (doc, d) = try parse(data)
        if doc.rootElement()?.attribute(forLocalName: "xmptk", uri: "adobe:ns:meta/")?.stringValue?.hasPrefix("XMP Core") == true { return true }
        return d.contains { d in (d.elements(forLocalName: "CreatorTool", uri: xmp).map { $0.stringValue ?? "" } + [d.attribute(forLocalName: "CreatorTool", uri: xmp)?.stringValue ?? ""]).contains { $0.contains("Capture One") } }
    }

    /// The place names in a sidecar. Refuses a form that GeoTag would not know how to replace.
    static func text(_ data: Data) throws -> PlaceText {
        let (_, d) = try parse(data)
        let v = try PlaceText().fields.map { f -> String in
            let e = d.flatMap { $0.elements(forLocalName: f.key.name, uri: f.key.uri) }
            guard !e.contains(where: { ($0.children ?? []).contains { $0.kind == .element } }) else { throw Problem("\(f.key.name) has an unusual form in the sidecar") }
            let all = Set((e.map { $0.stringValue ?? "" } + d.compactMap { $0.attribute(forLocalName: f.key.name, uri: f.key.uri)?.stringValue }).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            guard all.count < 2 else { throw Problem("\(f.key.name) is there twice with different values") }
            return all.first ?? ""
        }
        return PlaceText(sub: v[0], city: v[1], state: v[2], country: v[3], code: v[4])
    }

    static func gps(_ data: Data) throws -> Reading {
        let (_, d) = try parse(data)
        /// A simple property, written as an element or as an attribute.
        func value(_ n: String) throws -> String? {
            let v = Set(d.flatMap { e in e.elements(forLocalName: n, uri: exif).map { $0.stringValue ?? "" } + [e.attribute(forLocalName: n, uri: exif)?.stringValue].compactMap { $0 } }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            if v.count > 1 { throw Problem("\(n) is there twice with different values") }
            return v.first
        }
        do {
            let lat = try value("GPSLatitude"), lon = try value("GPSLongitude")
            if lat == nil && lon == nil { return .none }
            var alt = try value("GPSAltitude").flatMap(ratio); if try value("GPSAltitudeRef") == "1" { alt = alt.map { -abs($0) } }
            return .check(lat.flatMap { coordinate($0, ["N": 1, "S": -1]) }, lon.flatMap { coordinate($0, ["E": 1, "W": -1]) }, altitude: alt,
                          time: try value("GPSTimeStamp").flatMap { ISO8601DateFormatter().date(from: $0) }, void: try value("GPSStatus") == "V")
        } catch let p as Problem { return .bad(p.description) }
    }

    /// "DDD,MM.mmmmk" or "DDD,MM,SSk", the two forms XMP allows. Anything else is refused.
    static func coordinate(_ s: String, _ signs: [Character: Double]) -> Double? {
        guard let k = s.last, let sign = signs[k] else { return nil }
        let p = s.dropLast().split(separator: ",", omittingEmptySubsequences: false).map { plain($0) }
        guard (2...3).contains(p.count), !p.contains(where: { $0 == nil }), p.dropFirst().allSatisfy({ $0! < 60 }), p.dropLast().allSatisfy({ $0! == $0!.rounded() }) else { return nil }
        return sign * (p[0]! + p[1]! / 60 + (p.count == 3 ? p[2]! / 3600 : 0))
    }
    /// Digits and a point only; Double() alone also takes "nan", "1e9" and "+5".
    private static func plain(_ s: Substring) -> Double? { !s.isEmpty && s.allSatisfy { "0123456789.".contains($0) } ? Double(s) : nil }
    static func ratio(_ s: String) -> Double? {
        let neg = s.hasPrefix("-"), p = (neg ? s.dropFirst() : s[...]).split(separator: "/", omittingEmptySubsequences: false).map { plain($0) }
        guard (1...2).contains(p.count), let a = p[0] else { return nil }
        if p.count == 2 { guard let b = p[1], b != 0 else { return nil }; return (neg ? -a : a) / b }
        return neg ? -a : a
    }
}
