import Charts
import PickupLabCore
import SwiftUI

// MARK: - Compare

struct CompareView: View {
    @Environment(AppModel.self) private var model
    @State private var normalise = true
    @State private var delta = false
    @State private var kind: CurveKind = .loaded
    @State private var adding: String?

    var body: some View {
        let views = model.compareIds.compactMap { model.library.view($0) }
        VStack(spacing: 0) {
            HStack {
                PickupPicker(title: "Add pickup", selection: $adding).frame(maxWidth: 260)
                    .onChange(of: adding) { _, id in if let id { model.toggleCompare(id); adding = nil } }
                Picker("Curve", selection: $kind) { Text("Loaded / in guitar").tag(CurveKind.loaded); Text("Unloaded").tag(CurveKind.unloaded) }
                    .pickerStyle(.segmented).frame(width: 260)
                Toggle("Normalise at 1 kHz", isOn: $normalise)
                Toggle("Difference vs first", isOn: $delta).disabled(views.count < 2)
                Spacer()
                if !views.isEmpty { Button("Clear") { model.compareIds = [] } }
            }
            .controlSize(.small)
            .padding(12)
            Divider()
            if views.isEmpty {
                EmptyHint(title: "Nothing to compare", message: "Add pickups here, or with the Compare button on library cards (up to 6).", icon: "chart.xyaxis.line")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        legend(views)
                        GroupBox(delta ? "Difference from \(views[0].name)" : "Frequency response") {
                            BodePlot(series: series(views), yLabel: delta ? "Δ dB" : (normalise ? "dB re 1 kHz" : "dB"), showLegend: false).frame(height: 340)
                        }
                        HStack(alignment: .top, spacing: 16) {
                            GroupBox("Tone DNA") {
                                DnaRadar(entries: views.enumerated().map { i, v in .init(id: v.id, dna: v.dna, color: Theme.series(i), dashed: v.dnaSource == .estimated) })
                                    .frame(height: 260)
                            }
                            .frame(width: 320)
                            GroupBox("Measurements") { MetricTable(views: views) }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("Compare")
    }

    func legend(_ views: [PickupView]) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(Array(views.enumerated()), id: \.element.id) { i, v in
                HStack(spacing: 6) {
                    Circle().fill(Theme.series(i)).frame(width: 9, height: 9)
                    Text(v.name).font(.callout.weight(.medium))
                    if usesInGuitar(v) { InGuitarBadge(compact: true) }
                    Button { model.toggleCompare(v.id) } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.quaternary.opacity(0.6), in: Capsule())
                .onTapGesture(count: 2) { model.open(v.id) }
            }
        }
    }

    func usesInGuitar(_ v: PickupView) -> Bool { curveCapture(v)?.inGuitar == true }

    /// The capture to draw for the chosen curve kind.
    func curveCapture(_ v: PickupView) -> Capture? {
        if kind == .unloaded { return v.bench?.hasUnloaded == true ? v.bench : nil }
        if let b = v.bench, b.hasLoaded { return b }
        return v.inGuitar
    }

    func series(_ views: [PickupView]) -> [BodeSeries] {
        let grid = Curves.logGrid(20, 20000, 220)
        func curve(_ v: PickupView) -> [Double?]? {
            guard let c = curveCapture(v) else { return nil }
            var ys = grid.map { Curves.sample(c.data.freq, Curves.values(c.data, kind), at: $0) }
            if normalise, let ref = Curves.sample(c.data.freq, Curves.values(c.data, kind), at: 1000) {
                ys = ys.map { $0.map { $0 - ref } }
            }
            return ys
        }
        let base = delta ? views.first.flatMap(curve) : nil
        return views.enumerated().compactMap { i, v in
            guard var ys = curve(v) else { return nil }
            if let base { ys = zip(ys, base).map { a, b in a.flatMap { a in b.map { a - $0 } } } }
            let pts = zip(grid, ys).compactMap { f, y in y.map { Curves.Point(f: f, db: $0) } }
            return BodeSeries(id: v.id, label: v.name, color: Theme.series(i), dashed: usesInGuitar(v), points: pts)
        }
    }
}

struct MetricTable: View {
    var views: [PickupView]
    static let keys: [MetricKey] = [.resistance20C, .inductanceH, .capacitancePf, .selfResonantHz, .selfResonantPeakDb, .loadedResonantHz,
                                    .loadedResonantPeakDb, .qUnloaded, .qLoaded, .loadedPeakLossDb, .temperatureC]
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            GridRow {
                Text("")
                ForEach(Array(views.enumerated()), id: \.element.id) { i, v in
                    Text(v.name).font(.caption.weight(.semibold)).foregroundStyle(Theme.series(i)).lineLimit(1)
                }
            }
            Divider()
            ForEach(Self.keys, id: \.self) { k in
                let d = Metric.def(k)
                let vals = views.map { $0.primary.metrics[k] }
                let present = vals.compactMap { $0 }
                if !present.isEmpty {
                    GridRow {
                        Text(d.label).font(.caption).foregroundStyle(.secondary).help(d.help)
                        ForEach(Array(vals.enumerated()), id: \.offset) { _, v in
                            let hi = present.count > 1 && v == present.max()
                            let lo = present.count > 1 && v == present.min()
                            Text(d.format(v)).font(.caption.monospacedDigit())
                                .foregroundStyle(hi ? Theme.gold : lo ? Color(hex: 0x4FB3BF) : .primary)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Tone Map

struct ToneMapView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("toneMap.x") private var xKey: MetricKey = .inductanceH
    @AppStorage("toneMap.y") private var yKey: MetricKey = .loadedResonantHz
    @AppStorage("toneMap.useDnaX") private var dnaX = false
    @AppStorage("toneMap.dnaAxisX") private var dnaAxisX: DnaAxis = .brightness
    @AppStorage("toneMap.colour") private var colourField = "pickupType"
    @State private var hovered: String?

    struct Pt: Identifiable { var id: String; var name: String; var x: Double; var y: Double; var group: String; var inGuitar: Bool }

    var body: some View {
        let pts = model.library.views.compactMap { v -> Pt? in
            let x = dnaX ? v.dna[dnaAxisX] : v.primary.metrics[xKey]
            guard let x, let y = v.primary.metrics[yKey] else { return nil }
            let g = v.field(colourField)
            return Pt(id: v.id, name: v.name, x: x, y: y, group: g.isEmpty ? "Unknown" : g, inGuitar: v.primary.inGuitar)
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Toggle("X from Tone DNA", isOn: $dnaX).toggleStyle(.checkbox)
                if dnaX {
                    Picker("X", selection: $dnaAxisX) { ForEach(DnaAxis.allCases) { Text($0.label).tag($0) } }.frame(width: 170)
                } else {
                    metricPicker("X", $xKey)
                }
                metricPicker("Y", $yKey)
                Picker("Colour by", selection: $colourField) {
                    ForEach(model.library.options.lists.filter { ["pickupType", "position", "magnetType", "wireAWG", "magnetShape"].contains($0.id) }) {
                        Text($0.label).tag($0.id)
                    }
                }
                .frame(width: 200)
                Spacer()
            }
            .controlSize(.small).padding(12)
            Divider()
            Chart(pts) { p in
                PointMark(x: .value("X", p.x), y: .value("Y", p.y))
                    .foregroundStyle(by: .value("Group", p.group))
                    .symbol(p.inGuitar ? .triangle : .circle)
                    .symbolSize(hovered == p.id ? 160 : 80)
                    .annotation(position: .top, spacing: 3) {
                        Text(p.name).font(.system(size: 9)).foregroundStyle(.secondary)
                    }
            }
            .chartXAxisLabel(dnaX ? dnaAxisX.label : Metric.def(xKey).label + unit(xKey))
            .chartYAxisLabel(Metric.def(yKey).label + unit(yKey))
            .chartXScale(type: !dnaX && [.loadedResonantHz, .selfResonantHz, .inductanceResonanceHz].contains(xKey) ? .log : .linear)
            .chartYScale(type: [.loadedResonantHz, .selfResonantHz, .inductanceResonanceHz].contains(yKey) ? .log : .linear)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let loc) = phase, let frame = proxy.plotFrame else { hovered = nil; return }
                            let o = geo[frame].origin
                            hovered = pts.min { a, b in dist(proxy, a, loc, o) < dist(proxy, b, loc, o) }.flatMap { dist(proxy, $0, loc, o) < 20 ? $0.id : nil }
                        }
                        .onTapGesture { if let h = hovered { model.open(h) } }
                }
            }
            .padding(20)
            Text("Triangles are in-guitar captures. Click a point to open the pickup.").font(.caption).foregroundStyle(.secondary).padding([.horizontal, .bottom], 14)
        }
        .navigationTitle("Tone Map")
    }

