import GeoTagCore
import SwiftUI

/// Laid out as FaceTag’s People page: a card for each place GeoTag suggests. A card opens its photos.
struct ConfirmView: View {
    @EnvironmentObject var map: MapModel
    @AppStorage("thumbs") private var thumbs = 1.0          // the Size slider
    @State private var ticked: Set<String> = []
    var body: some View {
        let rows = map.review, total = rows.reduce(0) { $0 + $1.files.count }, on = rows.filter { ticked.contains($0.id) }, chosen = on.reduce(0) { $0 + $1.files.count }
        let sure = rows.filter { $0.sure && !$0.own }, own = rows.filter(\.own), unsure = rows.filter { !$0.sure && $0.place != nil }, none = rows.filter { $0.place == nil }
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132 * thumbs), spacing: 14, alignment: .top)], alignment: .leading, spacing: 18) {
                Section { ForEach(sure) { card($0) } } header: {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Where is this?").font(.title2.bold())
                        Text(rows.isEmpty ? (map.looked.done < map.looked.total ? "Looking through your photos\u{2026}" : "Nothing to confirm. Set places on Photos, or let the photo search run.") : "\(total) photo\(total == 1 ? "" : "s") to confirm. Open a card to check its photos.").foregroundStyle(Look.dim)
                        Spacer()
                        if map.confirming > 0 { ProgressView().controlSize(.small); Text("Confirming, \(map.confirming) place\(map.confirming == 1 ? "" : "s") left").foregroundStyle(Look.dim).monospacedDigit() }
                        if !map.drafts.isEmpty { Button("Review \(map.drafts.count) Before Writing") { map.reviewPage() }.help("Opens Review XMPs: nothing is in your folder yet") }
                    }.padding(.top, 6)
                }
                if !own.isEmpty { Section { ForEach(own) { card($0) } } header: {
                    let n = own.reduce(0) { $0 + $1.files.count }
                    HStack(alignment: .firstTextBaseline) {
                        Text("From the camera").font(.title3.bold()); Text("\(n) photo\(n == 1 ? "" : "s") with GPS that is not in the .xmp yet, or has no place names.").foregroundStyle(Look.dim); Spacer()
                        Button("Select All") { ticked.formUnion(own.filter(\.sure).map(\.id)) }.help("Ticks these cards, except the grey ones GeoTag is less sure of; then press Confirm at the bottom")
                    }.padding(.top, 10)
                } }
                if !unsure.isEmpty { Section { ForEach(unsure) { card($0) } } header: { heading("Less sure", unsure, "Check the photos before you confirm") } }
                if !none.isEmpty { Section { ForEach(none) { card($0) } } header: { heading("No idea yet", none, "Open it and set them on the map") } }
            }.padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            if !on.isEmpty { HStack {
                Text("\(on.count) place\(on.count == 1 ? "" : "s")"); Button("Clear") { ticked = [] }.help("Deselect everything"); Spacer()
                Button("Confirm \(chosen) Photo\(chosen == 1 ? "" : "s")") { map.confirm(on); ticked = [] }.buttonStyle(Prominent()).disabled(!map.ready || map.naming || map.confirming > 0)
                    .help("Gives the photos of each selected place that place. Command-Z takes back one place at a time.")
            }.padding(12).background(Look.panel) }
        }
    }
    private func heading(_ title: String, _ rows: [Suggest.Row], _ hint: String) -> some View {
        let n = rows.reduce(0) { $0 + $1.files.count }
        return HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.bold()); Text("\(n) photo\(n == 1 ? "" : "s"). \(hint).").foregroundStyle(Look.dim); Spacer()
        }.padding(.top, 10)
    }
    private func card(_ r: Suggest.Row) -> some View {
        let n = r.files.count, note = n == 1 ? "1 photo" : "\(n) photos", cover = r.files[n / 2], on = ticked.contains(r.id)
        let name = map.title(r), hint = "\(name), \(note)\nClick to see the photos.\n\(r.why)", placed = r.place != nil
        return VStack(spacing: 4) {
            Button { map.open(r) } label: { Small(folder: map.folder, file: cover, side: 120 * thumbs) }.buttonStyle(.plain).help(hint).accessibilityLabel("\(name), \(note)")
                .overlay(alignment: .topTrailing) {
                    if placed { Button { ticked.formSymmetricDifference([r.id]) } label: { Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(.white, on ? Look.orange : .black.opacity(0.35)).shadow(color: .black.opacity(0.7), radius: 2) }
                        .buttonStyle(.plain).padding(6).accessibilityLabel("Select \(name)").help(on ? "Deselect this place" : "Select this place, to confirm several at once") }
                }
            Text(placed ? "\(name)?" : name).fontWeight(.medium).foregroundStyle(r.sure ? Look.orange : Look.dim).lineLimit(2).multilineTextAlignment(.center).help(hint)
            Text(note).font(.caption).foregroundStyle(Look.dim)
        }.frame(width: 132 * thumbs)
        .modifier(Hovered(photo: map.photo(cover), folder: map.folder, peeker: map.peeker))
        .task(id: r.id) { await map.lookUp(r) }
        .contextMenu {
            Button("Show the Photos") { map.open(r) }
            if placed { Button("Confirm \(note)") { map.confirm(r, Set(r.files)) }.disabled(!map.ready || map.naming || map.confirming > 0) }
        }
    }
}

