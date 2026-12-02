import PickupLabCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var only: Filter = .all
    @State private var facet: [String: String] = [:]
    @State private var sort: Sort = .newest
    @State private var showHelp = false

    enum Filter: String, CaseIterable, Identifiable { case all, bench, inGuitar; var id: String { rawValue }
        var label: String { self == .all ? "All" : self == .bench ? "Bench" : "In guitar" } }
    enum Sort: String, CaseIterable, Identifiable { case newest, name, resistance, inductance, resonance; var id: String { rawValue } }

    static let facetFields = ["pickupType", "position", "magnetType", "wireAWG"]

    var body: some View {
        @Bindable var model = model
        let compiled = Query.compile(query)
        let filtered = model.library.views.filter { v in
            switch only {
            case .all: break
            case .bench: if !v.hasBench { return false }
            case .inGuitar: if !v.hasInGuitar { return false }
            }
            for (k, val) in facet where !val.isEmpty { if v.field(k) != val { return false } }
            return compiled.pred(v)
        }.sorted(by: sorter)

        if let sel = model.selectedPickup, let v = model.library.view(sel) {
            PickupDetailView(view: v)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button { model.selectedPickup = nil } label: { Label("Library", systemImage: "chevron.left") }
                    }
                }
        } else {
            VStack(spacing: 0) {
                filterBar(errors: compiled.errors, count: filtered.count)
                Divider()
                if model.library.views.isEmpty {
                    EmptyHint(title: "No captures yet",
                              message: model.deviceConfigured ? "Press Sync now to download captures from the Tonefinder." : "Set the Tonefinder's address in Settings > Device, or import .txt files (⇧⌘I).",
                              icon: "waveform.path.ecg")
                } else {
                    ScrollView {
                        if !model.library.suggestions.isEmpty { suggestions.padding([.horizontal, .top]) }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)], spacing: 14) {
                            ForEach(filtered) { v in
                                PickupCard(view: v)
                                    .onTapGesture { model.selectedPickup = v.id }
                                    .contextMenu { PickupStatusMenu(view: v) }
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Library")
            .toolbar { libraryToolbar }
        }
    }

    @ToolbarContentBuilder var libraryToolbar: some ToolbarContent {
        ToolbarItemGroup {
            Picker("Sort", selection: $sort) {
                Text("Newest").tag(Sort.newest); Text("Name").tag(Sort.name)
                Text("DC resistance").tag(Sort.resistance); Text("Inductance").tag(Sort.inductance)
                Text("Loaded resonance").tag(Sort.resonance)
            }
            .pickerStyle(.menu)
            Button { ImportPanel.run(model) } label: { Label("Import files", systemImage: "square.and.arrow.down") }
        }
    }

    func filterBar(errors: [String], count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search, e.g. humbucker L>5 R<9k fres:2k-3k bright>=50 alnico", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary) }
                Button { showHelp.toggle() } label: { Image(systemName: "questionmark.circle") }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showHelp) { Text(Query.help).font(.system(.caption, design: .monospaced)).padding().frame(width: 420) }
            }
            .padding(8)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
            HStack(spacing: 10) {
                Picker("", selection: $only) { ForEach(Filter.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.segmented).frame(width: 230).labelsHidden()
                ForEach(Self.facetFields, id: \.self) { f in
                    let label = model.library.options.lists.first { $0.id == f }?.label ?? f
                    Picker(label, selection: Binding(get: { facet[f] ?? "" }, set: { facet[f] = $0 })) {
                        Text("Any \(label.lowercased())").tag("")
                        ForEach(model.library.values(for: f), id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(maxWidth: 150)
                }
                Spacer()
                Text("\(count) of \(model.library.views.count)").font(.caption).foregroundStyle(.secondary)
            }
            .controlSize(.small)
            if !errors.isEmpty {
                Text(errors.joined(separator: " · ")).font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(12)
    }

    var suggestions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Possibly the same pickup", systemImage: "link.badge.plus").font(.headline)
            ForEach(model.library.suggestions) { s in
                HStack {
                    Text(model.library.view(s.a)?.name ?? s.a).fontWeight(.medium)
                    Image(systemName: "arrow.left.and.right").foregroundStyle(.secondary)
                    Text(model.library.view(s.b)?.name ?? s.b).fontWeight(.medium)
                    Text("· \(s.reason)").foregroundStyle(.secondary).font(.caption)
                    Spacer()
                    Button("Merge") { Task { await model.merge(into: s.a, from: s.b) } }
                        .help("Group both captures under one pickup. Can be undone with Split on the pickup page.")
                }
                .font(.callout)
            }
        }
        .padding(10)
        .background(Theme.gold.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    func sorter(_ a: PickupView, _ b: PickupView) -> Bool {
        func m(_ v: PickupView, _ k: MetricKey) -> Double { v.primary.metrics[k] ?? -.infinity }
        switch sort {
        case .newest: return a.primary.sortDate > b.primary.sortDate
        case .name: return a.name.localizedStandardCompare(b.name) == .orderedAscending
        case .resistance: return m(a, .resistance20C) > m(b, .resistance20C)
        case .inductance: return m(a, .inductanceH) > m(b, .inductanceH)
        case .resonance: return m(a, .loadedResonantHz) > m(b, .loadedResonantHz)
        }
    }
}

struct PickupCard: View {
    @Environment(AppModel.self) private var model
    var view: PickupView

    var body: some View {
        let c = view.primary
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(view.name).font(.headline).lineLimit(1)
                Spacer()
                if view.hasInGuitar { InGuitarBadge(compact: true) }
            }
            Text([view.field("pickupType"), view.field("position"), view.field("magnetType")].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 10) {
                MiniBode(view: view).frame(height: 70)
                DnaRadar(entries: [.init(id: view.id, dna: view.dna, color: Theme.gold, dashed: view.dnaSource == .estimated)], showLabels: false)
                    .frame(width: 70, height: 70)
            }
            HStack(spacing: 12) {
                stat("R", Fmt.ohm(c.metrics.resistance20C ?? c.metrics.resistance))
                stat("L", Fmt.henry(c.metrics.inductanceH))
                stat(c.inGuitar ? "f in gtr" : "f loaded", Fmt.hz(c.metrics.loadedResonantHz))
            }
            HStack {
                Text(Fmt.day(c.sortDate)).font(.caption2).foregroundStyle(.secondary)
                DnaSourceBadge(source: view.dnaSource)
                Spacer(minLength: 4)
                toggle("Compare", on: model.compareIds.contains(view.id)) { model.toggleCompare(view.id) }
                toggle("Report", on: model.reportIds.contains(view.id)) { model.toggleReport(view.id) }
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(view.hasInGuitar && !view.hasBench ? Theme.inGuitar.opacity(0.6) : .secondary.opacity(0.2)))
        .contentShape(Rectangle())
    }

    func stat(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).font(.caption2).foregroundStyle(.secondary)
            Text(v).font(.caption.monospacedDigit().weight(.medium))
        }
    }

    func toggle(_ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: on ? "checkmark.circle.fill" : "plus.circle")
                .font(.caption2).labelStyle(.titleAndIcon).lineLimit(1).fixedSize()
        }
        .buttonStyle(.borderless)
        .foregroundStyle(on ? Theme.gold : .secondary)
    }
}
