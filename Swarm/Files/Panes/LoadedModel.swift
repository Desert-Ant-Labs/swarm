import SwiftUI
import SceneKit
import ModelIO
import SceneKit.ModelIO

/// A model file read into a matte scene, with its bounding box size in mm.
struct LoadedModel: @unchecked Sendable {
    let scene: SCNScene
    /// The downloaded file for opening in its app; nil for a 3MF, whose parts came
    /// unzipped from the host.
    let file: URL?
    let size: String

    /// A 3MF's meshes placed per its build, flat shaded, and turned from Z up to Y up.
    init?(threeMF parts: [(name: String, xml: Data)]) {
        guard let (positions, indices) = ThreeMF.triangles(parts), !indices.isEmpty else { return nil }
        var corners: [SCNVector3] = []
        var normals: [SCNVector3] = []
        corners.reserveCapacity(indices.count)
        normals.reserveCapacity(indices.count)
        for t in stride(from: 0, to: indices.count - 2, by: 3) {
            let a = positions[Int(indices[t])], b = positions[Int(indices[t + 1])], c = positions[Int(indices[t + 2])]
            let u = SIMD3(b.x - a.x, b.y - a.y, b.z - a.z), v = SIMD3(c.x - a.x, c.y - a.y, c.z - a.z)
            var n = simd_cross(u, v)
            let len = simd_length(n)
            if len > 0 { n /= len }
            let normal = SCNVector3(n.x, n.y, n.z)
            for p in [a, b, c] { corners.append(SCNVector3(p.x, p.y, p.z)); normals.append(normal) }
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: corners), SCNGeometrySource(normals: normals)],
                                   elements: [SCNGeometryElement(indices: (0..<UInt32(corners.count)).map { $0 }, primitiveType: .triangles)])
        let scene = SCNScene()
        let node = SCNNode(geometry: geometry)
        node.eulerAngles.x = -.pi / 2
        scene.rootNode.addChildNode(node)
        self.init(scene: scene, file: nil)
    }

    private init(scene: SCNScene, file: URL?) {
        let material = SCNMaterial()
        material.diffuse.contents = PlatformColor(white: 0.72, alpha: 1)
        material.lightingModel = .physicallyBased
        material.roughness.contents = 0.75
        scene.rootNode.enumerateChildNodes { node, _ in node.geometry?.materials = [material] }
        let (low, high) = scene.rootNode.boundingBox
        let d = [high.x - low.x, high.y - low.y, high.z - low.z].map { Double($0) }
        self.scene = scene
        self.file = file
        size = d.map { $0 >= 100 ? String(format: "%.0f", $0) : String(format: "%.1f", $0) }.joined(separator: " × ") + " mm"
    }

    init?(data: Data, ext: String, name: String) {
        guard MDLAsset.canImportFileExtension(ext.lowercased()),
              let file = TemporaryFiles.write(data, named: name, folder: "Models") else { return nil }
        let asset = MDLAsset(url: file)
        guard asset.count > 0 else { return nil }
        self.init(scene: SCNScene(mdlAsset: asset), file: file)
    }
}
