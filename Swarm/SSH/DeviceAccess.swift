import Foundation
import Observation
import Crypto
import NIOSSH
import os

/// Which devices may sign in to your hosts, and asking for this one.
///
/// Every device has its own key (`DeviceKey`). A device leaves its public key in a
/// Devices folder in iCloud Drive; a device that already has access sees it there, asks
/// you, and adds it to every host. Revoking removes a key from every host and marks it
/// in the folder so it isn't asked about again. Public keys only: nothing secret syncs.
@MainActor
@Observable
final class DeviceAccess {
    struct Device: Identifiable, Hashable {
        var id: String { blob }
        let blob: String
        let name: String
        let date: String?
        var hosts: [String]
        let isThisDevice: Bool
    }

    struct Request: Identifiable, Hashable {
        var id: String { blob }
        let blob: String
        /// `ecdsa-sha2-nistp256 AAAA… swarm 2026-12-01 Paul's iPad`.
        let line: String
        var name: String { AccessLine.parse(line).first?.name ?? "A device" }
        /// The key's SHA256 fingerprint, as `ssh-keygen -l` shows it.
        var fingerprint: String {
            guard let data = Data(base64Encoded: blob) else { return "" }
            return "SHA256:" + Data(SHA256.hash(data: data)).base64EncodedString().replacingOccurrences(of: "=", with: "")
        }
    }

    /// Swarm keys on the hosts that answered, this device's first.
    private(set) var devices: [Device] = []
    /// Devices asking for access, not yet allowed or revoked.
    private(set) var requests: [Request] = []
    /// Requests set aside until the next launch.
    var dismissed: Set<String> = []
    /// Hosts that answered the last refresh.
    private(set) var checkedHosts: [String] = []
    private(set) var isRefreshing = false
    /// This device's public key line, for copying by hand.
    private(set) var publicLine: String?

    @ObservationIgnored private let hosts: HostStore
    @ObservationIgnored private let keys: KeyStore
    @ObservationIgnored private var ownBlob: String?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var seenRequests: Set<String> = []

    private static let pollInterval: Duration = .seconds(60)

    init(hosts: HostStore, keys: KeyStore) {
        self.hosts = hosts
        self.keys = keys
        publicLine = try? DeviceKey.publicLine()
        ownBlob = try? DeviceKey.publicBlob()
        #if DEBUG
        if DemoMode.isOn { return }
        #endif
        watch = Task { [weak self] in await self?.run() }
    }

    /// The first request to ask about now.
    var nextRequest: Request? { requests.first { !dismissed.contains($0.id) } }

