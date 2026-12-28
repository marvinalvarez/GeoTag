import Foundation

/// A place the user can confirm for the selected photos, with where the idea comes from.
public struct Suggestion: Identifiable, Equatable, Sendable {
    public var place: Place, name: String, why: String, rank: Int
    public var id: String { place.coordinates + name }
    /// Good enough to show under the photo.
    public var strong: Bool { rank >= 55 }
    public init(place: Place, name: String, why: String, rank: Int) { self.place = place; self.name = name; self.why = why; self.rank = rank }
}

public enum Suggest {
    /// Photos this many seconds apart were very likely taken at the same spot, or within `near` in the same neighbourhood.
    public static let close = 120.0, near = 1800.0
    /// Image matching closer than this is worth showing.
    public static let alike: Float = 0.6

    /// A photo whose position can be trusted.
    public struct Known: Sendable {
        public let file: String, time: Date, place: Place, name: String?
        public init(file: String, time: Date, place: Place, name: String?) { self.file = file; self.time = time; self.place = place; self.name = name }
    }

    /// Whether another photo with a known position was taken within moments. `known` is sorted by time.
    public static func settled(_ file: String, _ time: Date, _ known: [Known]) -> Bool {
        var i = first(known, from: time - close)
        while i < known.count, known[i].time <= time + close { if known[i].file != file { return true }; i += 1 }
        return false
    }
    private static func first(_ known: [Known], from: Date) -> Int {
        var low = 0, high = known.count
        while low < high { let m = (low + high) / 2; if known[m].time < from { low = m + 1 } else { high = m } }
        return low
    }

    /// From photos taken just before and after the ones between `from` and `to`. `known` is sorted by time and holds none of those.
    public static func inTime(_ from: Date, _ to: Date, _ known: [Known]) -> [Suggestion] {
        let low = first(known, from: from)
        var found: [(Known, Double, String)] = []
        if low > 0 { found.append((known[low - 1], from.timeIntervalSince(known[low - 1].time), "before")) }
        if low < known.count { let k = known[low]; found.append((k, max(0, k.time.timeIntervalSince(to)), k.time <= to ? "during" : "after")) }
        return found.filter { $0.1 <= near }.map { k, gap, side in
            let when = side == "during" ? "Taken between them" : gap < 60 ? "Taken \(Int(gap)) s \(side)" : "Taken \(Int((gap / 60).rounded())) min \(side)"
            let photo = (k.file as NSString).lastPathComponent
            return Suggestion(place: k.place, name: k.name ?? "Same as \(photo.split(separator: " ").last.map(String.init) ?? photo)", why: "\(when): \(photo)", rank: gap <= close ? 90 : gap <= 600 ? 58 : 45)
        }
    }

    /// `earlier` is what the photo search found before a later answer in the chat.
    public static func fromAssistant(_ s: ChatLine.Spot, nearby: Bool, earlier: Bool = false) -> Suggestion {
        let rank = (s.certainty == "sure" ? 80 : s.certainty == "likely" ? 60 : 25) - (earlier ? 5 : 0)
        let who = earlier ? "Photo search" : "AI"
        return Suggestion(place: s.place, name: s.place.name ?? s.place.coordinates, why: (nearby ? "\(who), for a photo taken just before or after: " : "\(who) (\(s.certainty)): ") + s.why, rank: nearby ? rank - 15 : rank)
    }
    /// Both kinds of answer for one photo.
    public static func fromChat(_ p: (latest: [ChatLine.Spot], searched: [ChatLine.Spot]), nearby: Bool) -> [Suggestion] {
        p.latest.map { fromAssistant($0, nearby: nearby) } + p.searched.map { fromAssistant($0, nearby: nearby, earlier: true) }
    }

