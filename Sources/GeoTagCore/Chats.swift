import Foundation

/// One message of a chat about a photo.
public struct ChatLine: Codable, Equatable, Identifiable, Sendable {
    public struct Spot: Codable, Equatable, Identifiable, Sendable {
        public var id = UUID()
        public var place: Place, certainty: String, why: String, onMap: Bool
        public init(place: Place, certainty: String, why: String, onMap: Bool) { self.place = place; self.certainty = certainty; self.why = why; self.onMap = onMap }
    }
    public var id = UUID(), date = Date()
    public var mine: Bool, failed: Bool, text: String, spots: [Spot], note: String
    /// The user started over here: what is above is kept, but no longer sent.
    public var restart: Bool
    /// Pictures the user added to this message: names in GeoTag's ChatPictures folder.
    public var pictures: [String]?
    /// For a background search: how many places were known around the photos when it asked.
    public var known: Int?
    public init(mine: Bool = false, failed: Bool = false, text: String, spots: [Spot] = [], note: String = "", restart: Bool = false, pictures: [String]? = nil, known: Int? = nil) {
        self.known = known; self.pictures = pictures; self.mine = mine; self.failed = failed; self.text = text; self.spots = spots; self.note = note; self.restart = restart
    }
}

/// What was asked and answered about each photo, by folder and photo. "" is the chat with no photo selected.
/// Kept in GeoTag's own folder, never beside the photos.
public struct Chats {
    private struct File: Codable { var version = 1, chats: [String: [String: [ChatLine]]] = [:] }
    private var url: URL?, file = File()

    public static func file(beside store: URL) -> URL { store.deletingLastPathComponent().appendingPathComponent("Chats.json") }
    /// Kept in memory only.
    public init() {}
    /// A file that cannot be read is reported and never written over.
    public init(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            do { file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url)); guard file.version == 1 else { throw Problem("") } }
            catch { throw Problem("The saved chats cannot be read, so new chats are not saved. File: \(url.path)") }
        }
        self.url = url
    }

    private var folderOfPictures: URL? { url?.deletingLastPathComponent().appendingPathComponent("ChatPictures") }
    /// Keeps a picture the user added, for later reading. Returns its name.
    public func keep(_ jpeg: Data) throws -> String {
        guard let dir = folderOfPictures else { throw Problem("The picture was not saved, because chats are not being saved.") }
        let name = UUID().uuidString + ".jpg", to = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try jpeg.write(to: to, options: .atomic); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: to.path); return name
    }
    public func picture(_ name: String) -> URL? { name.contains("/") ? nil : folderOfPictures?.appendingPathComponent(name) }

    public func lines(_ folder: String, _ photo: String) -> [ChatLine] { file.chats[folder]?[photo] ?? [] }
    /// The part that is sent along with the next question: what came after the last restart.
    public func current(_ folder: String, _ photo: String) -> [ChatLine] { let l = lines(folder, photo); return l.lastIndex { $0.restart }.map { Array(l[($0 + 1)...]) } ?? l }
    public func has(_ folder: String, _ photo: String) -> Bool { !lines(folder, photo).isEmpty }
    /// The places to offer: those of the latest answer that named any, and what the photo search found, if an answer came after it.
    public func places(_ folder: String, _ photo: String) -> (latest: [ChatLine.Spot], searched: [ChatLine.Spot]) {
        let named = lines(folder, photo).filter { !$0.spots.isEmpty }
        guard let last = named.last else { return ([], []) }
        let search = named.last { $0.note.hasPrefix(PhotoSearch.mark) }
        return (last.spots, search.map { $0.id == last.id ? [] : $0.spots } ?? [])
    }

    /// Adds a message to the chat of each of these photos. If saving fails, it stays in memory.
    public mutating func add(_ line: ChatLine, _ folder: String, _ photos: [String]) throws {
        for p in photos { file.chats[folder, default: [:]][p, default: []].append(line) }
        try save()
    }
    /// Gives all these photos one chat: everything said about any of them, in order of time.
    public mutating func merge(_ folder: String, _ photos: [String]) throws {
        var seen: Set<UUID> = []
        let all = photos.flatMap { lines(folder, $0) }.filter { seen.insert($0.id).inserted }.enumerated().sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }.map(\.element)
        guard !all.isEmpty else { return }
        for p in photos { file.chats[folder, default: [:]][p] = all }
        try save()
    }
    /// Starts over for these photos, keeping what was said.
    public mutating func restart(_ folder: String, _ photos: [String]) throws {
        let some = photos.filter { !current(folder, $0).isEmpty }; guard !some.isEmpty else { return }
        try add(ChatLine(text: "New chat", restart: true), folder, some)
    }
    private func save() throws {
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(file).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch { throw Problem("The chat was not saved: \(error.localizedDescription)") }
    }
}
