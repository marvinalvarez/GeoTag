import AppKit
import GeoTagCore
import SwiftUI

/// Where the window shown while writing is.
enum Step { case writing(Int, Int), finished(Run), failed(String) }

extension Model {
    var canWrite: Bool { !busy && !planning && !map.filling && step == nil && scan?.cancelled == false && !map.drafts.isEmpty }

    /// The review page. Nothing is written there until it is confirmed.
    func preview() { page = .write; plan() }
    func replace(_ on: Bool) { replaceNames = on; plan() }
    /// Works out every change again. Writes nothing.
    func plan() {
        guard let scan, !busy else { return }
        turn += 1; let mine = turn, d = map.drafts, u = runsAt, r = replaceNames; planning = true
        Task.detached(priority: .userInitiated) { let c = Writer(u).plan(scan, d, replaceText: r); await MainActor.run { if mine == self.turn { self.changes = c; self.planning = false } } }
    }
    /// Writes what was previewed. If a file has been changed since, nothing is written: the preview is brought up to date first.
    func write(_ all: [Change]) {
        guard canWrite, let scan else { return }
        turn += 1; let mine = turn, d = map.drafts, u = runsAt, r = replaceNames; planning = true
        Task.detached(priority: .userInitiated) {
            let now = Writer(u).plan(scan, d, replaceText: r), stale = Writer.stale(all, now)
            await MainActor.run {
                guard mine == self.turn else { return }
                self.planning = false
                if stale.isEmpty { self.writeNow(all) }
                else { self.changes = now; self.map.message = "\(stale.count) file\(stale.count == 1 ? "" : "s") changed after the preview was made, for example by FaceTag. Nothing was written. The preview is up to date now: check it and press Write again." }
            }
        }
    }
    private func writeNow(_ all: [Change]) {
        guard canWrite, let folder = scan?.folder else { return }
        let u = runsAt, s = Stop(); stop = s; step = .writing(0, all.count)
        Task.detached(priority: .userInitiated) {
            let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .suddenTerminationDisabled, .automaticTerminationDisabled], reason: "Writing sidecars"); defer { ProcessInfo.processInfo.endActivity(awake) }
            let r = Result { try Writer(u).write(all, folder, cancelled: { s.isSet }) { d, t in Task { @MainActor in if case .writing(let was, _) = self.step, d > was { self.step = .writing(d, t) } } } }
            await MainActor.run {
                switch r {
                case .success(let run):
                    // These are in their sidecars now, so they are no longer waiting.
                    let done = Set(run.lines.filter { ["created", "updated", "already correct"].contains($0.status) }.map(\.file))
                    self.map.written(folder, all.filter { done.contains($0.sidecar) }.flatMap { $0.photos.map(\.file) }); self.step = .finished(run)
                case .failure(let e): self.step = .failed("Nothing more was written. \(e)")
                }
                self.loadRuns(); self.start(folder)
            }
        }
    }
    func undo(_ run: Run) {
        guard !busy, step == nil else { return }
        let u = runsAt; step = .writing(0, 0)
        Task.detached(priority: .userInitiated) {
            let r = Result { try Writer(u).undo(run) }
            await MainActor.run {
                switch r { case .success(let (x, back)): self.map.restore(run.folder, back); self.step = .finished(x); case .failure(let e): self.step = .failed("The undo stopped. \(e)") }
                self.loadRuns(); if self.scan?.folder == run.folder { self.start(run.folder) }
            }
        }
    }
    func loadRuns() {
        let u = runsAt
        Task.detached { let w = Writer(u), r = w.runs(), n = Dictionary(r.map { ($0.id, w.undoable($0)) }) { a, _ in a }; await MainActor.run { self.runs = r; self.undoable = n } }
    }
    /// At start: finishes what a crash left behind.
    func recover() {
        let u = runsAt
        Task.detached { let left = Writer(u).recover(); await MainActor.run { for x in left { self.map.written(x.folder, x.files) }; self.loadRuns() } }
    }
}

struct WriteSheet: View {
    @EnvironmentObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.step {
            case .writing(let d, let t):
                VStack(spacing: 12) {
                    if t > 0 { ProgressView(value: Double(d), total: Double(t)); Text("\(d) of \(t) sidecars").monospacedDigit(); Button("Stop") { model.cancel() }.help("Stops after the current sidecar. What is written stays, and can be undone.") }
                    else { ProgressView(); Text("Undoing\u{2026}") }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .finished(let r): finished(r)
            case .failed(let e): Text("Not completed").font(.title2); Text(e).textSelection(.enabled); Spacer(); HStack { Spacer(); close }
            case nil: EmptyView()
            }
        }
        .padding(18).frame(width: 760, height: 520).background(Look.back).foregroundStyle(Look.text).tint(Look.orange)
        .interactiveDismissDisabled()
    }
    private var close: some View { Button("Close") { model.step = nil }.keyboardShortcut(.cancelAction) }

    @ViewBuilder private func finished(_ r: Run) -> some View {
        let good = r.status == "completed"
        HStack { Image(systemName: good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(good ? Look.good : Look.warn); Text(r.kind == "write" ? "\(r.created + r.updated) sidecars written" : "\(r.undone) sidecars put back") }.font(.title2)
        if r.kind != "write" { Text("Their locations are waiting in GeoTag again.").foregroundStyle(Look.dim) }
        ReportText(run: r); HStack { Spacer(); close }
    }
}

struct ReportText: View { let run: Run
    var body: some View { ScrollView { Text(run.text).font(.callout.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(10) }.background(Look.panel) } }

struct Reports: View {
    @EnvironmentObject var model: Model
    @State private var chosen: String?
    @State private var ask = false
    var body: some View {
        let run = model.runs.first { $0.id == chosen } ?? model.runs.first
        HSplitView {
            List(model.runs, selection: Binding(get: { run?.id }, set: { chosen = $0 })) { r in
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(r.title), \(r.kind == "write" ? r.created + r.updated : r.undone) sidecars"); Text(r.started.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Look.dim)
                    Text((r.folder as NSString).lastPathComponent).font(.caption).foregroundStyle(Look.dim).lineLimit(1)
                }.tag(r.id).help(r.folder).accessibilityElement(children: .combine)
            }.scrollContentBackground(.hidden).background(Look.panel).frame(minWidth: 220, idealWidth: 250, maxWidth: 320)
            VStack(alignment: .leading, spacing: 10) {
                if let run {
                    let n = model.undoable[run.id] ?? 0
                    HStack { Button("Copy Report") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(run.text, forType: .string) }; Spacer()
                        if run.kind == "write" { if n == 0 { Text("Nothing left to undo").foregroundStyle(Look.dim) }; Button("Undo\u{2026}") { ask = true }.disabled(n == 0 || model.busy || model.step != nil) } }
                    ReportText(run: run)
                        .confirmationDialog("Put back \(n) sidecars as they were before?", isPresented: $ask) { Button("Undo This Write") { model.undo(run) }; Button("Cancel", role: .cancel) {} } message: { Text("Sidecars edited since then are left alone. The locations stay in GeoTag, so you can write them again.") }
                } else { Text("Nothing has been written yet").foregroundStyle(Look.dim).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.padding(12).frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
        }
    }
}
