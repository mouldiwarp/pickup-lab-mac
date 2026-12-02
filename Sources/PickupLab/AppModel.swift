import AppKit
import Observation
import PickupLabCore
import SwiftUI
import UserNotifications

enum Section: String, CaseIterable, Identifiable, Hashable {
    case library, compare, toneMap, similar, soundTarget, loadSim, pairing, reports, syncLog
    var id: String { rawValue }
    var title: String {
        switch self {
        case .library: "Library"
        case .compare: "Compare"
        case .toneMap: "Tone Map"
        case .similar: "Find Similar"
        case .soundTarget: "Sound Target"
        case .loadSim: "Load Simulator"
        case .pairing: "Neck / Bridge Pairing"
        case .reports: "Reports"
        case .syncLog: "Sync Log"
        }
    }
    var icon: String {
        switch self {
        case .library: "square.grid.2x2"
        case .compare: "chart.xyaxis.line"
        case .toneMap: "circle.grid.cross"
        case .similar: "point.3.connected.trianglepath.dotted"
        case .soundTarget: "slider.horizontal.3"
        case .loadSim: "cable.connector"
        case .pairing: "link"
        case .reports: "doc.richtext"
        case .syncLog: "clock.arrow.circlepath"
        }
    }
}

@MainActor @Observable
final class AppModel {
    var config: AppConfig
    private(set) var store: Store
    private(set) var library = Library.empty
    var loadError: String?

    var section: Section? = .library
    var selectedPickup: String?
    /// Pickups chosen for Compare (max 6) and Reports (max 3).
    var compareIds: [String] = []
    var reportIds: [String] = []

    var syncing = false
    var lastSyncMessage: String?
    var toast: String?
    var connectionTest: String?

    private var autoSyncTask: Task<Void, Never>?

    static let maxCompare = 6
    static let maxReport = 3

    init() {
        let cfg = AppConfigStore.load()
        config = cfg
        store = Store(paths: DataPaths(cfg), backupsToKeep: cfg.backupsToKeep)
    }

    var paths: DataPaths { DataPaths(config) }
    var deviceConfigured: Bool { !DeviceClient.cleanHost(config.deviceHost).isEmpty }

    // MARK: lifecycle

