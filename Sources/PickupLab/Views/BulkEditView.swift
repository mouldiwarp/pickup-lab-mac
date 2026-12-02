import PickupLabCore
import SwiftUI

/// Spreadsheet-style editing of pickup details, with "set on selected" for bulk changes.
/// Measured values and anything the analyser supplied are shown with a lock and can't be edited.
struct BulkEditView: View {
    @Environment(AppModel.self) private var model
    @State private var selection = Set<String>()
    @State private var includeHidden = false
    @State private var search = ""
    @State private var applyField = "maker"
    @State private var applyValue = ""
    @State private var lastApply: String?

    struct Row: Identifiable {
        var view: PickupView
        var id: String { view.id }

        /// Sort value for a column. Measured columns use the bench capture, as the cells do.
        nonisolated subscript(key key: String) -> SortValue {
            if key.hasPrefix("m."), let k = MetricKey(rawValue: String(key.dropFirst(2))) {
                let m = (view.bench ?? view.primary).metrics
                return SortValue(m[k] ?? (k == .resistance20C ? m.resistance : nil))
            }
            return view[sortKey: key]
        }
    }

    struct BulkField: Identifiable, Hashable {
        var id: String
        var label: String
        var isList: Bool
    }

    var rows: [Row] {
        let base = includeHidden ? model.library.allViews : model.library.views
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return base
            .filter { v in
                q.isEmpty || [v.name, v.pickup.maker, v.pickup.model, v.pickup.serial, v.pickup.guitar]
                    .contains { $0.lowercased().contains(q) }
            }
            .map(Row.init)
            .sorted(using: model.bulkSort) { $0.view.name.localizedStandardCompare($1.view.name) == .orderedAscending }
    }

    var constructionFields: [BulkField] {
        model.library.options.lists.map { BulkField(id: $0.id, label: $0.label, isList: true) }
            + Options.freeFields.map { BulkField(id: $0.id, label: $0.label, isList: false) }
    }

    var applyFields: [BulkField] {
        [BulkField(id: "maker", label: "Maker", isList: false),
         BulkField(id: "model", label: "Model", isList: false),
         BulkField(id: "guitar", label: "Installed in", isList: false),
         BulkField(id: "status", label: "Status", isList: true),
         BulkField(id: "tags+", label: "Add tag", isList: false),
         BulkField(id: "tags-", label: "Remove tag", isList: false)]
            + constructionFields
    }

    var changedIds: [String] {
        let all = Dictionary(model.library.allViews.map { ($0.id, $0.pickup) }, uniquingKeysWith: { a, _ in a })
        return Set(model.bulkDrafts.keys).union(model.bulkTagText.keys).filter { id in
            guard let orig = all[id] else { return false }
            return pending(id, orig) != orig
        }.sorted()
    }

