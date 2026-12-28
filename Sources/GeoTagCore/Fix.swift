import Foundation

public struct Problem: Error, CustomStringConvertible { public let description: String; init(_ d: String) { description = d } }

/// One position, with what is known about it.
public struct Fix: Codable, Equatable, Sendable {
    public var latitude: Double, longitude: Double, altitude: Double?
    /// When the GPS receiver got this position, UTC.
    public var time: Date?
    /// The camera itself marked the position as not reliable.
    public var void = false

    /// Metres along the surface.
    public func distance(_ o: Fix) -> Double {
        let r = Double.pi / 180, a = pow(sin((o.latitude - latitude) * r / 2), 2) + cos(latitude * r) * cos(o.latitude * r) * pow(sin((o.longitude - longitude) * r / 2), 2)
        return 2 * 6_371_000 * asin(min(1, sqrt(a)))
    }
}

/// What one source (the photo or its sidecar) says about position.
public enum Reading: Equatable, Sendable {
    case none, ok(Fix), bad(String)
    public var fix: Fix? { if case .ok(let f) = self { return f }; return nil }

    /// Zero is a valid latitude or longitude. Everything incomplete or out of range is reported, never guessed.
    static func check(_ lat: Double?, _ lon: Double?, altitude: Double?, time: Date?, void: Bool = false) -> Reading {
        guard let lat, let lon else { return .bad(lat == nil ? "latitude is missing or unreadable" : "longitude is missing or unreadable") }
        guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return .bad("coordinates are out of range") }
        return .ok(Fix(latitude: lat, longitude: lon, altitude: altitude.flatMap { $0.isFinite ? $0 : nil }, time: time, void: void))
    }
}

enum Clock {
    static let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    /// "YYYY:MM:DD" and h, m, s as written, read as UTC. Nil for impossible dates such as 0000:00:00.
    static func date(_ day: String, _ h: Double, _ m: Double, _ s: Double) -> Date? {
        let p = day.split(whereSeparator: { ":-".contains($0) }).compactMap { Int($0) }
        guard p.count == 3, p[0] > 1900, (0..<24).contains(h), (0..<60).contains(m), (0..<61).contains(s) else { return nil }
        let c = DateComponents(year: p[0], month: p[1], day: p[2])
        guard c.isValidDate(in: utc), let d = utc.date(from: c) else { return nil }
        return d.addingTimeInterval(h * 3600 + m * 60 + s)
    }
    /// "2025:06:08 13:21:25"
    static func date(_ exif: String) -> Date? {
        let p = exif.split(separator: " "); guard p.count == 2 else { return nil }
        let t = p[1].split(separator: ":").compactMap { Double($0) }; guard t.count == 3 else { return nil }
        return date(String(p[0]), t[0], t[1], t[2])
    }
    /// The reverse of `date`.
    static func text(_ d: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        return String(format: "%04d:%02d:%02d %02d:%02d:%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
    }
    /// "+01:00" in seconds
    static func offset(_ s: String) -> Int? {
        guard s.count == 6, let sign = ["+": 1, "-": -1][s.first!] else { return nil }
        let p = s.dropFirst().split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, p[0] <= 14, p[1] < 60 else { return nil }
        return sign * (p[0] * 3600 + p[1] * 60)
    }
}
