import Foundation
import ImageIO

/// What the photo file itself says. Files are opened for reading only.
///
/// GeoTag reads EXIF directly because ImageIO leaves out the time zone (OffsetTimeOriginal) of Nikon files, which GPS matching needs.
public struct Embedded: Sendable {
    public var gps = Reading.none
    /// Camera time as written, for example "2025:06:08 13:21:25", and its time zone, for example "+01:00".
    public var taken: String?, zone: String?
    /// The moment in UTC. Nil if the camera did not write a time zone: it is never assumed.
    public var utc: Date? { taken.flatMap(Clock.date).flatMap { d in zone.flatMap(Clock.offset).map { d.addingTimeInterval(-Double($0)) } } }

    static let tiff: Set<String> = ["nef", "dng", "tif", "tiff"], jpeg: Set<String> = ["jpg", "jpeg"]

    static func read(_ path: String) throws -> Embedded {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC); guard fd >= 0 else { throw Problem("cannot open: \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        var s = stat(); guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { throw Problem("not a normal file") }
        guard s.st_size > 0 else { throw Problem("the file is empty") }
        let f = Bytes(fd: fd, base: 0, size: Int(s.st_size)), head = try f.get(0, min(4, f.size))
        if head.starts(with: [0xFF, 0xD8]) { return try jpeg(f) }
        if head == [0x49, 0x49, 42, 0] || head == [0x4D, 0x4D, 0, 42] { return try TIFF(f).embedded() }
        return try other(path)
    }

    /// The metadata segments of a JPEG, up to the picture itself.
    private static func jpeg(_ f: Bytes) throws -> Embedded {
        var at = 2, out: Embedded?, xmp: Data?
        while at + 4 <= f.size {
            let h = try f.get(at, 4); guard h[0] == 0xFF else { throw Problem("damaged JPEG") }
            if h[1] == 0xFF { at += 1; continue }                     // padding
            if h[1] == 0xDA || h[1] == 0xD9 { break }
            let n = Int(h[2]) << 8 | Int(h[3]); guard n >= 2, at + 2 + n <= f.size else { throw Problem("damaged JPEG") }
            if h[1] == 0xE1 {
                let head = try f.get(at + 4, min(n - 2, 29))
                if out == nil, head.starts(with: Array("Exif\0\0".utf8)) { out = try TIFF(Bytes(fd: f.fd, base: at + 10, size: n - 8)).embedded() }
                if xmp == nil, head == Array("http://ns.adobe.com/xap/1.0/\0".utf8) { xmp = Data(try f.get(at + 33, n - 31)) }
            }
            at += 2 + n
        }
        var e = out ?? Embedded(); if e.gps == .none, let xmp { e.gps = (try? XMP.gps(xmp)) ?? .none }
        return e
    }

    /// HEIC, PNG and the rest through ImageIO.
    private static func other(_ path: String) throws -> Embedded {
        guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] else { throw Problem("not a readable photo") }
        let x = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        var e = Embedded(); e.taken = x[kCGImagePropertyExifDateTimeOriginal] as? String; e.zone = x[kCGImagePropertyExifOffsetTimeOriginal] as? String
        guard let g = p[kCGImagePropertyGPSDictionary] as? [CFString: Any] else { return e }
        func n(_ k: CFString) -> Double? { (g[k] as? NSNumber)?.doubleValue }
        func signed(_ v: CFString, _ r: CFString, _ ok: [String: Double]) -> Double? { n(v).flatMap { x in (g[r] as? String).flatMap { ok[$0] }.map { x * $0 } } }
        if n(kCGImagePropertyGPSLatitude) == nil && n(kCGImagePropertyGPSLongitude) == nil { return e }
        let t = (g[kCGImagePropertyGPSTimeStamp] as? String)?.split(separator: ":").compactMap { Double($0) } ?? []
        e.gps = .check(signed(kCGImagePropertyGPSLatitude, kCGImagePropertyGPSLatitudeRef, ["N": 1, "S": -1]), signed(kCGImagePropertyGPSLongitude, kCGImagePropertyGPSLongitudeRef, ["E": 1, "W": -1]),
                       altitude: n(kCGImagePropertyGPSAltitude).map { n(kCGImagePropertyGPSAltitudeRef) == 1 ? -$0 : $0 },
                       time: t.count == 3 ? (g[kCGImagePropertyGPSDateStamp] as? String).flatMap { Clock.date($0, t[0], t[1], t[2]) } : nil, void: g[kCGImagePropertyGPSStatus] as? String == "V")
        return e
    }
}

/// Part of a file. Every read is checked against its size.
struct Bytes {
    let fd: Int32, base: Int, size: Int
    func get(_ at: Int, _ n: Int) throws -> [UInt8] {
        guard at >= 0, n >= 0, n <= 16_000_000, at <= size, n <= size - at else { throw Problem("damaged metadata") }
        var b = [UInt8](repeating: 0, count: n), done = 0
        while done < n {
            let k = b.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + done, n - done, off_t(base + at + done)) }
            if k < 0 && errno == EINTR { continue }
            guard k > 0 else { throw Problem(k == 0 ? "the file ended early" : "cannot read: \(String(cString: strerror(errno)))") }
            done += k
        }
        return b
    }
}

