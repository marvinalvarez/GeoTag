import AppKit
import GeoTagCore
import ImageIO
import MapKit
import SwiftUI

/// Laid out as FaceTag’s Review XMPs: the last look at every sidecar before it is written.
struct WriteView: View {
    @EnvironmentObject var model: Model
    @EnvironmentObject var map: MapModel
    @State private var show = Show.write
    @State private var at: String?          // the row that is shown at the right
    @State private var ask = false
    @State private var askUndo = false

    enum Show { case write, alone, same
        func has(_ s: Change.Status) -> Bool { switch self { case .write: s == .create || s == .update; case .alone: s == .refused; case .same: s == .same } } }

    var body: some View {
        let items = model.changes ?? [], rows = items.filter { show.has($0.status) }, to = items.filter { Show.write.has($0.status) }
        let made = items.filter { $0.status == .create }.count, alone = items.filter { Show.alone.has($0.status) }.count
        VStack(alignment: .leading, spacing: 0) {
            header(items)
            Divider()
            if model.changes != nil {
                HSplitView {
                    VStack(spacing: 0) {
                        Picker("Show", selection: $show) { Text("To write (\(to.count))").tag(Show.write); Text("Left alone (\(alone))").tag(Show.alone); Text("Done (\(items.count - to.count - alone))").tag(Show.same) }
                            .pickerStyle(.segmented).labelsHidden().padding(10).help("Files that will be written, files GeoTag leaves alone, and files that are already right")
                        if rows.isEmpty { ContentUnavailableView(show == .write ? "Nothing to write" : "None", systemImage: "checkmark.circle", description: Text(show == .write ? "Every location you set is in its .xmp file, or none is set yet." : "")).frame(maxHeight: .infinity) }
                        else { List(rows, selection: $at) { row($0).tag($0.id) }.scrollContentBackground(.hidden) }
                    }.frame(minWidth: 330, idealWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                    if let c = rows.first(where: { $0.id == at }) {
                        VSplitView {
                            ReviewPhoto(change: c, files: rows.compactMap { $0.photos.first?.file }).frame(minHeight: 200, idealHeight: 420, maxHeight: .infinity)
                            SidecarPreview(change: c).frame(minHeight: 150, idealHeight: 280, maxHeight: .infinity)
                        }.frame(minWidth: 420, idealWidth: 640, maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
                    }
                }
                Divider()
                HStack {
                    Text("\(made) new, \(to.count - made) updated, \(alone) left alone"); Spacer()
                    Button("Undo All\u{2026}") { askUndo = true }.disabled(to.isEmpty || !model.canWrite).help("Forget the locations that were going to be written to these files")
                    Button("Write \(to.count) XMP File\(to.count == 1 ? "" : "s")\u{2026}") { ask = true }.buttonStyle(Prominent()).disabled(to.isEmpty || !model.canWrite).help("Writes the files listed above, after you confirm")
                }.padding(12).background(Look.panel)
                .confirmationDialog("Forget the locations for \(to.count) file\(to.count == 1 ? "" : "s")?", isPresented: $askUndo) { Button("Forget Them", role: .destructive) { map.discard(Set(to.flatMap { $0.photos.map(\.file) })) } } message: { Text("No file changes. Command-Z brings them back.") }
                .confirmationDialog("Write \(to.count) XMP file\(to.count == 1 ? "" : "s") in \u{201c}\(folderName)\u{201d}?", isPresented: $ask) { Button("Write \(to.count) XMP File\(to.count == 1 ? "" : "s")") { model.write(items) } } message: { Text(warning(to)) }
            } else {
                ContentUnavailableView(model.planning ? "Working out the changes\u{2026}" : "No preview yet", systemImage: "eye", description: Text("Nothing is written until you say so.")).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle("Review XMPs")
        .onAppear { model.replaceNames = false; model.plan(); choose(rows) }
        // Another program may have changed the files while this window was not in front.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.plan() }
        .onChange(of: map.drafts) { model.plan() }
        .onChange(of: model.busy) { _, busy in if !busy { model.plan() } }
        .onChange(of: rows.map(\.id)) { choose(rows) }
        .onChange(of: at) { follow(rows) }
    }
    private var folderName: String { ((model.scan?.folder ?? "") as NSString).lastPathComponent }
    /// The first row, when the one shown is not in the list.
    private func choose(_ rows: [Change]) { if !rows.contains(where: { $0.id == at }) { at = rows.first?.id }; follow(rows) }
    /// The chat is about the photo of the row.
    private func follow(_ rows: [Change]) { if map.large == nil, let c = rows.first(where: { $0.id == at }) { map.picked = Set(c.photos.map(\.file)) } }
    private func warning(_ to: [Change]) -> String {
        let one = to.filter(\.fromCaptureOne).count
        return "You can undo this under Reports.\n\nIf these photos are in LightCraft, save their metadata there first. After writing, load the metadata in LightCraft before editing them."
            + (one > 0 ? "\n\nCapture One saved \(one) of these sidecars last. If it has those photos, it may not show the new location, or may write over it." : "")
            + "\n\nFaceTag cannot undo its own changes to a sidecar after GeoTag has edited it, so finish naming faces first."
    }

    private func header(_ items: [Change]) -> some View {
        let had = items.filter { c in Show.write.has(c.status) && !c.namesOnly && c.photos.contains { p in p.shown.flatMap { Place($0.latitude, $0.longitude) }.map { c.place.distance($0) > 2 } ?? false } }.count, high = items.filter { $0.keepsAltitude && Show.write.has($0.status) }.count, kept = items.filter(\.keepsText).count
        return VStack(alignment: .leading, spacing: 8) {
            Text("Writes the locations and place names you confirmed to .xmp files next to your photos. Photos themselves are never changed.").foregroundStyle(Look.dim)
            if let s = model.scan {
                HStack(spacing: 10) {
                    Text((s.folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head).textSelection(.enabled)
                    Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: s.folder)) }.buttonStyle(.link).font(.caption)
                    Button("Refresh Preview") { model.plan() }.disabled(model.busy || model.planning).help("Works out the changes again. Nothing is written.")
                    if model.planning { ProgressView().controlSize(.small) }
                }
            }
            if had > 0 { Text("\(had) file\(had == 1 ? "" : "s"): the photo already has GPS inside it. That stays, and the sidecar gets the new location.").font(.callout).foregroundStyle(Look.warn) }
            if high > 0 { Text("\(high) keep the camera\u{2019}s altitude, because the new location has none.").font(.callout).foregroundStyle(Look.dim) }
            if !map.outdated.isEmpty { Text("\(map.outdated.count) photos changed after you set their location. They are not included.").font(.callout).foregroundStyle(Look.warn) }
            if kept > 0 || model.replaceNames { Toggle(model.replaceNames ? "Replacing the place names already in the sidecars" : "Replace the place names already in \(kept) sidecar\(kept == 1 ? "" : "s")", isOn: Binding(get: { model.replaceNames }, set: { model.replace($0) })).toggleStyle(.checkbox) }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ c: Change) -> some View {
        let note = [c.text?.line ?? "", c.text?.line.isEmpty == false ? "" : c.place.name ?? c.place.coordinates, c.note].filter { !$0.isEmpty }.joined(separator: ". ")
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(c.sidecar).lineLimit(1).truncationMode(.middle)
                Text(note).font(.caption).foregroundStyle(Look.dim).lineLimit(2)
            }
            Spacer()
            if Show.write.has(c.status) { Button("Undo") { map.discard(Set(c.photos.map(\.file))) }.controlSize(.small).disabled(!model.canWrite).help("Forget the location that was going to be written to this file. Command-Z brings it back.") }
            Text(c.status == .create ? "New" : c.status == .update ? "Update" : c.status == .same ? "Correct" : "Left alone").font(.caption)
                .foregroundStyle(c.status == .create ? Look.good : c.status == .update ? Look.text : c.status == .refused ? Look.warn : Look.dim)
        }.padding(.vertical, 2).help(([c.sidecar, c.note].filter { !$0.isEmpty }).joined(separator: "\n"))
    }
}

/// The photo and, beside it, where it will be said to have been taken.
private struct ReviewPhoto: View {
    @EnvironmentObject var map: MapModel
    let change: Change, files: [String]
    @State private var image: CGImage?
    @State private var camera: MapCameraPosition = .automatic
    var body: some View {
        HStack(spacing: 1) {
            ZStack { Look.back; if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFit() } else { ProgressView().controlSize(.small) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                .onTapGesture(count: 2) { if let f = change.photos.first?.file { map.enlarge(f, among: files) } }.help("Double-click to see it large")
            Map(position: $camera) { Marker(change.text?.sub.isEmpty == false ? change.text!.sub : change.place.name ?? "", systemImage: "mappin", coordinate: change.place.point).tint(.red) }
                .mapControls { MapScaleView(); MapZoomStepper() }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: change.place, initial: true) { camera = .region(MKCoordinateRegion(center: change.place.point, latitudinalMeters: 1500, longitudinalMeters: 1500)) }
        .task(id: change.id) {
            image = nil; guard let p = change.photos.first, p.state != .unreadable else { return }
            let path = map.folder + "/" + p.file
            image = Thumbs.shared.ready(map.folder + p.file + p.stamp)
            // Passing over rows quickly reads nothing large.
            try? await Task.sleep(for: .milliseconds(150)); if Task.isCancelled { return }
            let i = await Task.detached { () -> CGImage? in
                guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageIfAbsent: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary)
            }.value
            if !Task.isCancelled, let i { image = i }
        }
    }
}

/// One sidecar: what changes, and the exact text of the file.
private struct SidecarPreview: View {
    @EnvironmentObject var model: Model
    @EnvironmentObject var map: MapModel
    let change: Change
    @State private var what: Writer.Preview?
    @State private var problem = ""
    @AppStorage("rawSidecar") private var raw = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text((change.sidecar as NSString).lastPathComponent).font(.headline).textSelection(.enabled)
                    Spacer()
                    Button("Change on Map") { map.picked = Set(change.photos.map(\.file)); map.showOnMap(change.place) }.help("Opens the Photos page with this photo selected, to set another place")
                }
                if change.photos.count > 1 { Text("For \(change.photos.map { ($0.file as NSString).lastPathComponent }.joined(separator: " and "))").font(.callout).foregroundStyle(Look.dim) }
                if change.status == .refused { Label(change.note, systemImage: "exclamationmark.triangle").foregroundStyle(Look.warn) }
                else {
                    if change.status != .same { Label(change.namesOnly ? "Adds place names. The position is not changed." : "Sets the location\(change.text == nil ? "" : " and place names")", systemImage: "plus.circle").foregroundStyle(Look.good) }
                    if !change.note.isEmpty { Text(change.note).foregroundStyle(Look.dim) }
                }
                if !problem.isEmpty { Text(problem).foregroundStyle(Look.warn) }
                if let w = what {
                    Text(change.status == .create ? "New file" : change.status == .update ? "File after the update; changes are green" : "File now").font(.caption.weight(.semibold)).foregroundStyle(Look.dim)
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 7) {
                        ForEach(w.fields) { f in GridRow {
                            Text(f.label).foregroundStyle(Look.dim).gridColumnAlignment(.trailing)
                            VStack(alignment: .leading, spacing: 1) {
                                if !f.value.isEmpty { Text(f.value).foregroundStyle(change.status == .update && f.was != nil ? Look.good : Look.text) }
                                if let old = f.was, !old.isEmpty { Text(old).strikethrough().foregroundStyle(Look.dim) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        } }
                    }.textSelection(.enabled).padding(12).background(Look.panel, in: RoundedRectangle(cornerRadius: 6))
                    if !w.other.isEmpty { Text("Also in the file, left as it is: \(w.other.joined(separator: ", "))").font(.caption).foregroundStyle(Look.dim) }
                    if let text = w.new ?? w.old {
                        Button(raw ? "Hide raw file" : "Show raw file") { raw.toggle() }.buttonStyle(.link).font(.caption).help("The exact text of the .xmp file")
                        if raw {
                            let was = Set((w.old ?? "").components(separatedBy: .newlines)), lines = Array(text.components(separatedBy: .newlines).prefix(600).enumerated())
                            VStack(alignment: .leading, spacing: 1) { ForEach(lines, id: \.offset) { l in Text(l.element.isEmpty ? " " : l.element).foregroundStyle(change.status == .update && !was.contains(l.element) ? Look.good : Look.text) } }
                                .font(.caption.monospaced()).textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Look.panel, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }.background(Look.back)
        // Worked out again when the plan changes what would be written.
        .onChange(of: change.id) { what = nil; problem = "" }
        .task(id: "\(change.id) \(change.status.rawValue) \(change.place.coordinates) \(change.text?.line ?? "") \(model.replaceNames)") {
            guard let folder = model.scan?.folder else { return }
            let c = change, u = model.runsAt
            let r = await Task.detached { Result { try Writer(u).preview(folder, c) } }.value
            if Task.isCancelled { return }
            switch r { case .success(let p): what = p; problem = ""; case .failure(let e): what = nil; problem = "\(e)" }
        }
    }
}
