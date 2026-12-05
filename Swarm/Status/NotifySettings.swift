import Foundation
import Observation

/// What this device is told about, and how: the notifications it shows itself, the pushes
/// your machines send it, and the Live Activity. Kept per device, since a phone in your
/// pocket wants more than the Mac you sit at.
@MainActor @Observable
final class NotifySettings {
    static let shared = NotifySettings()

    /// For one session, in place of the defaults.
    enum SessionRule: String, CaseIterable, Identifiable {
        case everything, needsYou, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .everything: "Everything"
            case .needsYou: "Only When It Needs You"
            case .off: "Off"
            }
        }
        var symbol: String {
            switch self {
            case .everything: "bell.badge"
            case .needsYou: "bell"
            case .off: "bell.slash"
            }
        }
    }

    /// What the Live Activity shows.
    enum LiveMode: String, CaseIterable, Identifiable {
        case all, waiting, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "Waiting and Working"
            case .waiting: "Only Waiting"
            case .off: "Off"
            }
        }
    }

    var enabled: Bool { didSet { save(enabled, DefaultsKey.notifyEnabled) } }
    var needsYou: Bool { didSet { save(needsYou, DefaultsKey.notifyNeedsYou) } }
    var finished: Bool { didSet { save(finished, DefaultsKey.notifyFinished) } }
    var sound: Bool { didSet { save(sound, DefaultsKey.notifySound) } }
    /// No push for a session someone typed in during the last 45 seconds: you're at it.
    var quietWhileTyping: Bool { didSet { save(quietWhileTyping, DefaultsKey.notifyQuietWhileTyping) } }
    var live: LiveMode { didSet { UserDefaults.standard.set(live.rawValue, forKey: DefaultsKey.notifyLive) } }
    /// Session id to its own rule; a session without one follows the settings above.
    private(set) var rules: [String: SessionRule] {
        didSet { UserDefaults.standard.set(rules.mapValues(\.rawValue), forKey: DefaultsKey.notifySessions) }
    }

    private init() {
        let d = UserDefaults.standard
        func flag(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) == nil ? fallback : d.bool(forKey: key) }
        enabled = flag(DefaultsKey.notifyEnabled, true)
        needsYou = flag(DefaultsKey.notifyNeedsYou, true)
        finished = flag(DefaultsKey.notifyFinished, true)
        sound = flag(DefaultsKey.notifySound, true)
        quietWhileTyping = flag(DefaultsKey.notifyQuietWhileTyping, true)
        live = d.string(forKey: DefaultsKey.notifyLive).flatMap(LiveMode.init) ?? .all
        rules = (d.dictionary(forKey: DefaultsKey.notifySessions) as? [String: String] ?? [:]).compactMapValues(SessionRule.init)
    }

    func rule(for id: String) -> SessionRule? { rules[id] }
    func setRule(_ rule: SessionRule?, for id: String) { rules[id] = rule }

    /// Whether a session needing you is worth telling about.
    func tellsNeedsYou(_ id: String) -> Bool {
        guard enabled else { return false }
        switch rules[id] {
        case .everything, .needsYou: return true
        case .off: return false
        case nil: return needsYou
        }
    }

    /// The session rules for one host's sessions, keyed as the host knows them: socket/name.
    func rules(onHost host: String) -> [(key: String, rule: SessionRule)] {
        rules.compactMap { id, rule in
            id.hasPrefix(host + "/") ? (String(id.dropFirst(host.count + 1)), rule) : nil
        }
        .sorted { $0.key < $1.key }
    }

    private func save(_ value: Bool, _ key: String) { UserDefaults.standard.set(value, forKey: key) }
}
