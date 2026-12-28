import Foundation

/// What Wikidata and Wikipedia say about a place that was pinned by its name.
public struct Known: Equatable, Sendable {
    public var about: String?, text = "", page: URL?
    /// The language of the text, if it is not English.
    public var language: String?
    public var album = Album()
    /// Where Commons keeps the photos of exactly this place: its lead photo and its category.
    public struct Album: Equatable, Sendable { var lead: String?, category: String?; public init(lead: String? = nil, category: String? = nil) { self.lead = lead; self.category = category } }
}
/// A photo of a place from Wikimedia Commons.
public struct PlacePhoto: Identifiable, Equatable, Sendable {
    public var id: URL { image }
    public let title: String, image: URL, page: URL?, credit: String
    /// The same photo larger, where Commons has it.
    public var large: URL { URL(string: image.absoluteString.replacingOccurrences(of: "/500px-", with: "/1280px-")) ?? image }
}

extension Guide {
    private static func api(_ host: String, _ q: [String: String]) -> URL {
        var c = URLComponents(); c.scheme = "https"; c.host = host; c.path = "/w/api.php"
        c.queryItems = ["format": "json", "formatversion": "2"].merging(q) { $1 }.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }; return c.url!
    }
    /// Only words, so that nothing in a name works as a search command.
    static func words(_ s: String) -> String { String(s.map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").prefix(10).joined(separator: " ") }
    private static func near(_ name: String, _ p: Place, _ km: Double) -> String { "\(words(name)) nearcoord:\(Int(km * 1000))m,\(rounded(p).replacingOccurrences(of: "|", with: ","))" }
    static func itemsRequest(_ n: String, _ p: Place) -> URL { api("www.wikidata.org", ["action": "query", "list": "search", "srsearch": near(n, p, 1), "srlimit": "6"]) }
    static func picturesRequest(_ n: String, _ p: Place, km: Double) -> URL {
        files(["generator": "search", "gsrsearch": near(n, p, km), "gsrnamespace": "6", "gsrlimit": "10"])
    }

    private static func files(_ q: [String: String]) -> URL {
        api("commons.wikimedia.org", ["action": "query", "prop": "imageinfo", "iiprop": "url|mime|extmetadata", "iiurlwidth": "500", "iiextmetadatafilter": "Artist|LicenseShortName"].merging(q) { $1 })
    }
    /// Wikimedia reports a busy search as a normal answer with an error inside. That must not look like "nothing found".
    static func checked(_ d: Data) throws -> Data {
        struct R: Decodable { struct E: Decodable { let code: String? }; let error: E? }
        if let e = try? JSONDecoder().decode(R.self, from: d).error { throw Problem("the service answered: \(e.code ?? "error")") }; return d
    }
    /// Asks a second time after a pause, because the search is often busy only for a moment.
    private static func ask(_ u: URL) async throws -> Data {
        do { return try checked(try await load(u)) } catch let e as Limited { throw e } catch { try await Task.sleep(for: .seconds(3)); return try checked(try await load(u)) }
    }

    /// Nil if nothing there has exactly this name, in any language. Something similar is never shown in its place.
    public static func known(_ name: String, _ p: Place) async throws -> Known? {
        struct Found: Decodable { struct Q: Decodable { struct R: Decodable { let title: String }; let search: [R] }; let query: Q? }
        guard !words(name).isEmpty else { return nil }
        let ids = (try JSONDecoder().decode(Found.self, from: try await ask(itemsRequest(name, p))).query?.search ?? []).map(\.title).filter { $0.range(of: "^Q\\d+$", options: .regularExpression) != nil }; if ids.isEmpty { return nil }
        let d = try await ask(api("www.wikidata.org", ["action": "wbgetentities", "ids": ids.joined(separator: "|"), "props": "labels|descriptions|aliases|sitelinks|claims"]))
        guard let (id, about, wiki, title) = try item(name, d, order: ids) else { return nil }
        var k = Known(about: about); k.album = album(d, id); guard let wiki, let title else { return k }
        let t = try? await ask(api("\(wiki).wikipedia.org", ["action": "query", "titles": title, "prop": "extracts|info", "exintro": "1", "explaintext": "1", "inprop": "url", "redirects": "1"]))
        if let q = t.flatMap({ try? JSONDecoder().decode(Reply.self, from: $0) })?.query?.pages?.first { k.text = clean(q.extract); k.page = safe(q.fullurl, "wikipedia.org"); if wiki != "en" { k.language = Locale(identifier: "en").localizedString(forLanguageCode: wiki) ?? wiki } }
        return k
    }
    /// The item with this name, and the best Wikipedia article about it: English, or else in the language of the name.
    static func item(_ name: String, _ d: Data, order: [String]) throws -> (id: String, about: String?, wiki: String?, title: String?)? {
        struct V: Decodable { let value: String }; struct S: Decodable { let title: String }
        struct E: Decodable { let labels: [String: V]?, descriptions: [String: V]?, aliases: [String: [V]]?, sitelinks: [String: S]? }; struct R: Decodable { let entities: [String: E] }
        let all = try JSONDecoder().decode(R.self, from: d).entities, want = key(name)
        for id in order {
            guard let e = all[id] else { continue }
            let named = (e.labels ?? [:]).filter { key($0.value.value) == want }.map(\.key).sorted(), also = (e.aliases ?? [:]).filter { $0.value.contains { key($0.value) == want } }.map(\.key).sorted()
            let titled = (e.sitelinks ?? [:]).contains { key($0.value.title) == want }; guard !named.isEmpty || !also.isEmpty || titled else { continue }
            let wiki = (["en"] + named + also).first { $0.range(of: "^[a-z]{2,3}$", options: .regularExpression) != nil && e.sitelinks?[$0 + "wiki"] != nil }
            return (id, e.descriptions?["en"]?.value, wiki, wiki.flatMap { e.sitelinks?[$0 + "wiki"]?.title })
        }
        return nil
    }

    /// The lead photo and the category named in Wikidata. With no number, those of the only item in the answer.
    static func album(_ d: Data, _ id: String? = nil) -> Known.Album {
        struct V: Decodable { let text: String?; init(from d: Decoder) throws { text = try? d.singleValueContainer().decode(String.self) } }
        struct C: Decodable { struct S: Decodable { struct W: Decodable { let value: V? }; let datavalue: W? }; let mainsnak: S }
        struct E: Decodable { let claims: [String: [C]]? }; struct R: Decodable { let entities: [String: E] }
        let all = (try? JSONDecoder().decode(R.self, from: d).entities) ?? [:], c = (id.map { all[$0] } ?? all.values.first)?.claims
        func first(_ k: String) -> String? { c?[k]?.lazy.compactMap { $0.mainsnak.datavalue?.value?.text }.first { !$0.contains("|") } }
        return Known.Album(lead: first("P18"), category: first("P373"))
    }
    /// The same for an article in the English Wikipedia.
    public static func album(article: String) async throws -> Known.Album { album(try await ask(api("www.wikidata.org", ["action": "wbgetentities", "sites": "enwiki", "titles": article, "props": "claims"]))) }

    /// Photos kept under the place itself first. The search by name and position only adds to them when there are few.
    public static func pictures(_ name: String, _ p: Place, km: Double = 0.5, album a: Known.Album = .init()) async throws -> [PlacePhoto] {
        var out: [PlacePhoto] = []; func add(_ d: Data?) { for x in (d.flatMap { try? pictures($0) } ?? []) where !out.contains(where: { $0.title == x.title }) { out.append(x) } }
        if let f = a.lead { do { add(try await ask(files(["titles": "File:" + f]))) } catch let e as Limited { throw e } catch {} }
        if let c = a.category { do { add(try await ask(files(["generator": "categorymembers", "gcmtitle": "Category:" + c, "gcmtype": "file", "gcmlimit": "10"]))) } catch let e as Limited { if out.isEmpty { throw e }; return out } catch {} }
        if out.count < 3, !words(name).isEmpty { do { add(try await ask(picturesRequest(name, p, km: km))) } catch { if out.isEmpty { throw error } } }
        return Array(out.prefix(6))
    }
    static func pictures(_ d: Data) throws -> [PlacePhoto] {
        struct M: Decodable { let value: String? }; struct I: Decodable { let thumburl: String?, descriptionurl: String?, mime: String?, extmetadata: [String: M]? }
        struct P: Decodable { let title: String, index: Int?, imageinfo: [I]? }; struct Q: Decodable { let pages: [P]? }; struct R: Decodable { let query: Q? }
        return (try JSONDecoder().decode(R.self, from: d).query?.pages ?? []).sorted { ($0.index ?? 99) < ($1.index ?? 99) }.compactMap { p in
            guard let i = p.imageinfo?.first, ["image/jpeg", "image/png"].contains(i.mime ?? ""), let u = safe(i.thumburl, "wikimedia.org") else { return nil }
            func plain(_ k: String) -> String { let s = (i.extmetadata?[k]?.value ?? "").replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression); return clean([("&amp;", "&"), ("&quot;", "\""), ("&#039;", "'"), ("&lt;", "<"), ("&gt;", ">")].reduce(s) { $0.replacingOccurrences(of: $1.0, with: $1.1) }) }
            let t = p.title.split(separator: ":", maxSplits: 1).last.map(String.init) ?? p.title
            return PlacePhoto(title: (t as NSString).deletingPathExtension, image: u, page: safe(i.descriptionurl, "commons.wikimedia.org"), credit: [String(plain("Artist").prefix(80)), plain("LicenseShortName")].filter { !$0.isEmpty }.joined(separator: ", "))
        }.prefix(6).map { $0 }
    }
}
