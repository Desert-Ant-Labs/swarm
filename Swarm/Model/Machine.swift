import Foundation

/// The kind of computer a host is, for its icon.
enum Machine: String {
    case macbook, macMini, macStudio, iMac, macPro, raspberryPi, laptop, desktop, server

    init(describing text: String) {
        let t = text.lowercased()
        if t.contains("macbook") { self = .macbook }
        else if t.contains("mac mini") { self = .macMini }
        else if t.contains("mac studio") { self = .macStudio }
        else if t.contains("imac") { self = .iMac }
        else if t.contains("mac pro") { self = .macPro }
        else if t.contains("raspberry") { self = .raspberryPi }
        else if t.contains("laptop") || t.contains("convertible") || t.contains("tablet") { self = .laptop }
        else if t.contains("desktop") { self = .desktop }
        else { self = .server }
    }

    /// A laptop symbol for laptops, a Mac mini for every other machine.
    var symbol: String {
        switch self {
        case .macbook, .laptop: "laptopcomputer"
        default: "macmini"
        }
    }

    /// Asks the host what it is: the Mac model name, or Linux's board and systemd chassis. Nil when it doesn't answer.
    static func detect(on host: Host) async -> Machine? {
        try? await ConnectionPool.shared.run(detection, on: host)
    }

    private static let detection = RemoteCommand(.line("""
        if [ "$(uname)" = Darwin ]; then system_profiler SPHardwareDataType 2>/dev/null | awk -F': ' '/Model Name/{print $2; exit}'; \
        else tr -d '\\0' 2>/dev/null < /proc/device-tree/model; echo; hostnamectl chassis 2>/dev/null; fi; true
        """), retry: .idempotent) { Machine(describing: $0) }
}
