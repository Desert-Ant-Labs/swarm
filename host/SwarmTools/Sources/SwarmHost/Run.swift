import Foundation

/// What a program printed and how it ended.
public struct RunResult: Sendable {
    public var status: Int32
    public var out: String
    public var err: String
    public var timedOut = false
    public var ok: Bool { status == 0 && !timedOut }
}

/// Runs programs with their arguments as a list, never through a shell, and stops them after a
/// timeout so a hung tmux server can't leave an agent's command waiting for good.
public enum Run {
    /// Homebrew's folders first: a non-login shell on a Mac lacks them, and tmux usually lives there.
    public static let searchPath = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]

    public static func find(_ program: String) -> String? {
        if program.contains("/") { return program }
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in searchPath + path where FileManager.default.isExecutableFile(atPath: dir + "/" + program) {
            return dir + "/" + program
        }
        return nil
    }

    @discardableResult
    public static func run(_ program: String, _ args: [String], input: Data? = nil, timeout: Double = 10) -> RunResult {
        guard let path = find(program) else { return RunResult(status: 127, out: "", err: "\(program): not found") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let out = Pipe(), err = Pipe(), inPipe = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = input == nil ? FileHandle.nullDevice : inPipe
        // Read both pipes while the program runs, so a big output can't fill a pipe and stall it.
        let box = Output()
        let group = DispatchGroup()
        for (pipe, isOut) in [(out, true), (err, false)] {
            group.enter()
            DispatchQueue.global().async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                box.set(data, isOut: isOut)
                group.leave()
            }
        }
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch {
            return RunResult(status: 127, out: "", err: "\(program): \(error.localizedDescription)")
        }
        if let input {
            inPipe.fileHandleForWriting.write(input)
            try? inPipe.fileHandleForWriting.close()
        }
        var timedOut = false
        if done.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if done.wait(timeout: .now() + 1) == .timedOut { kill(process.processIdentifier, SIGKILL); done.wait() }
        }
        group.wait()
        return RunResult(status: process.terminationStatus, out: box.text(true), err: box.text(false), timedOut: timedOut)
    }

    private final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var out = Data(), err = Data()
        func set(_ data: Data, isOut: Bool) {
            lock.lock(); defer { lock.unlock() }
            if isOut { out = data } else { err = data }
        }
        func text(_ isOut: Bool) -> String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: isOut ? out : err, as: UTF8.self)
        }
    }
}

/// tmux, on the server this shell runs in: tmux finds it from $TMUX, which the tools inherit.
public enum Tmux {
    /// Always with `-u`: run from the app over SSH there's no UTF-8 locale, and tmux then prints
    /// a tab or any non-ASCII character as `_`, which broke `list`'s columns.
    @discardableResult
    public static func run(_ args: [String], timeout: Double = 10) -> RunResult {
        Run.run("tmux", ["-u"] + args, timeout: timeout)
    }

    /// The server this shell runs in, as Swarm names it: empty for the default one.
    public static func socket(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        guard let tmux = environment["TMUX"], !tmux.isEmpty else { return "" }
        let path = String(tmux.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
        let name = (path as NSString).lastPathComponent
        return name == "default" ? "" : name
    }

    public static func exists(_ name: String) -> Bool {
        run(["has-session", "-t", "=" + name]).ok
    }

    /// The session the given pane belongs to: the one an agent runs in.
    public static func sessionName(pane: String?) -> String? {
        var args = ["display-message", "-p"]
        if let pane, !pane.isEmpty { args += ["-t", pane] }
        let r = run(args + ["#{session_name}"])
        let name = r.out.trimmingCharacters(in: .newlines)
        return r.ok && !name.isEmpty ? name : nil
    }

    /// A pane's screen as `swarm read` prints it: trailing spaces gone, blank runs squeezed to one
    /// line (like `cat -s`), then the last `lines`.
    public static func screen(_ captured: String, lines: Int) -> String {
        var out: [Substring] = []
        var blank = false
        for line in captured.split(separator: "\n", omittingEmptySubsequences: false) {
            var l = line
            while let last = l.last, last == " " || last == "\t" || last == "\r" { l = l.dropLast() }
            if l.isEmpty {
                if blank { continue }
                blank = true
            } else {
                blank = false
            }
            out.append(l)
        }
        // The capture ends with a newline, which split leaves as one empty piece.
        if captured.hasSuffix("\n"), out.last?.isEmpty == true { out.removeLast() }
        return out.suffix(max(lines, 0)).joined(separator: "\n")
    }
}
