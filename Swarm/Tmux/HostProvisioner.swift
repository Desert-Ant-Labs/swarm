import Foundation
import Observation

/// What the app does once per host rather than on every scan: puts the `swarm` command and
/// skill there, writes this phone's push token and settings, and finds out what kind of machine it is.
@MainActor
@Observable
final class HostProvisioner {
    private let pool = ConnectionPool.shared
    /// Hosts given the `swarm` command and skill this launch.
    @ObservationIgnored private var kitted: Set<String> = []
    /// The push file last written to each host, so it's only sent again when it changes.
    @ObservationIgnored private var pushWritten: [String: RemoteCommand<Void>.Body] = [:]
    @ObservationIgnored private var detecting: Set<String> = []

    /// What kind of machine each host is, detected once and remembered.
    var machines: [String: Machine] = {
        let raw = UserDefaults.standard.dictionary(forKey: DefaultsKey.hostMachines) as? [String: String] ?? [:]
        return raw.compactMapValues(Machine.init(rawValue:))
    }() {
        didSet { UserDefaults.standard.set(machines.mapValues(\.rawValue), forKey: DefaultsKey.hostMachines) }
    }

    /// Called after each scan that reached the host; does only what hasn't been done.
    func prepare(_ host: Host) {
        let name = host.name
        if machines[name] == nil { detectMachine(host) }
        if kitted.insert(name).inserted, let kit = HostKit.install() {
            Task { try? await pool.run(kit, on: host) }
        }
        #if os(iOS)
        // This phone's push token and settings, written again whenever either changes.
        if let push = Push.shared.hostCommand(host: name), pushWritten[name] != push.body {
            pushWritten[name] = push.body
            Task {
                do { try await pool.run(push, on: host) } catch { pushWritten[name] = nil }
            }
        }
        #endif
    }

    private func detectMachine(_ host: Host) {
        guard detecting.insert(host.name).inserted else { return }
        Task {
            defer { detecting.remove(host.name) }
            guard let machine = await Machine.detect(on: host) else { return }
            machines[host.name] = machine
        }
    }
}
