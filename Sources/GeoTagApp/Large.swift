import AVKit
import AppKit
import GeoTagCore
import ImageIO
import SwiftUI

/// One photo filling the window, as FaceTag’s maximized preview: Back or Esc closes it, the arrow keys walk, a pinch zooms.
/// While it is open this photo is the selection, so the chat and Confirm are about it.
struct LargeView: View {
    @EnvironmentObject var map: MapModel
    let file: String
    @State private var image: CGImage?
    @State private var shot = ""
    @State private var zoom: CGFloat = 1
    @State private var pan = CGSize.zero
    @State private var pinch: (z: CGFloat, o: CGSize)?
    @State private var room = CGSize.zero
    @State private var fit = CGSize.zero
    @State private var monitors: [Any] = []
    @State private var over = false          // the pointer is on the photo

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { map.shrink() } label: { Label("Back", systemImage: "chevron.left") }.help("Back to the photos (Esc)")
                Spacer()
                if let at = map.largeAt { Text("\(at.index + 1) of \(at.count)").monospacedDigit().foregroundStyle(Look.dim) }
                Button { map.walk(-1) } label: { Image(systemName: "arrow.left") }.disabled(map.largeAt?.index == 0).accessibilityLabel("Previous photo").help("Previous photo (left arrow)")
                Button { map.walk(1) } label: { Image(systemName: "arrow.right") }.disabled(map.largeAt.map { $0.index == $0.count - 1 } ?? true).accessibilityLabel("Next photo").help("Next photo (right arrow)")
            }
            if map.photo(file)?.isVideo == true { Player(path: map.folder + "/" + file).id(file).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else { GeometryReader { g in picture(g.size) } }
            if let p = map.photo(file) { info(p) }
        }
        .padding(16).background(Look.back)
        .onAppear { listen() }.onDisappear { monitors.forEach(NSEvent.removeMonitor); monitors = [] }
        .task(id: file) { await load() }
    }

    private func picture(_ size: CGSize) -> some View {
        let full = image.map { CGSize(width: $0.width, height: $0.height) } ?? CGSize(width: 3, height: 2)
        let z = min(size.width / full.width, size.height / full.height), s = CGSize(width: full.width * z, height: full.height * z), off = clamp(pan, s, size, zoom)
        return ZStack {
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).frame(width: s.width * zoom, height: s.height * zoom).offset(x: off.width, y: off.height) }
            else { ProgressView().controlSize(.small) }
        }
        .frame(width: size.width, height: size.height).clipped().contentShape(Rectangle())
        .onChange(of: size, initial: true) { room = size }.onChange(of: s, initial: true) { fit = s }
        .onHover { over = $0 }
        .onTapGesture(count: 2) { map.shrink() }
        .simultaneousGesture(MagnifyGesture()
            .onChanged { v in
                let start = pinch ?? (z: zoom, o: pan)
                if pinch == nil { pinch = start }
                let nz = min(max(start.z * v.magnification, 1), 8), p = v.startLocation, c = CGPoint(x: size.width / 2, y: size.height / 2), r = nz / start.z
                zoom = nz
                pan = clamp(CGSize(width: r * start.o.width + (1 - r) * (p.x - c.x), height: r * start.o.height + (1 - r) * (p.y - c.y)), s, size, nz)
            }
            .onEnded { _ in pinch = nil })
    }
    private func clamp(_ p: CGSize, _ s: CGSize, _ room: CGSize, _ z: CGFloat) -> CGSize {
        let x = max(0, (s.width * z - room.width) / 2), y = max(0, (s.height * z - room.height) / 2)
        return CGSize(width: min(max(p.width, -x), x), height: min(max(p.height, -y), y))
    }

    private func info(_ p: Photo) -> some View {
        let s = map.located(p) ? nil : map.suggestions([p.file]).first, n = map.picked.count
        return VStack(spacing: 3) {
            Text((p.file as NSString).lastPathComponent).fontWeight(.semibold).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            Text(shot.isEmpty ? " " : shot).font(.caption).lineLimit(1)
            ForEach(photoFacts(p, map.drafts[p.file]), id: \.text) { Text($0.text).font(.caption).foregroundStyle($0.warn ? Look.warn : Look.dim).lineLimit(1) }
            // The same height with and without a suggestion, so the photo does not move while walking.
            HStack(spacing: 10) {
                if let s {
                    Text("\u{2248} \(s.name)").foregroundStyle(s.strong ? Look.good : Look.dim).lineLimit(1).help(s.why)
                    Button("Show on Map") { map.showOnMap(s.place) }.help("Shows this place on the Photos page")
                    Button(n > 1 ? "Confirm for \(n) Photos" : "Confirm") { map.assign(at: s.place) }.buttonStyle(Prominent()).disabled(n == 0 || !map.ready || map.naming)
                        .help("Gives this place to \(n > 1 ? "this photo and its group" : "this photo"). Command-Z takes it back.")
                }
            }.frame(height: 30)
        }
    }

    private func load() async {
        zoom = 1; pan = .zero; pinch = nil; shot = ""
        guard let p = map.photo(file), p.state != .unreadable else { image = nil; return }
        let path = map.folder + "/" + p.file
        if p.isVideo { image = nil; let l = await Task.detached { Movie.line(path) }.value; if !Task.isCancelled { shot = l.isEmpty ? "No camera details in this video" : l }; return }
        // The small picture first, so there is something to see while the large one is read.
        image = Thumbs.shared.ready(map.folder + p.file + p.stamp)
        async let line = Task.detached { Shot.line(path) }.value
        let big = await Task.detached { Self.read(path) }.value
        if Task.isCancelled { return }; if let big { image = big }
        let l = await line; if !Task.isCancelled { shot = l.isEmpty ? "No camera details in this photo" : l }
    }
    private nonisolated static func read(_ path: String) -> CGImage? {
        // The preview inside a RAW file is much faster than reading the RAW; some are too small to zoom into.
        autoreleasepool { Picture.read(path, max: 5000, atLeast: 2400) }
    }

    /// Esc closes, the arrow keys walk, scrolling moves a zoomed photo. Keys belong to the text while something is typed.
    private func listen() {
        guard monitors.isEmpty else { return }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in
            nonisolated(unsafe) let k = e        // these always come on the main thread
            return MainActor.assumeIsolated { key(k) } ? nil : e
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { e in
            nonisolated(unsafe) let k = e
            return MainActor.assumeIsolated { scroll(k) } ? nil : e
        }) { monitors.append(m) }
    }
    private func key(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]), let w = e.window, NSApp.modalWindow == nil, w.attachedSheet == nil, !w.isSheet,
              (w.firstResponder as? NSTextView)?.string.isEmpty ?? true else { return false }
        switch e.keyCode { case 53: map.shrink(); case 49 where map.photo(file)?.isVideo == true: play(w.contentView); case 123, 126: map.walk(-1); case 124, 125: map.walk(1); default: return false }
        return true
    }
    /// Space starts and stops the video, wherever the pointer is.
    private func play(_ v: NSView?) {
        if let p = (v as? AVPlayerView)?.player { if p.timeControlStatus == .paused { if let i = p.currentItem, i.currentTime() >= i.duration { p.seek(to: .zero) }; p.play() } else { p.pause() } }
        else { v?.subviews.forEach(play) }
    }
    /// Elsewhere, such as over the chat, scrolling stays what it was.
    private func scroll(_ e: NSEvent) -> Bool {
        guard zoom > 1, over else { return false }
        pan = clamp(CGSize(width: pan.width + e.scrollingDeltaX, height: pan.height + e.scrollingDeltaY), fit, room, zoom)
        return true
    }
}
