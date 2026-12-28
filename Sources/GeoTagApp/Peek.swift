import AppKit
import GeoTagCore
import ImageIO
import SwiftUI

/// The large preview while the pointer rests on a photo. Timing and look are FaceTag's; it lies beside the photos and lets clicks through.
@MainActor final class Peeker: ObservableObject {
    struct Peek: Identifiable { var id: String { photo.file + photo.stamp }; let photo: Photo, x: CGFloat, y: CGFloat; var image: CGImage?, sharp = false, shot = "" }
    @Published private(set) var peek: Peek?
    /// Right edge of the photo grid in the window. The preview starts there.
    var edge: CGFloat = 0
    /// On the Photos page the preview lies beside the grid; on a full-width page, in the half the pointer is not in.
    var beside = true
    /// Tests: a photo that counts as pointed at.
    var test: String?
    private var over: String?, opening: Task<Void, Never>?, closing: Task<Void, Never>?
    private let cache = NSCache<NSString, CGImage>(), queue = OperationQueue()
    init() { cache.countLimit = 40; queue.maxConcurrentOperationCount = 2; queue.qualityOfService = .userInitiated }

    func hover(_ p: Photo, _ folder: String, _ frame: CGRect) {
        guard over != p.file, p.state != .unreadable, UserDefaults.standard.object(forKey: "hover") as? Bool ?? true else { return }
        over = p.file; opening?.cancel(); closing?.cancel()
        // The next photo comes at once while a preview is open.
        let wait = peek == nil ? 250 : 80, path = folder + "/" + p.file, key = folder + p.file + p.stamp
        opening = Task {
            try? await Task.sleep(for: .milliseconds(wait)); if Task.isCancelled { return }
            // The small picture first, so there is something to see while the large one is read.
            let ready = cache.object(forKey: key as NSString); peek = Peek(photo: p, x: frame.midX, y: frame.midY, image: ready ?? Thumbs.shared.ready(key), sharp: ready != nil)
            async let line = Task.detached { Shot.line(path) }.value
            if ready == nil { let i = await large(path, key); if Task.isCancelled { return }; if let i { peek?.image = i }; peek?.sharp = true }
            let l = await line; if !Task.isCancelled { peek?.shot = l.isEmpty ? "No camera details in this photo" : l }
        }
    }
    func leave(_ file: String) {
        guard over == file else { return }; over = nil; opening?.cancel(); closing?.cancel()
        closing = Task { try? await Task.sleep(for: .milliseconds(150)); if !Task.isCancelled { peek = nil } }
    }
    func close() { opening?.cancel(); closing?.cancel(); over = nil; peek = nil }
    /// Not started if the pointer has moved on.
    private func large(_ path: String, _ key: String) async -> CGImage? {
        let op = BlockOperation(), out = Out()
        op.addExecutionBlock { [weak op] in
            guard op?.isCancelled == false else { return }
            autoreleasepool {
                guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return }
                func make(_ how: CFString) -> CGImage? { CGImageSourceCreateThumbnailAtIndex(s, 0, [how: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1800, kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }
                // The preview inside the photo is several times faster. Some files, such as panoramas, only have a tiny one.
                let i = make(kCGImageSourceCreateThumbnailFromImageIfAbsent); out.image = i.map { max($0.width, $0.height) >= 1000 } == true ? i : make(kCGImageSourceCreateThumbnailFromImageAlways) ?? i
            }
        }
        await withTaskCancellationHandler { await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in op.completionBlock = { c.resume() }; queue.addOperation(op) } } onCancel: { op.cancel() }
        if let i = out.image { cache.setObject(i, forKey: key as NSString) }; return out.image
    }
    private final class Out: @unchecked Sendable { var image: CGImage? }
}