    var body: some View {
        VStack(spacing: 0) {
            applyBar
            Divider()
            table
            Divider()
            footer
        }
        .navigationTitle("Bulk Edit")
        .toolbar {
            ToolbarItem {
                Toggle("Include hidden & archived", isOn: $includeHidden)
            }
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Filter pickups")
    }

    // MARK: Set on selected

    var applyBar: some View {
        HStack(spacing: 10) {
            Text("Set on \(selection.count) selected:").foregroundStyle(.secondary)
            Picker("Field", selection: $applyField) {
                ForEach(applyFields) { Text($0.label).tag($0.id) }
            }
            .labelsHidden()
            .frame(width: 170)
            .onChange(of: applyField) { applyValue = "" }
            applyValueEditor.frame(width: 200)
            Button("Apply") { applyToSelected() }
                .disabled(selection.isEmpty || (applyValue.isEmpty && applyField.hasPrefix("tags")))
            if let lastApply {
                Text(lastApply).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Label("Measured and device-supplied values are locked", systemImage: "lock.fill")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
    }

    @ViewBuilder var applyValueEditor: some View {
        if applyField == "status" {
            Picker("Value", selection: $applyValue) {
                ForEach(PickupStatus.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .labelsHidden()
            .onAppear { if applyValue.isEmpty { applyValue = PickupStatus.active.rawValue } }
        } else if let list = model.library.options.lists.first(where: { $0.id == applyField }) {
            Picker("Value", selection: $applyValue) {
                Text("Clear (use device value)").tag("")
                ForEach(list.items.filter { !$0.isArchived }) { Text($0.label).tag($0.value) }
            }
            .labelsHidden()
        } else {
            TextField(applyField.hasPrefix("tags") ? "Tag" : "Value (empty clears)", text: $applyValue)
        }
    }

    func applyToSelected() {
        var set = 0, locked = 0
        for id in selection {
            guard let v = model.library.allViews.first(where: { $0.id == id }) else { continue }
            if constructionFields.contains(where: { $0.id == applyField }) {
                if v.fields.first(where: { $0.id == applyField })?.locked == true { locked += 1; continue }
                edit(v) { $0.construction[applyField] = applyValue.isEmpty ? nil : applyValue }
            } else {
                switch applyField {
                case "maker": edit(v) { $0.maker = applyValue }
                case "model": edit(v) { $0.model = applyValue }
                case "guitar": edit(v) { $0.guitar = applyValue }
                case "status": edit(v) { $0.status = PickupStatus(rawValue: applyValue) == .active ? nil : PickupStatus(rawValue: applyValue) }
                case "tags+", "tags-":
                    let tag = applyValue.trimmingCharacters(in: .whitespaces)
                    var tags = tagList(tagText(v))
                    if applyField == "tags+" { if !tags.contains(tag) { tags.append(tag) } } else { tags.removeAll { $0 == tag } }
                    model.bulkTagText[v.id] = tags.joined(separator: ", ")
                default: continue
                }
            }
            set += 1
        }
        let label = applyFields.first { $0.id == applyField }?.label ?? applyField
        lastApply = "\(label): changed \(set)" + (locked > 0 ? ", skipped \(locked) with a device value" : "") + ". Not saved yet."
    }

    // MARK: Table

    var table: some View {
        @Bindable var model = model
        return Table(rows, selection: $selection, sortOrder: $model.bulkSort) {
            Group {
                TableColumn("Name", value: \Row[key: "name"]) { (r: Row) in
                    HStack(spacing: 4) {
                        if changedIds.contains(r.id) { Circle().fill(Theme.gold).frame(width: 6, height: 6).help("Unsaved changes") }
                        TextField("Name", text: text(r.view, \.name))
                    }
                }
                .width(min: 150, ideal: 190)
                TableColumn("Status", value: \Row[key: "status"]) { (r: Row) in
                    Picker("", selection: Binding(
                        get: { pending(r.view).effectiveStatus },
                        set: { s in edit(r.view) { $0.status = s == .active ? nil : s } })) {
                        ForEach(PickupStatus.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                }
                .width(90)
                TableColumn("DC R 20 °C", value: \Row[key: "m.resistance20C"]) { (r: Row) in measured(r.view, .resistance20C, fallback: .resistance) }.width(80)
                TableColumn("Inductance", value: \Row[key: "m.inductanceH"]) { (r: Row) in measured(r.view, .inductanceH) }.width(75)
                TableColumn("Loaded peak", value: \Row[key: "m.loadedResonantHz"]) { (r: Row) in measured(r.view, .loadedResonantHz) }.width(80)
                TableColumn("Captured", value: \Row[key: "captured"]) { (r: Row) in
                    Text(Fmt.day(r.view.primary.sortDate)).monospacedDigit().foregroundStyle(.secondary)
                }
                .width(80)
            }
            Group {
                TableColumn("Maker", value: \Row[key: "maker"]) { (r: Row) in TextField("", text: text(r.view, \.maker)) }.width(min: 80, ideal: 110)
                TableColumn("Model", value: \Row[key: "model"]) { (r: Row) in TextField("", text: text(r.view, \.model)) }.width(min: 80, ideal: 110)
                TableColumn("Serial", value: \Row[key: "serial"]) { (r: Row) in TextField("", text: text(r.view, \.serial)) }.width(min: 60, ideal: 80)
                TableColumn("Installed in", value: \Row[key: "guitar"]) { (r: Row) in TextField("", text: text(r.view, \.guitar)) }.width(min: 80, ideal: 110)
                TableColumn("Tags", value: \Row[key: "tags"]) { (r: Row) in
                    TextField("", text: Binding(get: { tagText(r.view) }, set: { model.bulkTagText[r.id] = $0 }))
                }
                .width(min: 80, ideal: 120)
            }
            TableColumnForEach(constructionFields) { (f: BulkField) in
                TableColumn(f.label, value: \Row[key: "f." + f.id]) { (r: Row) in constructionCell(r.view, f) }.width(min: 90, ideal: 120)
            }
        }
    }

    @ViewBuilder func measured(_ v: PickupView, _ k: MetricKey, fallback: MetricKey? = nil) -> some View {
        let m = (v.bench ?? v.primary).metrics
        let value = m[k] ?? fallback.flatMap { m[$0] }
        HStack(spacing: 3) {
            Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(.tertiary)
            Text(value == nil ? "—" : Metric.def(k).format(value)).monospacedDigit().foregroundStyle(.secondary)
        }
        .help("Measured by the analyser (read-only)")
    }

    @ViewBuilder func constructionCell(_ v: PickupView, _ f: BulkField) -> some View {
        let resolved = v.fields.first { $0.id == f.id }
        if let resolved, resolved.locked {
            HStack(spacing: 3) {
                Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(.tertiary)
                Text(label(f.id, resolved.value)).foregroundStyle(.secondary).lineLimit(1)
            }
            .help("Supplied by the analyser (\(resolved.deviceRaw ?? "")), so it can't be changed here")
        } else {
            let b = Binding<String>(
                get: { pending(v).construction[f.id] ?? "" },
                set: { new in edit(v) { $0.construction[f.id] = new.isEmpty ? nil : new } })
            let hint = resolved.map { $0.source == .inferred ? "Inferred: \($0.value)" : "" } ?? ""
            if f.isList, let list = model.library.options.lists.first(where: { $0.id == f.id }) {
                Picker("", selection: b) {
                    Text(hint.isEmpty ? "—" : hint).tag("")
                    ForEach(list.items.filter { !$0.isArchived || $0.value == b.wrappedValue }) { Text($0.label).tag($0.value) }
                }
                .labelsHidden()
            } else {
                TextField(hint, text: b)
            }
        }
    }

    // MARK: Footer

    var footer: some View {
        let n = changedIds.count
        return HStack {
            Text("\(rows.count) pickups").foregroundStyle(.secondary)
            Text("· Click a column title to sort; click again to reverse. Blanks go last. Rows re-sort when you save.")
                .font(.caption).foregroundStyle(.tertiary).lineLimit(1)
            Spacer()
            if n > 0 { Text("\(n) pickup\(n == 1 ? "" : "s") changed").foregroundStyle(Theme.gold) }
            Button("Discard") { model.bulkDrafts = [:]; model.bulkTagText = [:]; lastApply = nil }
                .disabled(model.bulkDrafts.isEmpty && model.bulkTagText.isEmpty)
            Button("Save changes") { save() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(n == 0)
        }
        .padding(10)
    }

    func save() {
        let all = Dictionary(model.library.allViews.map { ($0.id, $0.pickup) }, uniquingKeysWith: { a, _ in a })
        let edits = changedIds.compactMap { id in all[id].map { pending(id, $0) } }
        Task {
            if await model.saveMany(edits) {
                model.bulkDrafts = [:]
                model.bulkTagText = [:]
                lastApply = nil
            }
        }
    }

    // MARK: Drafts

    func pending(_ v: PickupView) -> Pickup { pending(v.id, v.pickup) }

    func pending(_ id: String, _ orig: Pickup) -> Pickup {
        var p = model.bulkDrafts[id] ?? orig
        if let t = model.bulkTagText[id] { p.tags = tagList(t) }
        return p
    }

    func edit(_ v: PickupView, _ change: (inout Pickup) -> Void) {
        var p = model.bulkDrafts[v.id] ?? v.pickup
        change(&p)
        model.bulkDrafts[v.id] = p
    }

    func text(_ v: PickupView, _ kp: WritableKeyPath<Pickup, String>) -> Binding<String> {
        Binding(get: { pending(v)[keyPath: kp] }, set: { new in edit(v) { $0[keyPath: kp] = new } })
    }

    func tagText(_ v: PickupView) -> String { model.bulkTagText[v.id] ?? pending(v).tags.joined(separator: ", ") }

    func tagList(_ s: String) -> [String] {
        s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    func label(_ listId: String, _ value: String) -> String {
        model.library.options.lists.first { $0.id == listId }?.items.first { $0.value == value }?.label ?? value
    }
}