    /// A spot, and how many of some photos were taken there.
    public struct Gathering: Sendable { public let place: Place; public var name: String?, count: Int, from: Date, to: Date }
    /// Where these photos were taken, those within 150 m of a spot's first one together, the spot with the most first.
    public static func gatherings(_ known: [Known]) -> [Gathering] {
        var spots: [Gathering] = [], names: [[String: Int]] = []
        for k in known {
            let i = spots.firstIndex { $0.place.distance(k.place) < 150 } ?? spots.count
            if i == spots.count { spots.append(Gathering(place: k.place, name: nil, count: 0, from: k.time, to: k.time)); names.append([:]) }
            spots[i].count += 1; spots[i].from = min(spots[i].from, k.time); spots[i].to = max(spots[i].to, k.time)
            if let n = k.name, !n.isEmpty { names[i][n, default: 0] += 1 }
        }
        for i in spots.indices { spots[i].name = names[i].max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }
        return spots.sorted { ($1.count, $0.from) < ($0.count, $1.from) }
    }
    /// The rest of the folder, when almost all of it was taken at one spot: a video edited later, or a picture someone sent, has a time that says nothing.
    /// `folder` is the subfolder's name, or nil for the chosen folder itself, which says less. `spots` is from `gatherings`.
    public static func fromFolder(_ spots: [Gathering], folder: String?) -> Suggestion? {
        guard let top = spots.first else { return nil }; let all = spots.reduce(0) { $0 + $1.count }
        guard top.count >= 3, top.count * 10 >= all * 9 else { return nil }
        let day = Clock.text(top.from).prefix(10), last = Clock.text(top.to).prefix(10)
        let dates = (day == last ? "\(day)" : "\(day) to \(last)").replacingOccurrences(of: ":", with: "-")
        return Suggestion(place: top.place, name: top.name ?? top.place.coordinates, why: "\(top.count) of \(all) located photos in \(folder.map { "\u{201C}\($0)\u{201D}" } ?? "this folder") were taken here, \(dates)", rank: folder == nil ? 45 : 56)
    }

    public static func fromClue(_ c: Clue) -> Suggestion { Suggestion(place: c.place, name: c.place.name ?? c.place.coordinates, why: c.why, rank: c.rough ? 42 : 75) }

    public static func looksLike(_ k: Known, _ distance: Float) -> Suggestion? {
        guard distance <= alike else { return nil }
        let photo = (k.file as NSString).lastPathComponent
        return Suggestion(place: k.place, name: k.name ?? "Same as \(photo.split(separator: " ").last.map(String.init) ?? photo)", why: "Looks like \(photo)", rank: distance <= 0.5 ? 70 : 56)
    }

