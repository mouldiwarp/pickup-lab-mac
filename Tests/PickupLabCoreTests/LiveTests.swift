import Foundation
import Testing
@testable import PickupLabCore

/// Opt-in checks against real data and a real device. Read-only: GET /serverFiles and one capture.
/// Run with: PICKUPLAB_LIVE_HOST=<ip> PICKUPLAB_LIVE_DATA=<data folder> swift test --filter Live
@Suite struct LiveTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PICKUPLAB_LIVE_DATA"] != nil))
    func readsExistingData() async throws {
        let root = DataPaths.resolve(ProcessInfo.processInfo.environment["PICKUPLAB_LIVE_DATA"]!)
        let store = Store(paths: DataPaths(root: root))
        let caps = try await store.loadCaptures()
        let picks = try await store.loadPickups()
        let lib = Library(captures: caps.captures, pickups: picks.pickups, options: try await store.loadOptions(), syncLog: [])
        print("LIVE data: \(caps.captures.count) captures, \(lib.views.count) pickups, DNA model \(lib.model.kind) n=\(lib.model.samples)")
        #expect(!caps.captures.isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["PICKUPLAB_LIVE_HOST"] != nil))
    func listsDevice() async throws {
        let client = DeviceClient(host: ProcessInfo.processInfo.environment["PICKUPLAB_LIVE_HOST"]!)
        let files = try await client.list()
        print("LIVE device: \(files.count) files")
        #expect(!files.isEmpty)
        if let hash = files.first(where: { $0.name.contains("#") }) ?? files.first {
            let d = try await client.download(hash.name)
            print("LIVE download \(hash.name): \(d.count) bytes (listed \(hash.size))")
            #expect(d.count == hash.size)
            _ = try TonefinderParser.parse(String(decoding: d, as: UTF8.self))
        }
    }
}
