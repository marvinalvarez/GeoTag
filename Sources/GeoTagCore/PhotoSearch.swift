import Foundation

/// Looking for the place of photos from what they show.
public enum PhotoSearch {
    /// Starts the note of a chat line that a background search wrote, so that a photo is not searched twice.
    public static let mark = "Photo search"
    public static let question = """
    Find where this was taken from what the photo shows: signs, shop and street names, landmarks, architecture, landscape. Search the web to check. \
    Only name a place if something in the photo or in what you were told supports it. If several places fit, give each one, so that the user can choose. \
    If you cannot tell, say what you see and give no place.
    """

    /// For photos whose position the camera already has: only the name of the place is missing.
    public static func venueQuestion(_ at: Place) -> String { """
    The camera\u{2019}s GPS says these photos were taken at \(at.coordinates). Name the place there: the restaurant, caf\u{E9}, shop, hotel, hall, station or sight. \
    Use what the photos show (signs, menus, receipts, logos, the interior, the view) and search the web for what is at that position. Give the coordinates of the place you name. \
    If several places there fit, give each as a guess. Outdoors with no particular place, name the square, bridge or street. If you cannot tell, give no place.
    """ }

    /// Photos taken this many seconds apart, or less, at one spot are one visit.
    static let visit = 900.0
    /// What was taken at one spot, one after the other, is searched together. `units` are oldest first.
    public static func visits(_ units: [[String]], at: (String) -> Place?, time: (String) -> Date?) -> [[String]] {
        var out: [(files: [String], place: Place, to: Date?)] = []
        for u in units {
            guard let p = u.lazy.compactMap(at).first else { continue }
            let t = u.compactMap(time)
            if let from = t.min(), let i = out.lastIndex(where: { v in v.to.map { from.timeIntervalSince($0) <= visit } == true && v.place.distance(p) < 80 }) {
                out[i].files += u; out[i].to = (t + [out[i].to!]).max()
            } else { out.append((u, p, t.max())) }
        }
        return out.map(\.files)
    }

    /// Searches for the same photos, counting the first.
    public static let tries = 3
    /// Whether to ask again. `searches` are the earlier ones for these photos or ones taken moments apart, oldest first.
    /// Only if none named a place, and there is more to say now: more places are known around them, or the search was made
    /// before the trip\u{2019}s places were sent along.
    public static func again(_ searches: [ChatLine], known: Int) -> Bool {
        guard let last = searches.last, searches.count < tries, searches.allSatisfy({ $0.spots.isEmpty }) else { return false }
        return last.known.map { known > $0 } ?? true
    }

    /// What to search together: each group as one, every other photo by itself, oldest first.
    /// Only those where a photo still needs a place and none was searched before.
    public static func units(_ photos: [Photo], _ groups: [[String]], needs: (Photo) -> Bool, searched: (String) -> Bool) -> [[String]] {
        let of = Dictionary(groups.enumerated().flatMap { n, g in g.map { ($0, n) } }) { a, _ in a }
        var out: [[Photo]] = [], at: [Int: Int] = [:]
        for p in photos {
            if let g = of[p.file] { if let i = at[g] { out[i].append(p) } else { at[g] = out.count; out.append([p]) } } else { out.append([p]) }
        }
        return out.filter { u in u.contains(where: needs) && !u.contains { searched($0.file) } }.map { $0.map(\.file) }
    }
    /// One search for photos taken within moments of each other: the others get its result as a suggestion.
    /// `done` are the times of photos searched before.
    public static func thin(_ units: [[String]], time: (String) -> Date?, done: [Date]) -> [[String]] {
        var covered = done.sorted(), out: [[String]] = []
        for u in units {
            let times = u.compactMap(time)
            if times.contains(where: { t in covered.contains { abs($0.timeIntervalSince(t)) <= Suggest.close } }) { continue }
            covered += times; out.append(u)
        }
        return out
    }
}
