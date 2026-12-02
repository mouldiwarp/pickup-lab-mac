import AppKit
import Foundation
import Network

/// macOS Local Network privacy (macOS 15+). There's no API to read the setting, so we advertise and
/// browse for our own Bonjour service: that asks macOS for permission (showing its prompt the first time)
/// and tells us whether it was granted.
enum LocalNetworkAccess {
    enum Status: Sendable, Equatable {
        case granted, denied, undetermined
        var label: String {
            switch self {
            case .granted: "Allowed"
            case .denied: "Blocked"
            case .undetermined: "Not confirmed"
            }
        }
    }

    static let serviceType = "_pickuplab._tcp"

    /// Triggers the macOS prompt if it hasn't been answered, then reports the result.
    /// Waits up to `timeout` seconds so there's time to click Allow.
    static func request(timeout: Double = 30) async -> Status {
        await withCheckedContinuation { (cont: CheckedContinuation<Status, Never>) in
            Probe(cont).start(timeout: timeout)
        }
    }

    /// Opens System Settings > Privacy & Security > Local Network.
    @MainActor static func openSystemSettings() {
        let urls = ["x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork",
                    "x-apple.systempreferences:com.apple.preference.security"]
        for s in urls { if let u = URL(string: s), NSWorkspace.shared.open(u) { return } }
    }

    private final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var cont: CheckedContinuation<Status, Never>?
        private var listener: NWListener?
        private var browser: NWBrowser?
        private var sawPolicyDenied = false
        private let queue = DispatchQueue(label: "pickuplab.localnetwork")

        init(_ c: CheckedContinuation<Status, Never>) { cont = c }

        func start(timeout: Double) {
            queue.async { [self] in
                do {
                    let l = try NWListener(using: .tcp)
                    l.service = NWListener.Service(name: "PickupLab-\(UUID().uuidString.prefix(8))", type: LocalNetworkAccess.serviceType)
                    l.newConnectionHandler = { $0.cancel() }
                    l.stateUpdateHandler = { _ in }
                    listener = l
                    l.start(queue: queue)
                } catch {
                    finish(.undetermined); return
                }
                let b = NWBrowser(for: .bonjour(type: LocalNetworkAccess.serviceType, domain: nil), using: .tcp)
                b.stateUpdateHandler = { [self] state in
                    switch state {
                    case .waiting(let e), .failed(let e):
                        // -65570 = kDNSServiceErr_PolicyDenied. Also reported while the prompt is still on screen,
                        // so only treat it as "blocked" if nothing better turns up before the timeout.
                        if case .dns(let code) = e, code == -65570 { sawPolicyDenied = true }
                    default: break
                    }
                }
                b.browseResultsChangedHandler = { [self] results, _ in
                    if !results.isEmpty { finish(.granted) }
                }
                browser = b
                b.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout) { [self] in finish(sawPolicyDenied ? .denied : .undetermined) }
            }
        }

        private func finish(_ s: Status) {
            lock.lock(); let c = cont; cont = nil; lock.unlock()
            guard let c else { return }
            browser?.browseResultsChangedHandler = nil
            browser?.stateUpdateHandler = nil
            browser?.cancel(); listener?.cancel()
            browser = nil; listener = nil
            c.resume(returning: s)
        }
    }
}