    /// One place to confirm for many photos. The last row can be the photos with no idea, which has no place.
    public struct Row: Identifiable, Equatable, Sendable {
        public var place: Place?, name: String, why: String, files: [String], sure: Bool
        /// The place is the photos' own position. Confirming keeps each photo where it is.
        public var own = false
        public init(place: Place?, name: String, why: String, files: [String], sure: Bool, own: Bool = false) { self.place = place; self.name = name; self.why = why; self.files = files; self.sure = sure; self.own = own }
        public var id: String { place.map { "\($0.coordinates)\(name)\(sure)\(own)" } ?? "none" }
    }
    /// Photos that have a position of their own, not yet in their sidecars: one row for each spot and venue, in the order of `units`.
    /// `venue` says what is there, if anything does.
    public static func spots(_ units: [[String]], at: (String) -> Place?, venue: (String) -> Venue? = { _ in nil }) -> [Row] {
        var rows: [Row] = [], spelled: [[String]: String] = [:]
        for u in units {
            for f in u {
                guard let p = at(f) else { continue }
                let c = venue(f), sure = c?.sure ?? true
                // "B-Bar" and "B Bar" are one name: the first spelling counts.
                var name = c?.name ?? unnamed; let words = Answer.words(name); name = spelled[words] ?? name; spelled[words] = name
                if let i = rows.firstIndex(where: { $0.name == name && $0.sure == sure && $0.place!.distance(p) < 80 }) { rows[i].files.append(f) }
                // Without a venue, the name is looked up when the card is shown.
                else { rows.append(Row(place: p, name: name, why: (c.map { $0.why + ". " } ?? "") + "Confirm writes each photo's own GPS, with the venue and town.", files: [f], sure: sure, own: true)) }
            }
        }
        return rows
    }
    public static let unnamed = "Same as camera"
    /// The clue for a photo with its own position: from its time and within reach of it. The one for the shortest time counts.
    public static func venue(_ clues: [Clue], _ p: Photo, _ at: Place) -> Clue? {
        clues.filter { $0.covers(p) && $0.place.distance(at) < 200 }.min { $0.to.timeIntervalSince($0.from) < $1.to.timeIntervalSince($1.from) }
    }
    /// What is at a photo\u{2019}s own position, and whether that is more than a guess.
    public struct Venue: Equatable, Sendable {
        public var name: String, why: String, sure: Bool
        public init(name: String, why: String, sure: Bool) { self.name = name; self.why = why; self.sure = sure }
    }
    /// An exact clue first, then what the assistant is sure or fairly sure of, then an approximate clue, then its guess.
    /// `found` are the places it named for this photo, best first. One farther than `reach` from the camera\u{2019}s position is something else.
    /// One search can cover neighbours, so only those within `beside` of the nearest count, and of those one it is sure of.
    public static func venue(_ clues: [Clue], _ p: Photo, _ at: Place, found: [ChatLine.Spot]) -> Venue? {
        let clue = venue(clues, p, at).flatMap { c in c.place.name.map { Venue(name: $0, why: c.why, sure: !c.rough) } }
        if let clue, clue.sure { return clue }
        let here = found.filter { $0.place.name != nil && $0.place.distance(at) < reach }
        func say(_ s: ChatLine.Spot) -> Venue { Venue(name: s.place.name!, why: "AI (\(s.certainty)): \(s.why)", sure: s.certainty != "guess") }
        func pick(_ some: [ChatLine.Spot]) -> ChatLine.Spot? {
            guard let near = some.map({ $0.place.distance(at) }).min() else { return nil }
            let close = some.filter { $0.place.distance(at) <= near + beside }
            return close.first { $0.certainty == "sure" } ?? close.first
        }
        return pick(here.filter { $0.certainty != "guess" }).map(say) ?? clue ?? pick(here).map(say)
    }
    static let reach = 250.0, beside = 60.0
    /// Every set of photos in one row: under its best suggestion, one row per place, the good ones first, in the order of `units`.
    /// Those with only a weak suggestion are kept apart, and those with none are together at the end.
    public static func review(_ units: [[String]], best: ([String]) -> Suggestion?) -> [Row] {
        var rows: [Row] = [], ranks: [Int] = [], none: [String] = []
        for u in units {
            guard let s = best(u) else { none += u; continue }
            if let i = rows.firstIndex(where: { r in r.sure == s.strong && r.place.map { $0.distance(s.place) < 80 } == true }) {
                rows[i].files += u
                if s.rank > ranks[i] { ranks[i] = s.rank; rows[i].place = s.place; rows[i].name = s.name; rows[i].why = s.why }
            } else { rows.append(Row(place: s.place, name: s.name, why: s.why, files: u, sure: s.strong)); ranks.append(s.rank) }
        }
        let rest = none.isEmpty ? [] : [Row(place: nil, name: "No idea yet", why: "GeoTag has no suggestion for these. Select the ones taken at one place, then press Set on Map.", files: none, sure: false)]
        return rows.filter(\.sure) + rows.filter { !$0.sure } + rest
    }

    /// Best first. Ideas for the same spot become one, which counts for more.
    public static func merge(_ all: [Suggestion], limit: Int = 5) -> [Suggestion] {
        var out: [Suggestion] = []
        for s in all.sorted(by: { ($0.rank, $1.why) > ($1.rank, $0.why) }) {
            if let i = out.firstIndex(where: { $0.place.distance(s.place) < 80 }) {
                if !out[i].why.contains(s.why) { out[i].why += " \u{00B7} " + s.why; out[i].rank += 5 }
                if out[i].place.name == nil, s.place.name != nil { out[i].place.name = s.place.name; out[i].name = s.name }
            } else { out.append(s) }
        }
        return Array(out.sorted { ($0.rank, $1.name) > ($1.rank, $0.name) }.prefix(limit))
    }
}
