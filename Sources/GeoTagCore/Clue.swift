import Foundation

/// Where the user was at some time, known from a receipt, a calendar entry or the photos themselves. Only a suggestion: it never sets a location.
public struct Clue: Identifiable, Hashable, Sendable {
    public let from: Date, to: Date, place: Place, why: String, rough: Bool
    public var id: Clue { self }
    /// The photo's real time is inside the clue's. Photos without a time zone never match.
    public func covers(_ p: Photo) -> Bool { p.utc.map { $0 >= from && $0 <= to } ?? false }

    /// Beside the saved locations, because receipts are private: never in the photo folder.
    public static func file(beside store: URL) -> URL { store.deletingLastPathComponent().appendingPathComponent("Clues.csv") }
    static let head = ["from", "to", "place", "latitude", "longitude", "approximate", "why"]

    /// No file means no clues. A mistake in one is reported with its line, and then none are used.
    public static func read(_ url: URL) throws -> [Clue] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let s = try? String(contentsOf: url, encoding: .utf8) else { throw Problem("The clues cannot be read: \(url.path)") }
        return try parse(s)
    }
    static func parse(_ s: String) throws -> [Clue] {
        let rows = try table(s); guard let h = rows.first, h.cells.map({ $0.lowercased() }) == head else { throw Problem("The first line of Clues.csv must be: \(head.joined(separator: ","))") }
        let iso = ISO8601DateFormatter()        // needs a time zone in the text, so none is assumed
        return try rows.dropFirst().map { r in
            func bad(_ w: String) -> Problem { Problem("Clues.csv, line \(r.line): \(w)") }
            guard r.cells.count == head.count else { throw bad("\(r.cells.count) columns instead of \(head.count)") }; let c = r.cells
            guard let a = iso.date(from: c[0]), let b = c[1].isEmpty ? a : iso.date(from: c[1]), b >= a else { throw bad("times must look like 2025-06-08T13:19:00+01:00, the first before the second") }
            guard let lat = Double(c[3]), let lon = Double(c[4]), let p = Place(lat, lon, name: c[2]), !c[2].isEmpty else { throw bad("the place needs a name, a latitude and a longitude") }
            guard ["", "yes", "no"].contains(c[5]) else { throw bad("approximate must be yes or no") }
            return Clue(from: a, to: b, place: p, why: c[6], rough: c[5] == "yes")
        }.sorted { ($0.from, $0.to) < ($1.from, $1.to) }
    }
    /// Comma-separated values with quotes. Blank lines are skipped.
    private static func table(_ s: String) throws -> [(line: Int, cells: [String])] {
        var out: [(line: Int, cells: [String])] = [], row: [String] = [], cell = "", quoted = false, line = 1, start = 1
        func close() { row.append(cell.trimmingCharacters(in: .whitespaces)); cell = "" }
        func finish() { close(); if row != [""] { out.append((start, row)) }; row = [] }
        let c = Array((s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s).replacingOccurrences(of: "\r\n", with: "\n")); var i = 0
        while i < c.count {
            switch c[i] {
            case "\"" where quoted: if i + 1 < c.count, c[i + 1] == "\"" { cell.append("\""); i += 1 } else { quoted = false }
            case "\"" where cell.isEmpty: quoted = true
            case "," where !quoted: close()
            case "\n": line += 1; if quoted { cell.append(" ") } else { finish(); start = line }
            default: cell.append(c[i])
            }
            i += 1
        }
        if quoted { throw Problem("Clues.csv, line \(start): a quote is not closed") }
        finish(); return out
    }
}
