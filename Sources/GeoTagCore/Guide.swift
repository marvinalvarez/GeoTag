import Foundation

/// Something near the pin that Wikipedia knows about.
public struct Sight: Identifiable, Equatable, Sendable {
    public var id: String { title }
    public let title: String
    public let about: String?
    public let text: String
    public let place: Place
    public let metres: Double
    public let image: URL?
    public let page: URL?
    /// Listed under See or Do in the travel guide.
    public let listed: Bool
}
/// The travel guide's article about the town, district or park around the pin.
public struct Destination: Equatable, Sendable {
    public let title: String
    public let text: String
    public let page: URL?
}
public struct PlaceInfo: Equatable, Sendable {
    public var destination: Destination?
    public var sights: [Sight]
    public init(destination: Destination?, sights: [Sight]) { self.destination = destination; self.sights = sights }
}

/// Looks a place up in Wikipedia and its travel guide, Wikivoyage. Sends a rounded position, and the name of a place that was pinned by name.
public enum Guide {
    struct Reply: Decodable { let query: Query?
        struct Query: Decodable { let pages: [Page]? }
        struct Page: Decodable { let title: String, description: String?, extract: String?, fullurl: String?, coordinates: [Point]?, pageprops: Props?, thumbnail: Thumb?, revisions: [Revision]? }
        struct Point: Decodable { let lat: Double, lon: Double }
        struct Props: Decodable { let wikibase_item: String? }
        struct Thumb: Decodable { let source: String }
        struct Revision: Decodable { let slots: [String: Slot] }
        struct Slot: Decodable { let content: String? }
    }

