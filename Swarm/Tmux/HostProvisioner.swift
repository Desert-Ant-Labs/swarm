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
    /// When each host was last given the kit, hosts whose last scan found it missing, and those
    /// with a repair under way. The scan stream sends a scan only when it changed, so news of a
    /// missing kit comes once and is kept here.
    @ObservationIgnored private var installed: [String: Date] = [:]
    @ObservationIgnored private var missing: Set<String> = []
    @ObservationIgnored private var repairing: Set<String> = []
    @ObservationIgnored private var detecting: Set<String> = []

    /// What kind of machine each host is, detected once and remembered.
    var machines: [String: Machine] = {
        let raw = UserDefaults.standard.dictionary(forKey: DefaultsKey.hostMachines) as? [String: String] ?? [:]
        return raw.compactMapValues(Machine.init(rawValue:))
    }() {
        didSet { UserDefaults.standard.set(machines.mapValues(\.rawValue), forKey: DefaultsKey.hostMachines) }
    }

    /// Called after each scan that reached the host; does only what hasn't been done. When the
    /// scan finds the kit gone, such as after a cleanup of the host's ~/.cache, it's put back,
    /// with this phone's push file.
    func prepare(_ host: Host, kitMissing: Bool = false) {
        let name = host.name
        if machines[name] == nil { detectMachine(host) }
        if kitted.insert(name).inserted {
            installed[name] = .now
            Task { try? await HostKit.install(on: host) }
        }
        if kitMissing { missing.insert(name) } else { missing.remove(name) }
        if kitMissing { repair(host) }
        writePush(host)
    }

    /// Puts the kit back while scans find it missing, at most once a minute, so a host where the
    /// install fails isn't hammered. Starts a minute after the last install, which a launch's own
    /// install may already have fixed.
    private func repair(_ host: Host) {
        let name = host.name
        guard repairing.insert(name).inserted else { return }
        Task {
            defer { repairing.remove(name) }
            let wait = 60 - Date.now.timeIntervalSince(installed[name] ?? .distantPast)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            while missing.contains(name) {
                installed[name] = .now
                try? await HostKit.install(on: host)
                pushWritten[name] = nil
                writePush(host)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// This phone's push token and settings, written again whenever either changes.
    private func writePush(_ host: Host) {
        #if os(iOS)
        let name = host.name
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
