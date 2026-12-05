import Foundation

/// Model sources other than the file itself: OpenSCAD renders and 3MF parts.
extension RemoteFiles {
    /// Renders an OpenSCAD design to STL on its host with the manifold backend, from the
    /// design's folder so include and use paths resolve.
    static func renderSCAD(_ path: String, on host: Host) async throws -> Data {
        let dir = (path as NSString).deletingLastPathComponent
        let cmd = """
        export PATH=/opt/homebrew/bin:/usr/local/bin:$PATH; t=$(mktemp "${TMPDIR:-/tmp}/swarm-scad.XXXXXX") && o=$t.stl && mv "$t" "$o"
        s=$(command -v openscad || ls /Applications/OpenSCAD*.app/Contents/MacOS/OpenSCAD 2>/dev/null | head -n 1)
        [ -n "$s" ] || { echo "OpenSCAD isn't installed on this machine." >&2; exit 3; }
        cd \(shellQuoted(dir)) && "$s" --backend=manifold -o "$o" \(shellQuoted((path as NSString).lastPathComponent)) >/dev/null 2>&1 \
          && base64 < "$o" | tr -d '\\n'; r=$?; rm -f "$o"; exit $r
        """
        // A render writes a temporary file and can take minutes: not worth running twice.
        let render = RemoteCommand(.script(cmd), timeout: 180, retry: .unsent) { out -> Data? in
            Data(base64Encoded: out.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let data = try await ConnectionPool.shared.run(render, on: host) else { throw SwarmError.commandFailed(code: 1) }
        return data
    }

    /// A 3MF's model XML parts, unzipped on the host so its G-code and thumbnails aren't
    /// downloaded.
    static func threeMFParts(_ path: String, on host: Host) async throws -> [(name: String, xml: Data)] {
        let script = "f=\(shellPath(path)); unzip -Z1 \"$f\" 2>/dev/null | grep -iE '^3D/.*\\.model$' | while IFS= read -r n; do "
            + "printf '\\n@@SWARM-PART %s\\n' \"$n\"; unzip -p \"$f\" \"$n\" | base64; done"
        let unzip = RemoteCommand(.line(script), timeout: 60, retry: .idempotent) { out -> [(name: String, xml: Data)] in
            out.components(separatedBy: "\n@@SWARM-PART ").dropFirst().compactMap { chunk in
                guard let nl = chunk.firstIndex(of: "\n") else { return nil }
                let b64 = chunk[chunk.index(after: nl)...].filter { !$0.isWhitespace }
                return Data(base64Encoded: String(b64)).map { (String(chunk[..<nl]), $0) }
            }
        }
        let parts = try await ConnectionPool.shared.run(unzip, on: host)
        guard !parts.isEmpty else { throw SwarmError.other("There's no model in \((path as NSString).lastPathComponent).") }
        return parts
    }
}
