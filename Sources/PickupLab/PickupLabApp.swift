import AppKit
import PickupLabCore
import SwiftUI

@main
struct PickupLabApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup("Pickup Lab", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 1050, minHeight: 680)
                .task { await model.start() }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Sync Device") { Task { await model.sync() } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.syncing)
                Button("Import Capture Files…") { ImportPanel.run(model) }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Divider()
                Button("Show Data Folder in Finder") { model.reveal(model.paths.root) }
            }
            CommandMenu("Go") {
                ForEach(Array(Section.allCases.enumerated()), id: \.element) { i, s in
                    Button(s.title) { model.section = s }
                        .keyboardShortcut(KeyEquivalent(Character("\(min(i + 1, 9))")), modifiers: .command)
                }
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

enum ImportPanel {
    @MainActor static func run(_ model: AppModel) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.allowedContentTypes = [.plainText]
        p.message = "Choose Tonefinder capture files (.txt) to import"
        if p.runModal() == .OK { Task { await model.importFiles(p.urls) } }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.section) {
                SwiftUI.Section("Pickups") {
                    ForEach([Section.library, .bulkEdit, .compare, .reports, .hidden]) { s in
                        // .tag must be the outermost modifier or List selection ignores the row.
                        Label(s.title, systemImage: s.icon)
                            .badge(s == .compare ? model.compareIds.count : s == .reports ? model.reportIds.count
                                   : s == .hidden ? model.library.allViews.count - model.library.views.count : 0)
                            .tag(s)
                    }
                }
                SwiftUI.Section("Explore") {
                    ForEach([Section.toneMap, .similar, .soundTarget, .loadSim, .pairing]) { s in
                        Label(s.title, systemImage: s.icon).tag(s)
                    }
                }
                SwiftUI.Section("Device") {
                    Label(Section.deviceFiles.title, systemImage: Section.deviceFiles.icon).tag(Section.deviceFiles)
                    Label(Section.syncLog.title, systemImage: Section.syncLog.icon).tag(Section.syncLog)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
            .safeAreaInset(edge: .top, spacing: 0) { AppNameHeader() }
            .safeAreaInset(edge: .bottom) { SyncStatusPanel().padding(10) }
        } detail: {
            ZStack {
            if model.config.showBackground {
                AtmosphereBackground(image: model.backgroundImage, opacity: model.config.backgroundOpacity)
            }
            Group {
                if let err = model.loadError {
                    EmptyHint(title: "Data folder problem", message: err, icon: "exclamationmark.triangle")
                } else {
                    switch model.section ?? .library {
                    case .library: LibraryView()
                    case .compare: CompareView()
                    case .toneMap: ToneMapView()
                    case .similar: SimilarView()
                    case .soundTarget: SoundTargetView()
                    case .loadSim: LoadSimView()
                    case .pairing: PairingView()
                    case .reports: ReportsView()
                    case .syncLog: SyncLogView()
                    case .hidden: HiddenArchivedView()
                    case .bulkEdit: BulkEditView()
                    case .deviceFiles: DeviceFilesView()
                    }
                }
            }
            // Let the atmosphere show through lists, forms and tables.
            .scrollContentBackground(model.config.showBackground ? .hidden : .automatic)
            }
        }
        .tint(Theme.gold)
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                Text(t)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: t) {
                        try? await Task.sleep(for: .seconds(4))
                        if model.toast == t { withAnimation { model.toast = nil } }
                    }
            }
        }
        .animation(.default, value: model.toast)
    }
}

struct SyncStatusPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(statusColor).frame(width: 8, height: 8)
                Text(model.deviceConfigured ? model.config.deviceBaseDescription.replacingOccurrences(of: "http://", with: "") : "No device set")
                    .font(.caption.weight(.medium)).lineLimit(1)
                Spacer()
            }
            if let s = model.lastSyncMessage ?? model.library.lastSync.map({ "\($0.message) · \(Fmt.date($0.at))" }) {
                Text(s).font(.caption2).foregroundStyle(.secondary).lineLimit(4).fixedSize(horizontal: false, vertical: true).help(s)
            }
            if model.localNetworkBlocked {
                HStack(spacing: 6) {
                    Button {
                        Task { await model.requestLocalNetwork() }
                    } label: {
                        if model.checkingLocalNetwork {
                            HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("Waiting for macOS…") }
                        } else {
                            Label("Allow network access…", systemImage: "network").fixedSize()
                        }
                    }
                    .disabled(model.checkingLocalNetwork)
                    .help("Asks macOS for Local Network permission. If you've blocked it before, opens System Settings so you can switch it on.")
                    Button { LocalNetworkAccess.openSystemSettings() } label: { Image(systemName: "gearshape") }
                        .help("Open System Settings > Privacy & Security > Local Network")
                }
                .controlSize(.small)
            }
            if let t = model.lastChecked {
                Text("Checked \(t.formatted(date: .omitted, time: .shortened))" + (model.nextCheck.map { " · next \($0.formatted(date: .omitted, time: .shortened))" } ?? ""))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                if model.deviceConfigured {
                    Button {
                        Task { await model.sync() }
                    } label: {
                        if model.syncing { ProgressView().controlSize(.small) } else { Label("Sync now", systemImage: "arrow.triangle.2.circlepath").fixedSize() }
                    }
                    .controlSize(.small)
                    .disabled(model.syncing)
                } else {
                    Button("Set up device…") { openSettings() }
                }
                Spacer()
                Text("\(model.library.captures.count) captures").font(.caption2).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    var statusColor: Color {
        guard model.deviceConfigured else { return .gray }
        if model.syncing { return Theme.gold }
        guard let last = model.library.lastSync else { return .gray }
        return last.ok ? Theme.ok : (last.offline == true ? .orange : .red)
    }
}


/// App name at the top of the sidebar, so it's identifiable in full screen where there's no title bar.
struct AppNameHeader: View {
    var body: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("Pickup Lab")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text("Built for the Tonefinder")
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
    }
}
