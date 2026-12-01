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
        let out = try await ConnectionPool.shared.run(cmd, on: host, timeout: 180)
        guard let data = Data(base64Encoded: out.trimmingCharacters(in: .whitespacesAndNewlines)), !data.isEmpty else {
            throw SwarmError.commandFailed(code: 1)
        }
        return data
    }


    /// A 3MF's model XML parts, unzipped on the host so its G-code and thumbnails aren't
    /// downloaded.
    static func threeMFParts(_ path: String, on host: Host) async throws -> [(name: String, xml: Data)] {
        let file = path.hasPrefix("~/") ? "$HOME/" + shellQuoted(String(path.dropFirst(2))) : shellQuoted(path)
        let script = "f=\(file); unzip -Z1 \"$f\" 2>/dev/null | grep -iE '^3D/.*\\.model$' | while IFS= read -r n; do "
            + "printf '\\n@@SWARM-PART %s\\n' \"$n\"; unzip -p \"$f\" \"$n\" | base64; done"
        let out = try await ConnectionPool.shared.run(script, on: host, timeout: 60)
        var parts: [(String, Data)] = []
        for chunk in out.components(separatedBy: "\n@@SWARM-PART ").dropFirst() {
            guard let nl = chunk.firstIndex(of: "\n") else { continue }
            let name = String(chunk[..<nl])
            let b64 = chunk[chunk.index(after: nl)...].filter { !$0.isWhitespace }
            if let data = Data(base64Encoded: String(b64)) { parts.append((name, data)) }
        }
        guard !parts.isEmpty else { throw SwarmError.other("There's no model in \((path as NSString).lastPathComponent).") }
        return parts
    }
}
