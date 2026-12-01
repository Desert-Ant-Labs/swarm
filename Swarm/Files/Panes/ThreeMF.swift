import Foundation
import simd

/// Reads 3MF model XML (meshes, components and the build) into placed triangles in
/// plate space.
enum ThreeMF {
    /// 3MF's 12 transform numbers, as 3 columns of 4.
    typealias Matrix = simd_double3x4

    private struct Object {
        var vertices: [SIMD3<Double>] = []
        var triangles: [SIMD3<UInt32>] = []
        var components: [(file: String?, id: String, transform: Matrix)] = []
    }

    /// Objects are keyed "file#id". Without a build list, everything in the root part
    /// is placed as is.
    static func triangles(_ parts: [(name: String, xml: Data)]) -> ([SIMD3<Float>], [UInt32])? {
        var objects: [String: Object] = [:]
        var build: [(id: String, transform: Matrix)] = []
        let root = parts.first { $0.name.lowercased().hasSuffix("3dmodel.model") }?.name ?? parts.first?.name ?? ""
        for part in parts {
            let reader = Reader(file: "/" + part.name)
            let parser = XMLParser(data: part.xml)
            parser.delegate = reader
            parser.shouldProcessNamespaces = false
            parser.parse()
            for (id, o) in reader.objects { objects["/\(part.name)#\(id)"] = o }
            if part.name == root { build = reader.build }
        }
        var points: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        func place(_ key: String, _ m: Matrix, depth: Int) {
            guard depth < 16, let o = objects[key] else { return }
            let base = UInt32(points.count)
            for v in o.vertices { points.append(SIMD3<Float>(apply(m, v))) }
            for t in o.triangles where t.x < UInt32(o.vertices.count) && t.y < UInt32(o.vertices.count) && t.z < UInt32(o.vertices.count) {
                indices += [base + t.x, base + t.y, base + t.z]
            }
            let file = String(key[..<key.lastIndex(of: "#")!])
            for c in o.components {
                place("\(c.file ?? file)#\(c.id)", compose(c.transform, then: m), depth: depth + 1)
            }
        }
        let rootFile = "/" + root
        let items = build.isEmpty ? objects.keys.filter { $0.hasPrefix(rootFile + "#") }.map { ($0, identity) }
                                  : build.map { ("\(rootFile)#\($0.id)", $0.transform) }
        for (key, m) in items { place(key, m, depth: 0) }
        return points.isEmpty ? nil : (points, indices)
    }

    static let identity = Matrix(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0))

    /// Parses 3MF's "m00 m01 … m32", a point (x y z 1) times the 4×3 matrix.
    static func parse(_ s: String?) -> Matrix {
        guard let s else { return identity }
        let n = s.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        guard n.count == 12 else { return identity }
        return Matrix(SIMD4(n[0], n[3], n[6], n[9]), SIMD4(n[1], n[4], n[7], n[10]), SIMD4(n[2], n[5], n[8], n[11]))
    }

    static func apply(_ m: Matrix, _ p: SIMD3<Double>) -> SIMD3<Double> {
        let v = SIMD4(p.x, p.y, p.z, 1)
        return SIMD3(simd_dot(m.columns.0, v), simd_dot(m.columns.1, v), simd_dot(m.columns.2, v))
    }

    /// `inner` first, then `outer`, from the images of the basis vectors and origin.
    static func compose(_ inner: Matrix, then outer: Matrix) -> Matrix {
        func col(_ i: Int) -> SIMD4<Double> {
            let o = apply(outer, apply(inner, .zero))
            let e: [SIMD3<Double>] = [SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)].map { apply(outer, apply(inner, $0)) - o }
            return SIMD4(e[0][i], e[1][i], e[2][i], o[i])
        }
        return Matrix(col(0), col(1), col(2))
    }

    private final class Reader: NSObject, XMLParserDelegate {
        let file: String
        var objects: [String: Object] = [:]
        var build: [(id: String, transform: Matrix)] = []
        private var current: String?

        init(file: String) { self.file = file }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String] = [:]) {
            switch name.split(separator: ":").last.map(String.init) ?? name {
            case "object":
                current = a["id"]
                if let id = current { objects[id] = Object() }
            case "vertex":
                guard let id = current, let x = Double(a["x"] ?? ""), let y = Double(a["y"] ?? ""), let z = Double(a["z"] ?? "") else { return }
                objects[id]?.vertices.append(SIMD3(x, y, z))
            case "triangle":
                guard let id = current, let v1 = UInt32(a["v1"] ?? ""), let v2 = UInt32(a["v2"] ?? ""), let v3 = UInt32(a["v3"] ?? "") else { return }
                objects[id]?.triangles.append(SIMD3(v1, v2, v3))
            case "component":
                guard let id = current, let ref = a["objectid"] else { return }
                let path = a.first { $0.key.hasSuffix("path") }?.value
                objects[id]?.components.append((path, ref, ThreeMF.parse(a["transform"])))
            case "item":
                if let ref = a["objectid"] { build.append((ref, ThreeMF.parse(a["transform"]))) }
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name.hasSuffix("object") { current = nil }
        }
    }
}