    /// About 100 metres. The exact pin stays on this Mac.
    static func rounded(_ p: Place) -> String { String(format: "%.3f|%.3f", locale: Locale(identifier: "en_US_POSIX"), p.latitude, p.longitude) }
    static func requests(_ p: Place) -> (wiki: URL, voyage: URL) {
        func url(_ host: String, _ q: [String: String]) -> URL {
            var c = URLComponents(); c.scheme = "https"; c.host = host; c.path = "/w/api.php"
            let all = ["action": "query", "format": "json", "formatversion": "2", "generator": "geosearch", "ggscoord": rounded(p), "exintro": "1", "explaintext": "1", "exlimit": "20", "inprop": "url", "colimit": "50"].merging(q) { $1 }
            c.queryItems = all.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }; return c.url!
        }
        return (url("en.wikipedia.org", ["ggsradius": "2500", "ggslimit": "20", "prop": "coordinates|description|extracts|info|pageimages|pageprops", "ppprop": "wikibase_item", "piprop": "thumbnail", "pithumbsize": "480", "pilimit": "20"]),
                url("en.wikivoyage.org", ["ggsradius": "10000", "ggslimit": "4", "prop": "coordinates|extracts|info|revisions", "rvprop": "content", "rvslots": "main"]))
    }

    public static func look(_ p: Place) async throws -> PlaceInfo {
        let u = requests(p); async let a = load(u.wiki), b = load(u.voyage); let wiki = try await a
        return try read(p, wiki: wiki, voyage: (try? await b) ?? Data("{}".utf8))        // sights are still useful without the guide
    }
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 15; c.httpShouldSetCookies = false
        c.httpAdditionalHeaders = ["User-Agent": "GeoTag/0.3 (personal macOS app)"]; return URLSession(configuration: c)
    }()
    /// Wikimedia asked for fewer questions. Never ask again at once then.
    struct Limited: Error {}
    static func load(_ u: URL) async throws -> Data {
        let (d, r) = try await session.data(from: u), code = (r as? HTTPURLResponse)?.statusCode; if code == 429 { throw Limited() }; guard code == 200 else { throw Problem("the service did not answer properly") }; return d
    }

    static func read(_ pin: Place, wiki: Data, voyage: Data) throws -> PlaceInfo {
        let w = try JSONDecoder().decode(Reply.self, from: wiki).query?.pages ?? [], v = (try? JSONDecoder().decode(Reply.self, from: voyage))?.query?.pages ?? []
        func away(_ q: Reply.Page) -> (Place, Double)? { q.coordinates?.first.flatMap { Place($0.lat, $0.lon) }.map { ($0, pin.fix.distance($0.fix)) } }
        var names = Set<String>(), items = Set<String>()
        for t in v.compactMap({ $0.revisions?.first?.slots["main"]?.content }) { let l = listings(t); names.formUnion(l.names); items.formUnion(l.items) }
        let sights = w.compactMap { q -> Sight? in
            guard let (at, m) = away(q) else { return nil }
            let listed = names.contains(key(q.title)) || q.pageprops?.wikibase_item.map(items.contains) ?? false
            return Sight(title: q.title, about: q.description, text: clean(q.extract), place: Place(at.latitude, at.longitude, name: q.title)!, metres: m, image: safe(q.thumbnail?.source, "wikimedia.org"), page: safe(q.fullurl, "wikipedia.org"), listed: listed)
        }
        // Sights in the guide first, then things people visit, then the rest. The nearest first within each.
        func rank(_ s: Sight) -> Int { s.listed ? 0 : visited(s.about ?? "") ? 1 : 2 }
        let towns = v.filter { q in !(q.revisions?.first?.slots["main"]?.content ?? "").contains(try! Regex("\\{\\{\\s*\\w+(region|country|continent)\\s*[|}]")) }
        let near = towns.compactMap { q in away(q).map { (q, $0.1) } }.min { $0.1 < $1.1 }?.0
        return PlaceInfo(destination: near.map { Destination(title: $0.title.replacingOccurrences(of: "/", with: ", "), text: clean($0.extract), page: safe($0.fullurl, "wikivoyage.org")) },
                         sights: Array(sights.sorted { (rank($0), $0.metres) < (rank($1), $1.metres) }.prefix(12)))
    }

    /// Names and Wikidata numbers of the places under See and Do in a guide article.
    static func listings(_ text: String) -> (names: Set<String>, items: Set<String>) {
        var names = Set<String>(), items = Set<String>(); let all = NSRange(text.startIndex..., in: text)
        func part(_ m: NSTextCheckingResult, _ s: String) -> String? { Range(m.range(at: 1), in: s).map { String(s[$0]) } }
        for m in Self.listing.matches(in: text, range: all) {
            guard let b = part(m, text) else { continue }
            for f in Self.field.matches(in: b, range: NSRange(b.startIndex..., in: b)) {
                guard let k = part(f, b), let v = Range(f.range(at: 2), in: b).map({ b[$0].trimmingCharacters(in: .whitespacesAndNewlines) }), !v.isEmpty else { continue }
                if k == "wikidata" { items.insert(v) } else { names.insert(key(v)) }
            }
        }
        return (names, items)
    }
    private static let listing = try! NSRegularExpression(pattern: "\\{\\{\\s*(?:see|do)\\s*\\|(.{0,3000}?)\\}\\}", options: [.dotMatchesLineSeparators, .caseInsensitive])
    private static let field = try! NSRegularExpression(pattern: "(?:^|\\|)\\s*(name|wikipedia|wikidata)\\s*=([^|\\n]*)")
    static func key(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber } }

    public static func isVisited(_ s: Sight) -> Bool { visited(s.about ?? "") }
    static func visited(_ about: String) -> Bool { about.range(of: "\\b(castle|palace|fort|fortress|church|cathedral|basilica|chapel|monastery|abbey|temple|mosque|synagogue|shrine|museum|gallery|theatre|theater|opera|bridge|tower|monument|memorial|statue|fountain|square|market|garden|gardens|park|zoo|aquarium|lake|waterfall|gorge|canyon|cave|mountain|peak|hill|island|beach|viewpoint|ruins?|archaeological|heritage|landmark|lighthouse|old town|ski resort|spa)\\b", options: [.regularExpression, .caseInsensitive]) != nil }
    static func clean(_ s: String?) -> String { (s ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
    /// Only https addresses of the expected site are ever opened or loaded.
    static func safe(_ s: String?, _ site: String) -> URL? { s.flatMap(URL.init(string:)).flatMap { u in u.scheme == "https" && (u.host == site || u.host?.hasSuffix("." + site) == true) ? u : nil } }
}