private final class Spot { var frame = CGRect.zero }
private struct Peeks: ViewModifier {
    let photo: Photo, folder: String, peeker: Peeker
    @State private var spot = Spot()
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [spot] in spot.frame = $0; if let t = peeker.test, photo.file.contains(t) { peeker.hover(photo, folder, $0) } }
            .onContinuousHover { h in if case .active = h { peeker.hover(photo, folder, spot.frame) } else { peeker.leave(photo.file) } }
            .onDisappear { peeker.leave(photo.file) }
    }
}
extension View { func peeks(_ p: Photo, _ folder: String, _ k: Peeker) -> some View { modifier(Peeks(photo: p, folder: folder, peeker: k)) } }

struct PeekView: View {
    @ObservedObject var peeker: Peeker
    @EnvironmentObject var map: MapModel
    var body: some View {
        GeometryReader { g in
            if let k = peeker.peek {
                let me = g.frame(in: .global), half = me.midX, wide = peeker.beside ? g.size.width - peeker.edge + me.minX - 36 : g.size.width / 2 - 150, lines = photoFacts(k.photo, map.drafts[k.photo.file]), under = 58 + CGFloat(lines.count) * 17
                let room = CGSize(width: max(260, min(1000, wide)), height: max(160, min(760, g.size.height - under - 36)))
                let full = k.image.map { CGSize(width: $0.width, height: $0.height) } ?? CGSize(width: 3, height: 2), z = min(room.width / full.width, room.height / full.height)
                let s = CGSize(width: full.width * z, height: full.height * z), w = max(s.width, min(460, room.width)), h = s.height + under + 20
                VStack(alignment: .leading, spacing: 5) {
                    ZStack { Look.back; if let i = k.image { Image(decorative: i, scale: 1).resizable().interpolation(.high) }; if !k.sharp { ProgressView().controlSize(.small) } }.frame(width: s.width, height: s.height).frame(width: w)
                    Text((k.photo.file as NSString).lastPathComponent).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    // Always there, so nothing moves when it has been read.
                    Text(k.shot.isEmpty ? " " : k.shot).font(.caption).lineLimit(1)
                    ForEach(lines, id: \.text) { Text($0.text).font(.caption).foregroundStyle($0.warn ? Look.warn : Look.dim).lineLimit(1) }
                }
                .frame(width: w, alignment: .leading).padding(10).background(Look.panel, in: RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Look.raised)).shadow(radius: 12, y: 4)
                .position(x: peeker.beside ? peeker.edge - me.minX + 6 + (w + 20) / 2 : k.x > half ? (w + 20) / 2 + 230 : g.size.width - (w + 20) / 2 - 10, y: min(max(k.y - me.minY, h / 2 + 8), max(h / 2 + 8, g.size.height - h / 2 - 8)))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// "2025:06:08 13:26:51" as "8 Jun 2025, 13:26:51"
private func when(_ s: String) -> String {
    let p = s.split(separator: " "), d = p.first?.split(separator: ":").compactMap { Int($0) } ?? []
    guard p.count == 2, d.count == 3, (1...12).contains(d[1]) else { return s }; return "\(d[2]) \(Calendar.current.shortMonthSymbols[d[1] - 1]) \(d[0]), \(p[1])"
}
/// What the tooltip said before: time, where it is set or named, and anything odd.
func photoFacts(_ p: Photo, _ d: Drafts.Draft?) -> [(text: String, warn: Bool)] {
    var o: [(text: String, warn: Bool)] = [(p.taken.map { "Taken \(when($0))\(p.zone.map { ", time zone \($0)" } ?? "")" } ?? "No capture time", false)]
    if let d { o.append(("Set in GeoTag: \(d.text?.line ?? d.place.name ?? d.place.coordinates)", false)) }
    else if let f = p.shown, let q = Place(f.latitude, f.longitude) { o.append(("GPS \(q.coordinates)", false)) } else { o.append(("No location", false)) }
    if let n = p.names { o.append(("In the sidecar: \(n.line)", false)) }
    return o + p.notes.map { ($0, true) }
}
