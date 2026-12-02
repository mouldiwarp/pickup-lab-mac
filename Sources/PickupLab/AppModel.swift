import AppKit
import Observation
import PickupLabCore
import SwiftUI
import UserNotifications

enum Section: String, CaseIterable, Identifiable, Hashable {
    case library, bulkEdit, compare, toneMap, similar, soundTarget, loadSim, pairing, reports, syncLog, hidden, deviceFiles
    var id: String { rawValue }
    var title: String {
        switch self {
        case .library: "Library"
        case .bulkEdit: "Bulk Edit"
        case .compare: "Compare"
        case .toneMap: "Tone Map"
        case .similar: "Find Similar"
        case .soundTarget: "Sound Target"
        case .loadSim: "Load Simulator"
        case .pairing: "Neck / Bridge Pairing"
        case .reports: "Reports"
        case .syncLog: "Sync Log"
        case .hidden: "Hidden & Archived"
        case .deviceFiles: "Device Files"
        }
    }
    var icon: String {
        switch self {
        case .library: "square.grid.2x2"
        case .bulkEdit: "tablecells"
        case .compare: "chart.xyaxis.line"
        case .toneMap: "circle.grid.cross"
        case .similar: "point.3.connected.trianglepath.dotted"
        case .soundTarget: "slider.horizontal.3"
        case .loadSim: "cable.connector"
        case .pairing: "link"
        case .reports: "doc.richtext"
        case .syncLog: "clock.arrow.circlepath"
        case .hidden: "eye.slash"
        case .deviceFiles: "externaldrive.badge.minus"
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
    /// Unsaved Bulk Edit changes, kept while you move around the app.
    var bulkDrafts: [String: Pickup] = [:]
    var bulkTagText: [String: String] = [:]

    var syncing = false
    var lastSyncMessage: String?
    /// When the device was last checked (manual or background), and when the next background check is due.
    var lastChecked: Date?
    /// Result of the last Local Network permission check, and whether one is running.
    var localNetwork: LocalNetworkAccess.Status?
    var checkingLocalNetwork = false
    /// True when the last device error looks like macOS Local Network privacy blocking us.
    var localNetworkBlocked: Bool {
        if localNetwork == .denied { return true }
        if localNetwork == .granted { return false }
        let msg = lastSyncMessage ?? library.lastSync?.message ?? ""
        return msg.localizedCaseInsensitiveContains("local network access")
    }

    /// Asks macOS for Local Network access (shows its prompt the first time). If it's allowed, syncs straight away;
    /// if it's blocked, opens the right System Settings page.
    func requestLocalNetwork() async {
        checkingLocalNetwork = true
        let s = await LocalNetworkAccess.request()
        checkingLocalNetwork = false
        localNetwork = s
        switch s {
        case .granted:
            toast = "Local network access allowed"
            if deviceConfigured { await sync() }
        case .denied:
            toast = "macOS is blocking local network access. Turn on Pickup Lab in the Local Network list."
            LocalNetworkAccess.openSystemSettings()
        case .undetermined:
            toast = "Couldn't confirm local network access. Check System Settings > Privacy & Security > Local Network."
        }
    }
    var nextCheck: Date?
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
        nextCheck = nil
        guard minutes > 0 else { return }
        autoSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.nextCheck = Date().addingTimeInterval(Double(minutes) * 60)
                try? await Task.sleep(for: .seconds(Double(minutes) * 60))
                if Task.isCancelled { return }
                guard let self, self.deviceConfigured else { continue }
                await self.sync(background: true)
            }
        }
    }

    /// Checks the device and downloads anything new. Background checks only log when something happens.
    func sync(background: Bool = false) async {
        guard !syncing else { return }
        guard deviceConfigured else {
            lastSyncMessage = "Set the device address in Settings > Device"
            return
        }
        syncing = true
        defer { syncing = false }
        let client = DeviceClient(config: config)
        var opts = SyncOptions(delayBetweenDownloadsMs: config.delayBetweenDownloadsMs, inGuitar: config.inGuitar)
        opts.quiet = background
        let r = await store.sync(from: client, options: opts)
        lastSyncMessage = r.message
        lastChecked = Date()
        await reload()
        if section == .deviceFiles { await refreshDeviceFiles() }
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
        await saveMany([p])
    }

    /// Save several edited pickups at once. Device-supplied values are protected by the store.
    @discardableResult
    func saveMany(_ ps: [Pickup]) async -> Bool {
        guard !ps.isEmpty else { return true }
        do {
            let refused = try await store.updatePickups(ps)
            await reload()
            if refused > 0 {
                toast = "Saved. \(refused) change\(refused == 1 ? "" : "s") to device values were ignored"
            } else if ps.count > 1 {
                toast = "Saved changes to \(ps.count) pickups"
            }
            return true
        } catch { toast = error.localizedDescription; return false }
    }

    func merge(into target: String, from source: String) async {
        do { try await store.mergePickups(into: target, from: source); await reload() } catch { toast = error.localizedDescription }
        if selectedPickup == source { selectedPickup = target }
    }

    // MARK: hide / archive

    func setStatus(_ status: PickupStatus, _ ids: [String]) async {
        guard !ids.isEmpty else { return }
        do {
            try await store.setStatus(status, for: ids)
            if status != .active {
                compareIds.removeAll { ids.contains($0) }
                reportIds.removeAll { ids.contains($0) }
                if let s = selectedPickup, ids.contains(s), section == .library { selectedPickup = nil }
            }
            await reload()
            let n = ids.count == 1 ? (library.view(ids[0])?.name ?? "1 pickup") : "\(ids.count) pickups"
            toast = status == .active ? "Restored \(n) to the library" : "\(status.label): \(n)"
        } catch { toast = error.localizedDescription }
    }

    func deleteFromLibrary(_ ids: [String], trashRaw: Bool) async {
        guard !ids.isEmpty else { return }
        do {
            let r = try await store.deleteFromLibrary(ids, trashRaw: trashRaw)
            compareIds.removeAll { ids.contains($0) }
            reportIds.removeAll { ids.contains($0) }
            if let s = selectedPickup, ids.contains(s) { selectedPickup = nil }
            await reload()
            toast = "Deleted \(r.pickups) pickup\(r.pickups == 1 ? "" : "s") from the library"
                + (trashRaw ? " (\(r.rawTrashed) raw file\(r.rawTrashed == 1 ? "" : "s") moved to Trash)" : "")
        } catch { toast = error.localizedDescription }
    }

    // MARK: device files

    var deviceFiles: [DeviceFile] = []
    var deviceFilesError: String?
    var deviceBusy = false
    var deviceIndex: [String: IndexEntry] = [:]
    var verifiedBackups: Set<String> = []

    func refreshDeviceFiles() async {
        guard deviceConfigured else { deviceFilesError = "Set the device address in Settings > Device"; return }
        deviceBusy = true
        defer { deviceBusy = false }
        do {
            let files = try await DeviceClient(config: config).list()
            deviceFiles = files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            deviceFilesError = nil
        } catch {
            deviceFilesError = error.localizedDescription
        }
        await refreshBackupStatus()
    }

    func refreshBackupStatus() async {
        deviceIndex = (try? await store.loadCaptures().index) ?? [:]
        var ok: Set<String> = []
        for f in deviceFiles where await store.hasVerifiedBackup(f.name, size: f.size) { ok.insert(f.name) }
        verifiedBackups = ok
    }

    /// Deletes the given files from the Tonefinder (only those with a verified local backup).
    func deleteFromDevice(_ files: [DeviceFile], thenMark status: PickupStatus?) async -> [DeviceDeleteResult] {
        deviceBusy = true
        let results = await store.deleteFromDevice(files, device: DeviceClient(config: config))
        deviceBusy = false
        if let status {
            let deleted = Set(results.filter(\.ok).map(\.name))
            let ids = Set(files.filter { deleted.contains($0.name) }.compactMap { library.viewForDeviceFile($0.name, index: deviceIndex)?.id })
            if !ids.isEmpty { await setStatus(status, Array(ids)) }
        }
        await reload()
        await refreshDeviceFiles()
        let ok = results.filter(\.ok).count, bad = results.count - ok
        toast = "Deleted \(ok) file\(ok == 1 ? "" : "s") from the device" + (bad > 0 ? ", \(bad) not deleted" : "")
        return results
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

    /// Cached so the window background isn't re-read from disk on every redraw.
    @ObservationIgnored private var bgCache: (path: String, image: NSImage?)?
    var backgroundImage: NSImage? {
        let p = config.backgroundImagePath
        guard !p.isEmpty else { return nil }
        if let c = bgCache, c.path == p { return c.image }
        let img = NSImage(contentsOf: DataPaths.resolve(p))
        bgCache = (p, img)
        return img
    }

    var logo: NSImage? {
        guard !config.logoPath.isEmpty else { return nil }
        return NSImage(contentsOf: DataPaths.resolve(config.logoPath))
    }
}
