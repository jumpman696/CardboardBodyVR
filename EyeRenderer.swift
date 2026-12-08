import SwiftUI
import SceneKit
import ARKit

struct DistortedEyeView: UIViewRepresentable {
    @ObservedObject var core: VRCore
    let eyeOffset: Float
    let distort: Bool

    func makeUIView(context: Context) -> ARSCNView {
        let v = ARSCNView()
        v.session = core.session
        v.scene = core.scene
        v.autoenablesDefaultLighting = true
        let cam = SCNCamera()
        cam.zNear = 0.05
        cam.zFar = 100
        cam.fieldOfView = 82
        let eye = SCNNode()
        eye.camera = cam
        eye.position = SCNVector3(eyeOffset, 0, 0)
        v.pointOfView?.addChildNode(eye)
        v.pointOfView = eye
        if distort { v.technique = Self.barrelTechnique() }
        return v
    }

    func updateUIView(_ v: ARSCNView, context: Context) {
        v.scene.background.contents = (core.mode == .pureVR) ? UIColor.black : core.session.currentFrame?.capturedImage
    }

    static func barrelTechnique() -> SCNTechnique? {
        let glsl = """
        uniform sampler2D colorSampler;
        varying vec2 uv;
        void main() {
            vec2 p = uv * 2.0 - 1.0;
            float r2 = dot(p, p);
            vec2 d = p * (1.0 + 0.22 * r2 + 0.06 * r2 * r2);
            vec2 tc = (d + 1.0) * 0.5;
            if (tc.x < 0.0 || tc.x > 1.0 || tc.y < 0.0 || tc.y > 1.0) { gl_FragColor = vec4(0.0, 0.0, 0.0, 1.0); }
            else { gl_FragColor = texture2D(colorSampler, tc); }
        }
        """
        let dict: [String: Any] = [
            "passes": ["distort": ["draw": "DRAW_QUAD", "program": "barrel", "inputs": ["colorSampler": "COLOR"], "outputs": ["color": "COLOR"]]],
            "sequence": ["distort"],
            "symbols": ["colorSampler": ["type": "sampler2D"]]
        ]
        return SCNTechnique(dictionary: dict)
    }
}