    func start() async {
        await reload()
        if config.syncOnLaunch && deviceConfigured { await sync() }
        scheduleAutoSync()
        if config.notifyOnNewCaptures {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
    }

    func reload() async {
        do {
            let caps = try await store.loadCaptures()
            let picks = try await store.loadPickups()
            let opts = try await store.loadOptions()
            let log = (try? await store.loadSyncLog()) ?? []
            let lib = await Task.detached { Library(captures: caps.captures, pickups: picks.pickups, options: opts, syncLog: log) }.value
            library = lib
            loadError = nil
            compareIds.removeAll { lib.view($0) == nil }
            reportIds.removeAll { lib.view($0) == nil }
        } catch {
            loadError = "Could not read the data folder: \(error.localizedDescription)"
        }
    }

    /// Persist config. Rebuilds the store if folders changed, and reschedules auto-sync.
    func saveConfig() {
        do { try AppConfigStore.save(config) } catch { toast = "Could not save settings: \(error.localizedDescription)" }
        if store.paths != DataPaths(config) {
            store = Store(paths: DataPaths(config), backupsToKeep: config.backupsToKeep)
            Task { await reload() }
        } else {
            let n = config.backupsToKeep
            Task { await store.setBackupsToKeep(n) }
        }
        scheduleAutoSync()
    }

    // MARK: sync

    func scheduleAutoSync() {
        autoSyncTask?.cancel()
        let minutes = config.autoSyncMinutes
        guard minutes > 0 else { return }
        autoSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double(minutes) * 60))
                if Task.isCancelled { return }
                guard let self, self.deviceConfigured else { continue }
                await self.sync()
            }
        }
    }

    func sync() async {
        guard !syncing else { return }
        guard deviceConfigured else {
            lastSyncMessage = "Set the device address in Settings > Device"
            return
        }
        syncing = true
        defer { syncing = false }
        let client = DeviceClient(config: config)
        let opts = SyncOptions(delayBetweenDownloadsMs: config.delayBetweenDownloadsMs, inGuitar: config.inGuitar)
        let r = await store.sync(from: client, options: opts)
        lastSyncMessage = r.message
        await reload()
        if !r.newCaptures.isEmpty && config.notifyOnNewCaptures { notify(r) }
    }

    func testConnection() async {
        connectionTest = "Testing…"
        do {
            let files = try await DeviceClient(config: config).list()
            connectionTest = "Connected: \(files.count) capture files on the device"
        } catch {
            connectionTest = "Failed: \(error.localizedDescription)"
        }
    }

    private func notify(_ r: SyncLogEntry) {
        let c = UNMutableNotificationContent()
        c.title = "Pickup Lab"
        let names = r.newCaptures.compactMap { library.capture($0)?.name }
        c.body = "\(r.newCaptures.count) new capture\(r.newCaptures.count == 1 ? "" : "s"): " + names.prefix(4).joined(separator: ", ")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: r.at, content: c, trigger: nil))
    }

    // MARK: edits

    func save(_ p: Pickup) async {
        do { try await store.updatePickup(p); await reload() } catch { toast = error.localizedDescription }
    }

    func merge(into target: String, from source: String) async {
        do { try await store.mergePickups(into: target, from: source); await reload() } catch { toast = error.localizedDescription }
        if selectedPickup == source { selectedPickup = target }
    }

    func split(_ captureId: String) async {
        do {
            if let id = try await store.splitCapture(captureId) { await reload(); toast = "Split into new pickup \(id)" }
        } catch { toast = error.localizedDescription }
    }

    func saveOptions(_ o: OptionsConfig) async {
        do { try await store.saveOptions(o); await reload() } catch { toast = error.localizedDescription }
    }

    func importFiles(_ urls: [URL]) async {
        do {
            let r = try await store.importFiles(urls, rule: config.inGuitar)
            toast = "Imported \(r.added), already known \(r.skipped)" + (r.errors.isEmpty ? "" : ", \(r.errors.count) failed")
            await reload()
        } catch { toast = error.localizedDescription }
    }

    func reimport() async {
        do {
            let r = try await store.reimportFromRaw(rule: config.inGuitar)
            toast = "Rebuilt \(r.captures) captures from \(r.files) raw files" + (r.errors > 0 ? " (\(r.errors) errors)" : "")
            await reload()
        } catch { toast = error.localizedDescription }
    }

    func reapplyInGuitar() async {
        do {
            let n = try await store.reapplyInGuitar(config.inGuitar)
            toast = "\(n) capture\(n == 1 ? "" : "s") changed"
            await reload()
        } catch { toast = error.localizedDescription }
    }

    func restore(_ backup: String) async {
        do { try await store.restoreBackup(backup); toast = "Restored \(backup)"; await reload() } catch { toast = error.localizedDescription }
    }

    // MARK: selections

    func toggleCompare(_ id: String) {
        if let i = compareIds.firstIndex(of: id) { compareIds.remove(at: i) }
        else if compareIds.count < Self.maxCompare { compareIds.append(id) }
        else { toast = "Compare holds up to \(Self.maxCompare) pickups" }
    }

    func toggleReport(_ id: String) {
        if let i = reportIds.firstIndex(of: id) { reportIds.remove(at: i) }
        else if reportIds.count < Self.maxReport { reportIds.append(id) }
        else { toast = "A report covers up to \(Self.maxReport) pickups" }
    }

    func open(_ pickupId: String) {
        section = .library
        selectedPickup = pickupId
    }

    func reveal(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: branding

    var logo: NSImage? {
        guard !config.logoPath.isEmpty else { return nil }
        return NSImage(contentsOf: DataPaths.resolve(config.logoPath))
    }
}