private struct Hovered: ViewModifier {
    let photo: Photo?, folder: String, peeker: Peeker
    func body(content: Content) -> some View { if let photo { content.peeks(photo, folder, peeker) } else { content } }
}

private struct Small: View {
    let folder: String, file: String, side: CGFloat
    @State private var image: CGImage?
    var body: some View {
        Color.clear.frame(width: side, height: side).overlay { if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } }
            .background(Look.panel).clipShape(RoundedRectangle(cornerRadius: 3)).contentShape(Rectangle())
            .task(id: file) { let i = await Thumbs.shared.load(folder + "/" + file, folder + file); if !Task.isCancelled { image = i } }
    }
}

/// One place’s photos by themselves, as a group of faces is opened in FaceTag: all selected, a click takes one out.
struct OpenedRow: View {
    @EnvironmentObject var map: MapModel
    let row: Suggest.Row, showMap: () -> Void
    @AppStorage("thumbs") private var thumbs = 1.0
    var body: some View {
        let set = Set(row.files), shown = GeoTagCore.Timeline.together(map.photos.filter { set.contains($0.file) }, map.groups), n = map.picked.intersection(set).count
        VStack(spacing: 0) {
            Text(row.why).font(.callout).foregroundStyle(Look.dim).lineLimit(2).help(row.why).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 8)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130 * thumbs), spacing: 10)], spacing: 10) {
                    ForEach(shown) { p in
                        Cell(photo: p, picked: map.picked.contains(p.file), draft: map.drafts[p.file], asked: map.chats.has(map.folder, p.file), group: map.groupNumber[p.file], peeker: map.peeker)
                            .opacity(map.picked.contains(p.file) ? 1 : 0.45)
                    }
                }.padding(16)
            }
            Divider()
            HStack {
                Text("\(n) of \(shown.count) selected").monospacedDigit()
                Button("All") { if let t = textBeingTyped(), !t.string.isEmpty { t.selectAll(nil) } else { map.picked = set } }.keyboardShortcut("a").help("Select every photo shown here")
                Button("None") { map.picked = [] }.help("Select nothing")
                Spacer()
                let old = map.picked.intersection(set).filter { map.photo($0).map(map.doubtful) ?? false }
                if !old.isEmpty { Button("Camera Is Right for \(old.count)") { map.confirmCamera(old) }.disabled(!map.ready || map.naming || map.confirming > 0).help("The camera\u{2019}s position is doubtful. This confirms it anyway, for the selected photos.") }
                if row.place == nil {
                    Button("Set \(n) on Map", action: showMap).buttonStyle(Prominent()).disabled(n == 0).help("Takes the selected photos to the Photos page, to place the pin and set it")
                } else {
                Button("Show on Map", action: showMap).help("Shows the selected photos and this place on the Photos page")
                Button("Confirm \(n) Photo\(n == 1 ? "" : "s")") { map.confirm(row, map.picked.intersection(set)) }.buttonStyle(Prominent()).disabled(n == 0 || !map.ready || map.naming || map.confirming > 0)
                    .help("Gives this place to the selected photos. Command-Z takes it back.")
                }
            }.padding(12).background(Look.panel)
        }
        .background(Look.back).background(Button("") { map.back() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true))
    }
}
