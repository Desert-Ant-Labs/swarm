import SwiftUI
import SceneKit

/// The model view's camera for the zoom buttons: zoom changes the field of view, fit
/// returns to the starting view.
@MainActor
final class ModelCamera {
    fileprivate weak var view: SCNView?
    fileprivate var home: SCNNode?
    fileprivate var homeTransform = SCNMatrix4Identity
    fileprivate let homeFOV: CGFloat = 40

    func zoom(by factor: CGFloat) {
        guard let camera = view?.pointOfView?.camera else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.2
        camera.fieldOfView = (camera.fieldOfView / factor).clamped(to: 2...120)
        SCNTransaction.commit()
    }

    func fit() {
        guard let view, let home else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.25
        home.transform = homeTransform
        home.camera?.fieldOfView = homeFOV
        view.pointOfView = home
        SCNTransaction.commit()
    }

    /// A camera on the model's +Z side, far enough back to show all of it, orbiting the
    /// model's center.
    fileprivate func attach(to view: SCNView, scene: SCNScene) {
        self.view = view
        let (center, radius) = scene.rootNode.boundingSphere
        let node = SCNNode()
        node.camera = SCNCamera()
        node.camera?.fieldOfView = homeFOV
        let distance = CGFloat(max(radius, 0.001)) / sin(homeFOV / 2 * .pi / 180) * 1.1
        node.camera?.zFar = Double(distance) * 10
        node.camera?.zNear = Double(distance) / 1000
        node.position = SCNVector3(center.x, center.y, center.z + .init(distance))
        scene.rootNode.addChildNode(node)
        home = node
        homeTransform = node.transform
        view.pointOfView = node
        view.defaultCameraController.target = center
    }
}

/// SceneKit's view wrapped directly, since SwiftUI's SceneView hides its camera from
/// the zoom buttons.
struct ModelSceneView {
    let model: LoadedModel
    let camera: ModelCamera

    @MainActor func makeView() -> SCNView {
        let view = SCNView()
        view.scene = model.scene
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.backgroundColor = .clear
        camera.attach(to: view, scene: model.scene)
        return view
    }
}

#if os(macOS)
extension ModelSceneView: NSViewRepresentable {
    func makeNSView(context: Context) -> SCNView { makeView() }
    func updateNSView(_ view: SCNView, context: Context) {}
}
#else
extension ModelSceneView: UIViewRepresentable {
    func makeUIView(context: Context) -> SCNView { makeView() }
    func updateUIView(_ view: SCNView, context: Context) {}
}
#endif