    func dist(_ proxy: ChartProxy, _ p: Pt, _ loc: CGPoint, _ o: CGPoint) -> CGFloat {
        guard let pos = proxy.position(for: (x: p.x, y: p.y)) else { return .infinity }
        return hypot(pos.x + o.x - loc.x, pos.y + o.y - loc.y)
    }

    func unit(_ k: MetricKey) -> String { let u = Metric.def(k).unit; return u.isEmpty ? "" : " (\(u))" }

    func metricPicker(_ title: String, _ b: Binding<MetricKey>) -> some View {
        Picker(title, selection: b) { ForEach(Metric.all) { Text($0.label).tag($0.key) } }.frame(width: 230)
    }
}

// MARK: - Find Similar

struct SimilarView: View {
    @MainActor static var pending: String?
    @Environment(AppModel.self) private var model
    @State private var target: String?
    @State private var includeInGuitar = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                PickupPicker(title: "Closest to", selection: $target).frame(maxWidth: 320)
                Toggle("Include in-guitar captures", isOn: $includeInGuitar)
                Spacer()
            }
            .controlSize(.small).padding(12)
            Divider()
            if let t = target.flatMap({ model.library.view($0) }) {
                let pool = model.library.views.filter { $0.id != t.id }.map(\.primary).filter { includeInGuitar || !$0.inGuitar }
                let hits = Similarity.findSimilar(t.primary, pool: pool, dna: model.library.dnaById, limit: 12)
                List(Array(hits.enumerated()), id: \.element.id) { i, h in
                    if let v = model.library.viewForCapture(h.id) {
                        HStack(spacing: 14) {
                            Text("\(i + 1)").font(.title3.monospacedDigit()).foregroundStyle(.secondary).frame(width: 26)
                            ScoreRing(score: h.score)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack { Text(v.name).font(.headline); if v.primary.inGuitar { InGuitarBadge(compact: true) } }
                                Text("Curve shape within \(String(format: "%.1f", h.curveRmsDb)) dB RMS · metrics distance \(String(format: "%.2f", h.metricDist))"
                                     + (h.dnaDist.map { " · DNA distance \(Int($0))" } ?? ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            BodePlot(series: [
                                BodeSeries(id: "t", label: t.name, color: .secondary, dashed: true, points: Curves.points(t.primary.data, t.primary.primaryKind, maxPoints: 120)),
                                BodeSeries(id: "h", label: v.name, color: Theme.gold, points: Curves.points(v.primary.data, v.primary.primaryKind, maxPoints: 120)),
                            ], fMin: 50, showLegend: false, compact: true).chartYAxis(.hidden).frame(width: 200, height: 54)
                            Button("Compare") { model.compareIds = [t.id, v.id]; model.section = .compare }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } else {
                EmptyHint(title: "Pick a pickup", message: "Ranks every other pickup by how close its loaded response, measurements and Tone DNA are.", icon: "point.3.connected.trianglepath.dotted")
            }
        }
        .navigationTitle("Find Similar")
        .onAppear { if let p = Self.pending { target = p; Self.pending = nil } }
    }
}

struct ScoreRing: View {
    var score: Int
    var body: some View {
        ZStack {
            Circle().stroke(.secondary.opacity(0.2), lineWidth: 4)
            Circle().trim(from: 0, to: CGFloat(score) / 100).stroke(Theme.gold, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
            Text("\(score)").font(.caption.monospacedDigit().weight(.semibold))
        }
        .frame(width: 38, height: 38)
        .help("Similarity score (100 = identical)")
    }
}

// MARK: - Sound Target

struct SoundTargetView: View {
    @Environment(AppModel.self) private var model
    @State private var target = ToneDna(brightness: 50, clarity: 50, compression: 50, attack: 50, body: 50)
    @State private var matchFrom: String?

    var body: some View {
        let ranked = Similarity.rankByDna(target, dna: Dictionary(uniqueKeysWithValues: model.library.views.map { ($0.id, $0.dna) }))
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Describe the sound you want").font(.headline)
                ForEach(DnaAxis.allCases) { a in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack { Text(a.label).help(a.help); Spacer(); Text("\(Int(target[a]))").monospacedDigit().foregroundStyle(.secondary) }
                        Slider(value: Binding(get: { target[a] }, set: { target[a] = $0 }), in: 0...100)
                    }
                }
                Divider()
                PickupPicker(title: "Start from", selection: $matchFrom)
                    .onChange(of: matchFrom) { _, id in if let v = id.flatMap({ model.library.view($0) }) { target = v.dna } }
                DnaRadar(entries: [.init(id: "t", dna: target, color: Theme.gold)]).frame(height: 200)
            }
            .padding(18)
            .frame(width: 320)
            Divider()
            List(Array(ranked.prefix(15).enumerated()), id: \.element.id) { i, r in
                if let v = model.library.view(r.id) {
                    HStack(spacing: 12) {
                        Text("\(i + 1)").foregroundStyle(.secondary).monospacedDigit().frame(width: 22)
                        DnaRadar(entries: [.init(id: "t", dna: target, color: .secondary, dashed: true),
                                           .init(id: v.id, dna: v.dna, color: Theme.gold)], showLabels: false).frame(width: 52, height: 52)
                        VStack(alignment: .leading) {
                            HStack { Text(v.name).font(.headline); DnaSourceBadge(source: v.dnaSource); if v.primary.inGuitar { InGuitarBadge(compact: true) } }
                            Text(DnaAxis.allCases.map { "\($0.label.prefix(3)) \(Int(v.dna[$0]))" }.joined(separator: "  "))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("Δ \(Int(r.distance))").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        Button("Open") { model.open(v.id) }.controlSize(.small)
                    }
                }
            }
        }
        .navigationTitle("Sound Target")
    }
}

// MARK: - Load Simulator

struct LoadSimView: View {
    @Environment(AppModel.self) private var model
    @State private var load: LoadParams?
    @State private var volumeKnob = 10.0
    @State private var toneKnob = 10.0
    @State private var adding: String?

    var body: some View {
        let base = load ?? model.config.load
        let eff = LoadParams(cablePf: base.cablePf,
                             volumeKohm: base.volumeKohm == 0 ? 0 : RlcModel.toneKnobToKohm(volumeKnob, potKohm: base.volumeKohm),
                             toneKohm: RlcModel.toneKnobToKohm(toneKnob, potKohm: base.toneKohm),
                             toneCapNf: base.toneCapNf, ampInputKohm: base.ampInputKohm)
        let views = (model.compareIds.isEmpty ? Array(model.library.views.prefix(3)) : model.compareIds.compactMap { model.library.view($0) })
        let sims = views.enumerated().compactMap { i, v -> (PickupView, RlcModel.Result, Int)? in
            guard let c = v.bench ?? v.inGuitar, let r = RlcModel.simulate(c, load: eff) else { return nil }
            return (v, r, i)
        }
        HStack(alignment: .top, spacing: 0) {
            Form {
                SwiftUI.Section("Guitar circuit") {
                    LabeledContent("Cable") { NumberField(value: bind(\.cablePf, base), range: 0...3000, step: 50, unit: "pF") }
                    LabeledContent("Volume pot") { NumberField(value: bind(\.volumeKohm, base), range: 0...1000, step: 50, unit: "kΩ", zeroNote: "none") }
                    LabeledContent("Tone pot") { NumberField(value: bind(\.toneKohm, base), range: 0...1000, step: 50, unit: "kΩ") }
                    LabeledContent("Tone cap") { NumberField(value: bind(\.toneCapNf, base), range: 0...100, step: 1, unit: "nF", zeroNote: "none") }
                    LabeledContent("Amp input") { NumberField(value: bind(\.ampInputKohm, base), range: 100...10000, step: 100, unit: "kΩ") }
                }
                SwiftUI.Section("Knobs") {
                    LabeledContent("Volume \(String(format: "%.1f", volumeKnob))") { Slider(value: $volumeKnob, in: 0...10) }.disabled(base.volumeKohm == 0)
                    LabeledContent("Tone \(String(format: "%.1f", toneKnob))") { Slider(value: $toneKnob, in: 0...10) }.disabled(base.toneCapNf == 0)
                }
                SwiftUI.Section {
                    Button("Reset to defaults from Settings") { load = nil; volumeKnob = 10; toneKnob = 10 }
                    Text("Pickups come from Compare (or the first three in the library). Curves are modelled from each pickup's measured R, L and C, so pickups captured under different loads can be compared fairly.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .frame(width: 330)
            Divider()
            VStack(alignment: .leading) {
                HStack {
                    PickupPicker(title: "Add pickup", selection: $adding).frame(maxWidth: 260)
                        .onChange(of: adding) { _, id in if let id { model.toggleCompare(id); adding = nil } }
                    Spacer()
                }
                BodePlot(series: sims.map { v, r, i in BodeSeries(id: v.id, label: v.name, color: Theme.series(i), points: r.points) },
                         yLabel: "dB (modelled)",
                         peaks: sims.map { v, r, i in PeakMarker(id: v.id, f: r.peakHz, db: r.peakDb, color: Theme.series(i)) })
                    .frame(minHeight: 320)
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                    GridRow { Text("Pickup"); Text("Modelled peak"); Text("Peak level") }.font(.caption).foregroundStyle(.secondary)
                    ForEach(sims, id: \.0.id) { v, r, i in
                        GridRow {
                            HStack { Circle().fill(Theme.series(i)).frame(width: 8); Text(v.name) }
                            Text(Fmt.hz(r.peakHz)).monospacedDigit()
                            Text(Fmt.db(r.peakDb)).monospacedDigit()
                        }
                    }
                }
            }
            .padding(16)
        }
        .navigationTitle("Load Simulator")
    }

    func bind(_ kp: WritableKeyPath<LoadParams, Double>, _ base: LoadParams) -> Binding<Double> {
        Binding(get: { base[keyPath: kp] }, set: { var b = base; b[keyPath: kp] = $0; load = b })
    }
}

// MARK: - Pairing

struct PairingView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let cands = model.library.views.compactMap { v -> Pairing.Candidate? in
            let pos = v.field("position")
            guard !pos.isEmpty else { return nil }
            return Pairing.Candidate(id: v.id, position: pos, inductanceH: v.primary.metrics.inductanceH, dna: v.dna)
        }
        let pairs = Pairing.suggest(cands, limit: 20)
        Group {
            if pairs.isEmpty {
                EmptyHint(title: "No neck/bridge pairs yet",
                          message: "Pairing needs pickups with Position set to Neck and Bridge. Set it on the pickup page (it's inferred from names like _NECK / _BRIDGE).",
                          icon: "link")
            } else {
                List(pairs) { p in
                    if let n = model.library.view(p.neck), let b = model.library.view(p.bridge) {
                        HStack(spacing: 14) {
                            ScoreRing(score: p.score)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(n.name).font(.headline); Text("neck").font(.caption).foregroundStyle(.secondary)
                                    Image(systemName: "plus").foregroundStyle(.secondary)
                                    Text(b.name).font(.headline); Text("bridge").font(.caption).foregroundStyle(.secondary)
                                }
                                Text(p.notes.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            DnaRadar(entries: [.init(id: "n", dna: n.dna, color: Theme.series(1)), .init(id: "b", dna: b.dna, color: Theme.gold)], showLabels: false)
                                .frame(width: 56, height: 56)
                            Text(String(format: "Output %.2f×", p.outputRatio)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Button("Compare") { model.compareIds = [n.id, b.id]; model.section = .compare }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("Neck / Bridge Pairing")
    }
}

// MARK: - Sync log

struct SyncLogView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Group {
            if model.library.syncLog.isEmpty {
                EmptyHint(title: "No syncs yet", message: "Each sync lists the device and downloads only files it hasn't seen.", icon: "clock.arrow.circlepath")
            } else {
                Table(model.library.syncLog) {
                    TableColumn("When") { e in Text(Fmt.date(e.at)) }.width(150)
                    TableColumn("Result") { e in
                        Label(e.message, systemImage: e.ok ? "checkmark.circle" : e.offline == true ? "wifi.slash" : "exclamationmark.triangle")
                            .foregroundStyle(e.ok ? .primary : e.offline == true ? Color.secondary : Color.orange)
                    }
                    TableColumn("Listed") { e in Text("\(e.listed)").monospacedDigit() }.width(60)
                    TableColumn("Downloaded") { e in Text("\(e.downloaded.count)").monospacedDigit() }.width(80)
                    TableColumn("Files") { e in
                        let text = e.deleted.map { "Deleted: " + $0.joined(separator: ", ") }
                            ?? e.newCaptures.compactMap { model.library.capture($0)?.fileName }.joined(separator: ", ")
                        Text(text).lineLimit(1).help(text)
                    }
                    TableColumn("Errors") { e in Text(e.errors.joined(separator: "; ")).foregroundStyle(.orange).lineLimit(1) }
                }
            }
        }
        .navigationTitle("Sync Log")
        .toolbar {
            Button { model.reveal(model.paths.raw) } label: { Label("Show raw files", systemImage: "folder") }
        }
    }
}
