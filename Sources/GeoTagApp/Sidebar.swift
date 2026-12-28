import AppKit
import GeoTagCore
import SwiftUI

/// Laid out as FaceTag’s sidebar, so that the two can become one app: pages, folders, then size and hover at the bottom.
struct Sidebar: View {
    @EnvironmentObject var model: Model
    @EnvironmentObject var map: MapModel
    @AppStorage("hover") private var hover = true
    @AppStorage("thumbs") private var thumbs = 1.0
    var body: some View {
        List(selection: Binding<Page?>(get: { model.page }, set: { if let p = $0 { model.page = p } })) {
            Label("To Confirm", systemImage: "checkmark.circle").badge(map.review.filter { $0.place != nil }.count).tag(Page.confirm).help("Every photo without a location, by suggested place. The number is how many places wait for you.")
            Label("Photos", systemImage: "photo.on.rectangle").badge(map.missingAll).tag(Page.map).help("All photos and the map. The number is how many have no location.")
            Label("List", systemImage: "list.bullet").tag(Page.list).help("Every photo with what its GPS and sidecar say")
            Label("Review XMPs", systemImage: "square.and.pencil").badge(map.drafts.count).tag(Page.write).help("The last look before the locations are written to .xmp files beside your photos. The number is how many photos wait.")
            Label("Reports", systemImage: "doc.text").tag(Page.reports).help("What was written, and undo for writes")
            Section("Folders") {
                if let s = model.scan { folder(s) }
                Button { model.choose() } label: { Label("Scan Folder\u{2026}", systemImage: "plus") }.buttonStyle(.plain).disabled(model.busy).help("Choose a folder of photos. Photos are only read.")
            }
        }
        .scrollContentBackground(.hidden).background(Look.back)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if model.busy {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: Double(model.done), total: Double(max(model.total, 1))).controlSize(.small)
                        HStack { Text("\(model.done) of \(model.total)").monospacedDigit(); Spacer(); Button("Cancel") { model.cancel() }.controlSize(.small) }
                    }.font(.caption).padding(.horizontal, 14).padding(.top, 8)
                }
                if model.scan != nil { SearchStatus(search: model.search).font(.caption).padding(.horizontal, 14).padding(.top, 8) }
                if !map.drafts.isEmpty { Button("\(map.drafts.count) not written yet: review") { model.page = .write }.buttonStyle(.link).font(.caption).padding(.horizontal, 14).padding(.top, 8).help("Opens Review XMPs") }
                HStack(spacing: 8) { Text("Size"); Slider(value: $thumbs, in: 0.8...2).accessibilityLabel("Thumbnail size") }.controlSize(.small).padding(.horizontal, 14).padding(.top, 8).help("How large the thumbnails are")
                Toggle("Hover", isOn: $hover).toggleStyle(.switch).controlSize(.small).padding(.horizontal, 14).padding(.top, 8)
                    .help("Off: resting the pointer on a photo shows no large preview. Tooltips stay.").onChange(of: hover) { if !hover { map.peeker.close() } }
                Text("GeoTag \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")").font(.caption).foregroundStyle(Look.dim).textSelection(.enabled).padding(.horizontal, 14).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                    .help("The version you are using. Photo files are never changed.")
            }.background(Look.back)
        }
    }
    private func folder(_ s: Scan) -> some View {
        let all = map.photos.count, have = all - map.missingAll
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text((s.folder as NSString).lastPathComponent).lineLimit(2)
                    Text((s.folder as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(Look.dim).lineLimit(1).truncationMode(.head)
                    Text("\(have) of \(all) have a location").font(.caption).foregroundStyle(Look.dim)
                    if !s.complete { Text(s.cancelled ? "Scan cancelled: list incomplete" : "\(s.unlisted.count) items could not be listed").font(.caption).foregroundStyle(Look.warn) }
                    if !s.orphans.isEmpty { Text("\(s.orphans.count) sidecars without a photo").font(.caption).foregroundStyle(Look.dim).help(s.orphans.prefix(40).joined(separator: "\n")) }
                }
                Spacer(minLength: 0)
                Menu { actions(s) } label: { Image(systemName: "ellipsis.circle").foregroundStyle(Look.dim) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Actions for this folder").help("Scan again, export the list, show in Finder, remove from the list")
            }
            ProgressView(value: Double(have), total: Double(max(all, 1))).controlSize(.small).accessibilityLabel("\(have) of \(all) have a location")
        }.help(s.folder).contextMenu { actions(s) }
    }
    @ViewBuilder private func actions(_ s: Scan) -> some View {
        Button("Scan Again") { model.start(s.folder) }.disabled(model.busy)
        Button("Export List\u{2026}") { model.export() }.disabled(model.busy)
        Button("Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: s.folder)) }
        Divider()
        Button("Remove from List") { model.removeFolder() }.disabled(model.busy || model.step != nil).help("Takes this folder off the list. Your photos, sidecars and what GeoTag saved for it are kept.")
    }
}