    private func run() async {
        if let publicLine {
            await CloudDevices.publish(publicLine)
            #if os(macOS)
            Self.writeForScripts(publicLine)
            #endif
        }
        Logger.ssh.notice("access: old key \(self.keys.credential() != nil, privacy: .public), \(self.hosts.hosts.count, privacy: .public) hosts")
        await refresh()
        Logger.ssh.notice("access: \(self.devices.count, privacy: .public) devices on \(self.checkedHosts.count, privacy: .public) hosts")
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.pollInterval)
            let asking = Set(await CloudDevices.requests().map(\.blob))
            if !asking.subtracting(seenRequests).isEmpty { await refresh() }
        }
    }

    /// Reads every host's keys, adds this device's key where the old shared key got in,
    /// and collects the devices asking for access.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let all = hosts.hosts
        let own = ownBlob
        let revoked = await CloudDevices.revoked()
        let migrate = keys.credential() != nil && own.map { !revoked.contains($0) } == true
        let line = publicLine

        var found: [(host: String, entries: [AccessLine.Entry])] = []
        await withTaskGroup(of: (String, [AccessLine.Entry])?.self) { group in
            for host in all {
                group.addTask {
                    let text: String
                    do { text = try await ConnectionPool.shared.runScript(AccessLine.listScript, on: host) } catch {
                        Logger.ssh.error("access \(host.name, privacy: .public): \(String(describing: error), privacy: .public)")
                        return nil
                    }
                    var entries = AccessLine.parse(text)
                    if migrate, let own, let line, !entries.contains(where: { $0.blob == own }) {
                        do {
                            _ = try await ConnectionPool.shared.runScript(AccessLine.addScript(line), on: host)
                            entries += AccessLine.parse(line)
                            Logger.ssh.notice("access \(host.name, privacy: .public): added this device")
                        } catch {
                            Logger.ssh.error("access \(host.name, privacy: .public): \(String(describing: error), privacy: .public)")
                        }
                    }
                    return (host.name, entries)
                }
            }
            for await result in group { if let result { found.append(result) } }
        }

        var byBlob: [String: Device] = [:]
        var allBlobs: Set<String> = []
        for (host, entries) in found {
            for e in entries {
                allBlobs.insert(e.blob)
                guard e.isSwarm else { continue }
                if byBlob[e.blob] == nil {
                    byBlob[e.blob] = Device(blob: e.blob, name: e.name, date: e.date, hosts: [], isThisDevice: e.blob == own)
                }
                byBlob[e.blob]?.hosts.append(host)
            }
        }
        let order = all.map(\.name)
        devices = byBlob.values
            .map { d in var d = d; d.hosts.sort { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }; return d }
            .sorted { ($0.isThisDevice ? 0 : 1, $0.name) < ($1.isThisDevice ? 0 : 1, $1.name) }
        checkedHosts = found.map(\.host)

        let asking = await CloudDevices.requests()
        seenRequests = Set(asking.map(\.blob))
        // Only a device that got in can let others in.
        let inside = own.map(allBlobs.contains) ?? false
        requests = inside && !found.isEmpty
            ? asking.filter { $0.blob != own && !allBlobs.contains($0.blob) && !revoked.contains($0.blob) }
            : []
    }

    /// Adds the device's key to every host that answers.
    func allow(_ request: Request) async throws {
        try await everyHost(AccessLine.addScript(request.line))
        await CloudDevices.unrevoke(request.blob)
        await refresh()
    }

    /// Removes the device's key from every host that answers and marks the key revoked in iCloud.
    func revoke(_ device: Device) async throws {
        await CloudDevices.revoke(device.blob)
        try await everyHost(AccessLine.removeScript(blob: device.blob))
        await refresh()
    }

    func deny(_ request: Request) async {
        await CloudDevices.revoke(request.blob)
        requests.removeAll { $0.id == request.id }
    }

    /// Removes the old key shared through iCloud Keychain from the hosts, then from your devices.
    func removeOldKey() async throws {
        if let key = try? keys.credential()?.privateKey(),
           let blob = String(openSSHPublicKey: key.publicKey).split(separator: " ").dropFirst().first {
            try await everyHost(AccessLine.removeScript(blob: String(blob)))
        }
        keys.removeKey()
        await ConnectionPool.shared.dropAll()
        await refresh()
    }

    /// Runs the script on each host, failing when none took it.
    private func everyHost(_ script: String) async throws {
        var done = 0
        var lastError: Error?
        for host in hosts.hosts {
            do {
                _ = try await ConnectionPool.shared.runScript(script, on: host)
                done += 1
            } catch {
                lastError = error
            }
        }
        if done == 0, let lastError { throw lastError }
    }

    #if os(macOS)
    /// The Mac's public key where scripts/keys.sh finds it, in the app's container.
    private static func writeForScripts(_ line: String) {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Swarm", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? (line + "\n").write(to: folder.appendingPathComponent("device.pub"), atomically: true, encoding: .utf8)
    }
    #endif
}

/// The Devices folder in the app's iCloud Drive container: `<id>.pub` holds a device's
/// public key line, `<id>.revoked` marks one revoked or denied.
enum CloudDevices {
    private static func folder() async -> URL? {
        await Task.detached {
            guard let cloud = FileManager.default.url(forUbiquityContainerIdentifier: nil) else { return nil }
            let folder = cloud.appendingPathComponent("Devices", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }.value
    }

    static func id(_ blob: String) -> String {
        SHA256.hash(data: Data(blob.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func blob(of line: String) -> String {
        line.split(separator: " ").dropFirst().first.map(String.init) ?? ""
    }

    static func publish(_ line: String) async {
        guard let folder = await folder() else { return }
        let file = folder.appendingPathComponent(id(blob(of: line)) + ".pub")
        if (try? String(contentsOf: file, encoding: .utf8)) == line + "\n" { return }
        try? (line + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    static func requests() async -> [DeviceAccess.Request] {
        await files(ending: ".pub").compactMap { file in
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // One Swarm key and nothing else: a second line would go into authorized_keys as a key of its own.
            guard line.wholeMatch(of: #/(ecdsa-sha2-nistp256|ssh-ed25519) [A-Za-z0-9+\/=]+ swarm [^\n\r]*/#) != nil else { return nil }
            let b = blob(of: line)
            return DeviceAccess.Request(blob: b, line: line)
        }
    }

    /// Revoked keys, by their base64.
    static func revoked() async -> Set<String> {
        Set(await files(ending: ".revoked").compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
    }

    static func revoke(_ blob: String) async {
        guard let folder = await folder() else { return }
        try? blob.write(to: folder.appendingPathComponent(id(blob) + ".revoked"), atomically: true, encoding: .utf8)
    }

    static func unrevoke(_ blob: String) async {
        guard let folder = await folder() else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(id(blob) + ".revoked"))
    }

    /// The folder's files with that ending, asking iCloud for any not downloaded yet.
    private static func files(ending: String) async -> [URL] {
        guard let folder = await folder() else { return [] }
        return await Task.detached {
            let fm = FileManager.default
            let all = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for file in all where file.lastPathComponent.hasSuffix(ending + ".icloud") {
                let real = String(file.lastPathComponent.dropFirst().dropLast(".icloud".count))
                try? fm.startDownloadingUbiquitousItem(at: folder.appendingPathComponent(real))
            }
            return all.filter { $0.lastPathComponent.hasSuffix(ending) }
        }.value
    }
}
