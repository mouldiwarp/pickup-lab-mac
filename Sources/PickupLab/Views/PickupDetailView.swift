import PickupLabCore
import SwiftUI

struct PickupDetailView: View {
    @Environment(AppModel.self) private var model
    var view: PickupView
    @State private var draft: Pickup?
    @State private var showUnloaded = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                HStack(alignment: .top, spacing: 18) {
                    GroupBox("Frequency response") {
                        VStack(alignment: .leading) {
                            BodePlot(series: BodeSeries.forView(view, color: Theme.gold, includeUnloaded: showUnloaded))
                                .frame(height: 300)
                            Toggle("Show unloaded", isOn: $showUnloaded).controlSize(.small).disabled(view.bench?.hasUnloaded != true)
                        }
                    }
                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            DnaRadar(entries: [.init(id: view.id, dna: view.dna, color: Theme.gold, dashed: view.dnaSource == .estimated)])
                                .frame(height: 190)
                            DnaBars(dna: view.dna)
                            DnaSourceNote(estimated: view.dnaSource == .estimated)
                        }
                    } label: {
                        HStack { Text("Tone DNA"); DnaSourceBadge(source: view.dnaSource, showDevice: true) }
                    }
                    .frame(width: 280)
                }
                captureSections
                ConstructionEditor(view: view)
                history
            }
            .padding(20)
        }
        .navigationTitle(view.name)
        .toolbar {
            ToolbarItemGroup {
                Button { model.toggleCompare(view.id) } label: {
                    Label(model.compareIds.contains(view.id) ? "In Compare" : "Add to Compare", systemImage: "chart.xyaxis.line")
                }
                Button { model.toggleReport(view.id) } label: {
                    Label(model.reportIds.contains(view.id) ? "In Report" : "Add to Report", systemImage: "doc.richtext")
                }
                Button { model.section = .similar; SimilarView.pending = view.id } label: {
                    Label("Find similar", systemImage: "point.3.connected.trianglepath.dotted")
                }
                Menu {
                    PickupStatusMenu(view: view)
                } label: {
                    Label(view.pickup.isVisible ? "Hide or archive" : view.pickup.effectiveStatus.label, systemImage: "eye.slash")
                }
            }
        }
    }

    var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(view.name).font(.largeTitle.weight(.semibold))
                    if view.hasInGuitar { InGuitarBadge() }
                }
                let sub = [view.field("pickupType"), view.field("position"), view.field("magnetType"), view.field("wireAWG"),
                           view.pickup.maker, view.pickup.model].filter { !$0.isEmpty }
                Text(sub.joined(separator: " · ")).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    @ViewBuilder var captureSections: some View {
        ForEach([view.bench, view.inGuitar].compactMap { $0 }) { c in
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    MetricsGrid(capture: c)
                    if !c.integrity.isEmpty { IntegrityChips(flags: c.integrity) }
                    if !c.comments.isEmpty { Text(c.comments).font(.callout).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                HStack {
                    Text(c.inGuitar ? "In-guitar capture" : "Bench capture").font(.headline)
                    if c.inGuitar { InGuitarBadge(compact: true) }
                    Text("\(c.fileName) · \(Fmt.date(c.sortDate))").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Show raw file") { model.reveal(model.paths.rawFile(c.rawPath)) }.controlSize(.small)
                }
            }
        }
    }

    var history: some View {
        GroupBox("Captures and versions") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(view.captures) { c in
                    HStack {
                        Image(systemName: c.inGuitar ? "guitars" : "waveform").foregroundStyle(c.inGuitar ? Theme.inGuitar : .secondary).frame(width: 18)
                        Text(c.fileName).font(.callout.monospaced())
                        if c.version > 1 { Text("v\(c.version)").font(.caption).foregroundStyle(Theme.gold) }
                        Text(Fmt.date(c.sortDate)).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(c.id).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                        if view.captures.count > 1 {
                            Button("Split off") { Task { await model.split(c.id) } }
                                .controlSize(.small)
                                .help("Move this capture into its own pickup")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct MetricsGrid: View {
    var capture: Capture
    var body: some View {
        let defs = Metric.applicable(to: capture).filter { capture.metrics[$0.key] != nil }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 10) {
            ForEach(defs) { d in
                VStack(alignment: .leading, spacing: 1) {
                    Text(d.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(d.format(capture.metrics[d.key])).font(.body.monospacedDigit().weight(.medium))
                }
                .help(d.help)
            }
        }
    }
}

/// Construction fields: standard dropdowns plus free text. Device values show until overridden.
struct ConstructionEditor: View {
    @Environment(AppModel.self) private var model
    var view: PickupView
    @State private var p: Pickup
    @State private var tagsText: String

    init(view: PickupView) {
        self.view = view
        _p = State(initialValue: view.pickup)
        _tagsText = State(initialValue: view.pickup.tags.joined(separator: ", "))
    }

    var dirty: Bool { p != view.pickup || tagsText != view.pickup.tags.joined(separator: ", ") }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        labelled("Name") { TextField("Name", text: $p.name) }
                        labelled("Maker") { TextField("Maker", text: $p.maker) }
                        labelled("Model") { TextField("Model", text: $p.model) }
                    }
                    GridRow {
                        labelled("Serial / build no.") { TextField("Serial", text: $p.serial) }
                        labelled("Installed in") { TextField("Guitar", text: $p.guitar) }
                        labelled("Tags (comma separated)") { TextField("Tags", text: $tagsText) }
                    }
                }
                Divider()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), alignment: .leading)], alignment: .leading, spacing: 10) {
                    ForEach(view.fields) { f in fieldEditor(f) }
                }
                labelled("Notes") {
                    TextEditor(text: $p.notes).font(.body).frame(minHeight: 60)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(.secondary.opacity(0.3)))
                }
                HStack {
                    Spacer()
                    Button("Revert") { p = view.pickup; tagsText = view.pickup.tags.joined(separator: ", ") }.disabled(!dirty)
                    Button("Save changes") {
                        var out = p
                        out.tags = tagsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        Task { await model.save(out) }
                    }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!dirty)
                }
            }
        } label: {
            Text("Construction and details").font(.headline)
        }
        .onChange(of: view.pickup) { _, new in p = new; tagsText = new.tags.joined(separator: ", ") }
    }

    @ViewBuilder func fieldEditor(_ f: ResolvedField) -> some View {
        let binding = Binding<String>(
            get: { p.construction[f.id] ?? "" },
            set: { p.construction[f.id] = $0.isEmpty ? nil : $0 }
        )
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(f.label).font(.caption).foregroundStyle(.secondary)
                if f.locked {
                    Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.secondary)
                        .help("Supplied by the analyser, so it can't be changed here.")
                }
                if f.unmapped {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.orange)
                        .help("Device value \"\(f.deviceRaw ?? "")\" is not in the \(f.label) list. Add it as an alias in Settings > Dropdowns.")
                }
            }
            if f.locked {
                Text(f.value.isEmpty ? (f.deviceRaw ?? "") : displayLabel(f))
                    .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    .padding(.horizontal, 6)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 5))
                    .foregroundStyle(.secondary)
            } else if f.isList, let list = model.library.options.lists.first(where: { $0.id == f.id }) {
                Picker("", selection: binding) {
                    Text(placeholder(f)).tag("")
                    ForEach(list.items.filter { $0.archived != true || $0.value == binding.wrappedValue }) { Text($0.label).tag($0.value) }
                }
                .labelsHidden()
            } else {
                TextField(placeholder(f), text: binding)
            }
        }
    }

    func displayLabel(_ f: ResolvedField) -> String {
        model.library.options.lists.first { $0.id == f.id }?.items.first { $0.value == f.value }?.label ?? f.value
    }

    func placeholder(_ f: ResolvedField) -> String {
        switch f.source {
        case .device: "Device: \(f.value)"
        case .inferred: "Inferred: \(f.value)"
        default: f.deviceRaw.map { "Device: \($0)" } ?? "Not set"
        }
    }

    func labelled<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }
}