/// The few EXIF fields GeoTag needs from a TIFF structure (NEF, DNG, TIFF, and the EXIF part of a JPEG).
struct TIFF {
    let f: Bytes, little: Bool
    init(_ f: Bytes) throws {
        self.f = f; let h = try f.get(0, 8); little = h[0] == 0x49
        guard h.starts(with: [0x49, 0x49, 42, 0]) || h.starts(with: [0x4D, 0x4D, 0, 42]) else { throw Problem("damaged EXIF") }
    }
    private func num(_ b: ArraySlice<UInt8>) -> Int { (little ? Array(b.reversed()) : Array(b)).reduce(0) { $0 << 8 | Int($1) } }

    struct Field { let type: Int, count: Int, data: [UInt8] }
    private static let sizes = [1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 7: 1, 9: 4, 10: 8, 13: 4]
    func fields(at: Int, _ want: Set<Int>) throws -> [Int: Field] {
        let n = num(try f.get(at, 2)[...]); let b = try f.get(at + 2, n * 12); var o: [Int: Field] = [:]
        for i in 0..<n {
            let e = b[(i * 12)..<(i * 12 + 12)], s = e.startIndex, tag = num(e[s..<(s + 2)]); guard want.contains(tag), o[tag] == nil else { continue }
            let type = num(e[(s + 2)..<(s + 4)]), count = num(e[(s + 4)..<(s + 8)]); guard let one = Self.sizes[type], count <= 16_000_000 else { continue }
            let len = one * count
            o[tag] = Field(type: type, count: count, data: len <= 4 ? Array(e[(s + 8)..<(s + 8 + len)]) : try f.get(num(e[(s + 8)..<(s + 12)]), len))
        }
        return o
    }
    func text(_ x: Field?) -> String? {
        guard let x, x.type == 2 else { return nil }
        let s = String(decoding: x.data.prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespaces); return s.isEmpty ? nil : s
    }
    func int(_ x: Field?) -> Int? { x.flatMap { $0.count == 1 && [1, 3, 4, 13].contains($0.type) ? num($0.data[...]) : nil } }
    /// Unsigned fractions. One with a zero denominator has no value.
    func ratios(_ x: Field?) -> [Double]? {
        guard let x, x.type == 5, x.count > 0 else { return nil }
        let v = (0..<x.count).map { i -> Double? in let d = num(x.data[(i * 8 + 4)..<(i * 8 + 8)]); return d == 0 ? nil : Double(num(x.data[(i * 8)..<(i * 8 + 4)])) / Double(d) }
        return v.contains { $0 == nil } ? nil : v.map { $0! }
    }
    /// Written, but without any value: 0/0 throughout. Some cameras do this while they have no position.
    private func blank(_ x: Field?) -> Bool { x.map { f in f.type == 5 && f.data.allSatisfy { $0 == 0 } && f.count > 0 } ?? true }

    func embedded() throws -> Embedded {
        let top = try fields(at: num(try f.get(4, 4)[...]), [700, 0x8769, 0x8825]); var e = Embedded()
        if let at = int(top[0x8769]) { let x = try fields(at: at, [0x9003, 0x9011]); e.taken = text(x[0x9003]); e.zone = text(x[0x9011]) }
        if let at = int(top[0x8825]) {
            // Broken GPS is a finding about the position. The photo itself is still readable.
            do { e.gps = try gps(at) } catch { e.gps = .bad("the GPS part of the photo is damaged") }
        }
        if e.gps == .none, let x = top[700] { e.gps = (try? XMP.gps(Data(x.data))) ?? .none }
        return e
    }
    private func gps(_ at: Int) throws -> Reading {
        let g = try fields(at: at, [1, 2, 3, 4, 5, 6, 7, 9, 29])
        if blank(g[2]) && blank(g[4]) { return .none }
        func degrees(_ v: Int, _ r: Int, _ ok: [String: Double]) throws -> Double? {
            guard let d = ratios(g[v]), d.count == 3 else { return nil }
            guard let sign = text(g[r]).flatMap({ ok[$0.uppercased()] }) else { throw Problem("the hemisphere (N, S, E or W) is missing") }
            guard d[1] < 60, d[2] < 60 || d[2] == 60 else { throw Problem("coordinates are out of range") }
            return sign * (d[0] + d[1] / 60 + d[2] / 3600)
        }
        do {
            let below = g[5].map { $0.data.first == 1 || $0.data.first == 3 } ?? false, t = ratios(g[7]) ?? []
            return .check(try degrees(2, 1, ["N": 1, "S": -1]), try degrees(4, 3, ["E": 1, "W": -1]), altitude: ratios(g[6])?.first.map { below ? -$0 : $0 },
                          time: t.count == 3 ? text(g[29]).flatMap { Clock.date($0, t[0], t[1], t[2]) } : nil, void: text(g[9]) == "V")
        } catch let p as Problem { return .bad(p.description) }
    }
}
