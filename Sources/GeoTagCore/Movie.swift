import Foundation

/// What a video file itself says: where and when it was recorded. Files are opened for reading only.
///
/// Read directly from the file's atoms: an iPhone writes `com.apple.quicktime.location.ISO6709` and the time with its zone, Android writes
/// `©xyz`, and the movie header holds the time in UTC. Nikon writes the camera's clock there instead, so no zone is assumed for it.
public enum Movie {
    public static let types: Set<String> = ["mov", "mp4", "m4v"]
    public static func isVideo(_ path: String) -> Bool { types.contains((path as NSString).pathExtension.lowercased()) }

    struct Info {
        var gps = Reading.none
        var taken: String?, zone: String?
        /// The time is only known in UTC, so `zone` says nothing about where the video was recorded.
        var utcOnly = false
        var seconds: Double?, camera = ""
    }

    /// Camera and length on one line: "iPhone 17 Pro  ·  1:05".
    public static func line(_ path: String) -> String {
        guard let i = try? read(path) else { return "" }
        return [i.camera, i.seconds.map(length) ?? ""].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }
    /// How long the video is, or 0 if it does not say.
    public static func seconds(_ path: String) -> Double { (try? read(path))?.seconds ?? 0 }
    public static func length(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded())); return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }

    static func read(_ path: String) throws -> Info {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC); guard fd >= 0 else { throw Problem("cannot open: \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        var s = stat(); guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { throw Problem("not a normal file") }
        guard s.st_size > 0 else { throw Problem("the file is empty") }
        let f = Bytes(fd: fd, base: 0, size: Int(s.st_size))
        guard let moov = try atoms(f, 0..<f.size).first(where: { $0.type == "moov" }) else { throw Problem("not a readable video") }

        var out = Info(), header: Date?, apple: [String: String] = [:], xyz: String?, author = "", nikon = false
        for a in try atoms(f, moov.body) {
            switch a.type {
            case "mvhd":
                let h = try f.get(a.body.lowerBound, min(32, a.body.count)); guard h.count >= 20 else { continue }
                let long = h[0] == 1; guard !long || h.count >= 32 else { continue }
                let made = number(h, 4, long ? 8 : 4), scale = number(h, long ? 20 : 12, 4), ticks = number(h, long ? 24 : 16, long ? 8 : 4)
                if scale > 0, ticks >= 0 { out.seconds = Double(ticks) / Double(scale) }
                // Counted from 1904. A camera without a set clock writes 0 or something from long ago.
                let d = Date(timeIntervalSince1970: Double(made) - 2_082_844_800); if made > 0, d.timeIntervalSince1970 > 946_684_800, d.timeIntervalSince1970 < 4_102_444_800 { header = d }
            case "meta": try keys(f, a, &apple)
            case "udta":
                for u in try atoms(f, a.body) {
                    switch u.type {
                    case "\u{A9}xyz":       // 2 bytes length, 2 bytes language, text
                        let b = try f.get(u.body.lowerBound, min(u.body.count, 200)); if b.count > 4 { xyz = text(b.dropFirst(4).prefix(Int(number(b, 0, 2)))) }
                    case "auth":            // 4 bytes version, 2 bytes language, text; Samsung writes the phone here
                        let b = try f.get(u.body.lowerBound, min(u.body.count, 200)); if b.count > 6 { author = text(b.dropFirst(6)) }
                    case "NCDT": nikon = true
                    case "meta": try keys(f, u, &apple)
                    default: break
                    }
                }
            default: break
            }
        }

        if let p = apple["com.apple.quicktime.location.ISO6709"] ?? xyz { out.gps = position(p) }
        out.camera = apple["com.apple.quicktime.model"] ?? author
        if let t = apple["com.apple.quicktime.creationdate"], let (day, zone) = written(t) { out.taken = day; out.zone = zone }
        else if let header { out.taken = Clock.text(header); if !nikon { out.zone = "+00:00"; out.utcOnly = true } }
        return out
    }

    /// "2025-06-10T19:55:37+0100" as the camera time and zone GeoTag uses.
    static func written(_ s: String) -> (String, String?)? {
        guard let m = match(s, "^(\\d{4})-(\\d\\d)-(\\d\\d)T(\\d\\d:\\d\\d:\\d\\d)(?:\\.\\d+)?(?:(Z)|([+-]\\d\\d):?(\\d\\d))?$") else { return nil }
        let day = "\(m[0]):\(m[1]):\(m[2]) \(m[3])"; guard Clock.date(day) != nil else { return nil }
        return (day, m[4] == "Z" ? "+00:00" : m[5].isEmpty ? nil : "\(m[5]):\(m[6])")
    }
    /// "+46.0500+014.4990+313.228/": degrees, with two digits before the point for latitude and three for longitude.
    static func position(_ s: String) -> Reading {
        guard let m = match(s.trimmingCharacters(in: .whitespacesAndNewlines), "^([+-]\\d\\d(?:\\.\\d+)?)([+-]\\d{3}(?:\\.\\d+)?)([+-]\\d+(?:\\.\\d+)?)?(?:CRS[^/]*)?/?$") else { return .bad("the video's position is in a form GeoTag does not read") }
        return .check(Double(m[0]), Double(m[1]), altitude: Double(m[2]), time: nil)
    }

    // MARK: atoms

    private struct Atom { let type: String, body: Range<Int> }
    private static func number(_ b: [UInt8], _ at: Int, _ n: Int) -> Int64 { b[at..<(at + n)].reduce(0) { $0 << 8 | Int64($1) } }
    private static func text<S: Sequence>(_ b: S) -> String where S.Element == UInt8 { String(decoding: b.prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The atoms side by side in this part of the file. Stops at the first one that does not fit; a file cut short still gives what came before.
    private static func atoms(_ f: Bytes, _ r: Range<Int>) throws -> [Atom] {
        var at = r.lowerBound, out: [Atom] = []
        while at <= r.upperBound - 8, out.count < 10_000 {
            let h = try f.get(at, 8); var n = Int(number(h, 0, 4)), head = 8
            if n == 1 { guard at <= r.upperBound - 16 else { break }; let wide = number(try f.get(at + 8, 8), 0, 8); guard wide >= 16, wide <= Int64(r.upperBound) else { break }; n = Int(wide); head = 16 }
            if n == 0 { n = r.upperBound - at }
            guard n >= head, n <= r.upperBound - at else { break }
            // Latin-1, so that "©" in "©xyz" is one character.
            out.append(Atom(type: String(String.UnicodeScalarView(h[4..<8].map { Unicode.Scalar($0) })), body: (at + head)..<(at + n)))
            at += n
        }
        return out
    }
    /// Apple's named values: `keys` lists the names, `ilst` holds one entry for each, numbered from 1.
    private static func keys(_ f: Bytes, _ meta: Atom, _ out: inout [String: String]) throws {
        var r = meta.body
        // In an MP4, `meta` starts with four bytes of version and flags; in a QuickTime file it does not.
        if r.count >= 12, try f.get(r.lowerBound + 4, 4) != Array("hdlr".utf8) { r = (r.lowerBound + 4)..<r.upperBound }
        let all = try atoms(f, r)
        guard let k = all.first(where: { $0.type == "keys" }), let list = all.first(where: { $0.type == "ilst" }), k.body.count >= 8, k.body.count <= 100_000 else { return }
        let b = try f.get(k.body.lowerBound, k.body.count); var names: [String] = [], at = 8
        while at + 8 <= b.count, names.count < Int(number(b, 4, 4)) {
            let n = Int(number(b, at, 4)); guard n >= 8, n <= b.count - at else { break }
            names.append(text(b[(at + 8)..<(at + n)])); at += n
        }
        for item in try atoms(f, list.body) {
            let i = item.type.unicodeScalars.reduce(0) { $0 << 8 | Int($1.value) }
            guard (1...max(1, names.count)).contains(i), i <= names.count, let d = try atoms(f, item.body).first(where: { $0.type == "data" }), d.body.count > 8, d.body.count <= 1000 else { continue }
            let v = try f.get(d.body.lowerBound, d.body.count)
            if number(v, 0, 4) == 1 { out[names[i - 1]] = text(v.dropFirst(8)) }        // UTF-8 text
        }
    }
    private static func match(_ s: String, _ p: String) -> [String]? {
        guard let m = try! NSRegularExpression(pattern: p).firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }
}
