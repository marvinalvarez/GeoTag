import Foundation

extension Scan {
    public var summary: String {
        var o = ["Folder: \(folder)", "Status: \(cancelled ? "cancelled" : complete ? "complete" : "incomplete, some files could not be listed")", String(format: "Time: %.1f s", ended.timeIntervalSince(started)), "", "Photos: \(photos.count)"]
        o += GPSState.allCases.map { "  \($0.title): \(count($0))" }
        o += ["Camera GPS more than \(Int(Scanner.old)) s from the photo's time: \(photos.filter { abs($0.fixAge ?? 0) > Scanner.old }.count)", "Time zones: " + Dictionary(grouping: photos) { $0.zone ?? "none" }.map { "\($0.key) \($0.value.count)" }.sorted().joined(separator: ", "),
              "Sidecars without a photo: \(orphans.count)", "Other files: \(others), links not followed: \(links)", "", "Read-only scan: nothing was written in this folder."]
        return o.joined(separator: "\n")
    }
    private func n(_ d: Double?, _ digits: Int) -> String { d.map { String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "" }

    public var csv: String {
        func q(_ s: String) -> String { "\"" + ("=+-@".contains(s.first ?? " ") ? "'" + s : s).replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return "file,state,taken,time_zone,camera_latitude,camera_longitude,camera_altitude,sidecar_latitude,sidecar_longitude,sidecar_altitude,metres_apart,fix_age_seconds,sidecar,notes\n" + photos.map { p in
            let c = p.camera.fix, s = p.sidecar.fix
            return [q(p.file), p.state.rawValue, q(p.taken ?? ""), p.zone.map { "\"\($0)\"" } ?? "", n(c?.latitude, 7), n(c?.longitude, 7), n(c?.altitude, 2), n(s?.latitude, 7), n(s?.longitude, 7), n(s?.altitude, 2), n(p.apart, 1), n(p.fixAge, 1), q(p.xmp ?? ""), q(p.notes.joined(separator: "; "))].joined(separator: ",")
        }.joined(separator: "\n") + "\n"
    }

    /// Saves the list. Refuses a place inside the scanned folder, and never replaces a file.
    public func export(to path: String) throws {
        let u = URL(fileURLWithPath: path); guard let r = realpath(u.deletingLastPathComponent().path, nil) else { throw Problem("that folder does not exist") }
        let dir = String(cString: r); free(r)
        // Compared by file number as well, because one folder can be spelled in several ways.
        func id(_ p: String) -> String? { var s = stat(); return stat(p, &s) == 0 ? "\(s.st_dev):\(s.st_ino)" : nil }
        var p = dir; while true { if id(p) == id(folder) { throw Problem("choose a place outside the photo folder") }; if p == "/" { break }; p = (p as NSString).deletingLastPathComponent }
        do { try Data(csv.utf8).write(to: URL(fileURLWithPath: dir + "/" + u.lastPathComponent), options: .withoutOverwriting) }
        catch CocoaError.fileWriteFileExists { throw Problem("\(u.lastPathComponent) already exists; choose another name") }
    }
}
