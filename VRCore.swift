import SwiftUI
import UIKit
import SceneKit
import ARKit
import Vision

final class VRCore: NSObject, ObservableObject, ARSessionDelegate, @unchecked Sendable {
    @Published var mode: VRMode = .passthrough
    @Published var showArmor = true
    @Published var isPinching = false
    @Published var hoveredID: String? = nil

    let session = ARSession()
    let scene = SCNScene()
    private let menu = SCNNode()
    private var btns: [String: SCNNode] = [:]
    private var bodies: [UUID: [String: SCNNode]] = [:]
    private let lock = NSLock()
    private var busy = false
    private var wasPinching = false
    private var yawOffset: Float = 0

    override init() {
        super.init()
        session.delegate = self
        scene.rootNode.addChildNode(menu)

        let bg = SCNPlane(width: 0.72, height: 0.17)
        bg.cornerRadius = 0.035
        bg.firstMaterial?.diffuse.contents = UIColor(white: 0.1, alpha: 0.8)
        bg.firstMaterial?.isDoubleSided = true
        menu.addChildNode(SCNNode(geometry: bg))

        let items: [(String, String, Float)] = [
            ("pass", "Passthrough", -0.255),
            ("vr", "Pure VR", -0.085),
            ("phone", "Phone View", 0.085),
            ("armor", "Armor: ON", 0.255)
        ]
        for (id, title, x) in items {
            let p = SCNPlane(width: 0.15, height: 0.09)
            p.cornerRadius = 0.02
            p.firstMaterial?.diffuse.contents = Self.badge(title, false)
            let n = SCNNode(geometry: p)
            n.name = id
            n.position = SCNVector3(x, 0, 0.008)
            menu.addChildNode(n)
            btns[id] = n
        }
    }

    func start() {
        guard ARBodyTrackingConfiguration.isSupported else { return }
        let cfg = ARBodyTrackingConfiguration()
        cfg.automaticSkeletonScaleEstimationEnabled = true
        if ARBodyTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
            cfg.frameSemantics.insert(.personSegmentationWithDepth)
        }
        session.run(cfg)
    }

    func triggerSelect() {
        guard let id = hoveredID else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if id == "pass" { mode = .passthrough }
        else if id == "vr" { mode = .pureVR }
        else if id == "phone" { mode = .phoneAR }
        else if id == "armor" {
            showArmor.toggle()
            bodies.values.forEach { $0["root"]?.isHidden = !showArmor }
        }
    }

    private static func badge(_ text: String, _ active: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 300, height: 180)).image { _ in
            (active ? UIColor.systemCyan : UIColor(white: 1, alpha: 0.22)).setFill()
            UIBezierPath(roundedRect: CGRect(x: 8, y: 8, width: 284, height: 164), cornerRadius: 34).fill()
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            text.draw(
                in: CGRect(x: 10, y: 68, width: 280, height: 48),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 30, weight: .bold),
                    .foregroundColor: active ? UIColor.black : UIColor.white,
                    .paragraphStyle: style
                ]
            )
        }
    }

    func session(_ s: ARSession, didUpdate f: ARFrame) {
        let cam = f.camera.transform
        var pinchNow = false
        lock.lock(); let canRun = !busy; if canRun { busy = true }; lock.unlock()
        if canRun {
            let req = VNDetectHumanHandPoseRequest()
            req.maximumHandCount = 1
            if (try? VNImageRequestHandler(cvPixelBuffer: f.capturedImage, orientation: .right, options: [:]).perform([req])) != nil,
               let obs = req.results?.first,
               let i = try? obs.recognizedPoint(.indexTip),
               let th = try? obs.recognizedPoint(.thumbTip),
               i.confidence > 0.6, th.confidence > 0.6 {
                pinchNow = hypot(i.location.x - th.location.x, i.location.y - th.location.y) (0, -0.14, -0.75, 1)
            self.menu.simdTransform = simd_mul(cam, offset)

            let camPos = SIMD3<Float>(cam.columns.3.x, cam.columns.3.y, cam.columns.3.z)
            let forward = simd_normalize(SIMD3<Float>(-cam.columns.2.x, -cam.columns.2.y, -cam.columns.2.z))
            var hit: String? = nil

            for (id, node) in self.btns {
                let bPos = node.simdWorldPosition
                let toBtn = bPos - camPos
                let dist = simd_length(toBtn)
                if dist > 0.1 {
                    let dotVal = simd_dot(forward, toBtn / dist)
                    if dotVal > 0.992 { hit = id }
                }
                let lbl = id == "armor" ? (self.showArmor ? "Armor: ON" : "Armor: OFF") : (id == "pass" ? "Passthrough" : id == "vr" ? "Pure VR" : "Phone View")
                (node.geometry as? SCNPlane)?.firstMaterial?.diffuse.contents = Self.badge(lbl, hit == id)
            }

            self.hoveredID = hit
            self.isPinching = pState
            if pState && !self.wasPinching { self.triggerSelect() }
            self.wasPinching = pState
        }
    }

    func session(_ s: ARSession, didUpdate anchors: [ARAnchor]) {
        var list: [(UUID, simd_float4x4, [String: simd_float4x4])] = []
        for a in anchors {
            guard let b = a as? ARBodyAnchor else { continue }
            var jm: [String: simd_float4x4] = [:]
            for j in ["spine_4_joint", "left_hand_joint", "right_hand_joint"] {
                if let jt = b.skeleton.modelTransform(for: ARSkeleton.JointName(rawValue: j)) { jm[j] = jt }
            }
            list.append((b.identifier, b.transform, jm))
        }
        guard !list.isEmpty else { return }
        let safe = list
        Task { @MainActor in
            for (id, rootT, jm) in safe {
                if self.bodies[id] == nil {
                    let r = SCNNode()
                    r.isHidden = !self.showArmor
                    self.scene.rootNode.addChildNode(r)
                    let chest: SCNNode
                    if let u = Bundle.main.url(forResource: "Model", withExtension: "usdz"),
                       let sc = try? SCNScene(url: u, options: nil) {
                        chest = sc.rootNode.clone()
                    } else {
                        let g = SCNBox(width: 0.24, height: 0.30, length: 0.14, chamferRadius: 0.03)
                        g.firstMaterial?.diffuse.contents = UIColor.cyan
                        chest = SCNNode(geometry: g)
                    }
                    let hg = SCNSphere(radius: 0.07)
                    hg.firstMaterial?.diffuse.contents = UIColor.magenta
                    let lh = SCNNode(geometry: hg), rh = SCNNode(geometry: hg)
                    r.addChildNode(chest); r.addChildNode(lh); r.addChildNode(rh)
                    self.bodies[id] = ["root": r, "spine_4_joint": chest, "left_hand_joint": lh, "right_hand_joint": rh]
                }
                guard let n = self.bodies[id] else { continue }
                n["root"]?.simdTransform = rootT
                for (j, jt) in jm { n[j]?.simdTransform = jt }
            }
        }
    }
}
